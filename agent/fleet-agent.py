#!/usr/bin/env python3
"""Fleet node agent: a small, dependency-free telemetry daemon for Linux and macOS.

Serves JSON on 127.0.0.1:<agent_port> (default 9108):
  GET  /system            CPU, memory, swap, disk, network, UPS, processes,
                          containers and health of this node's services
  GET  /system?details=1  request a background process and macOS Docker sample
  GET  /stacks/<name>     state of a controllable Compose stack
  POST /stacks/<name>     {"action": "start" | "stop"} (only stacks listed
                          in the node's "controls" in inventory.json)

The edge proxies it as /api/nodes/<node>/... Runs on Python 3.9+.
"""

import ctypes
import json
import os
import platform
from pathlib import Path
import plistlib
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
FLEET_DIR = os.path.dirname(HERE)
IS_MAC = platform.system() == "Darwin"
ENV_PATH = "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
TAILSCALE = "/usr/local/bin/tailscale" if IS_MAC else "tailscale"


def run(args, timeout=5, cwd=None):
    env = dict(os.environ)
    env["PATH"] = ENV_PATH + ":" + env.get("PATH", "")
    try:
        res = subprocess.run(args, capture_output=True, text=True, timeout=timeout, env=env, cwd=cwd)
        return res.returncode, res.stdout
    except (OSError, subprocess.SubprocessError):
        return 1, ""


def load_inventory():
    with open(os.path.join(FLEET_DIR, "inventory.json")) as f:
        return json.load(f)


def detect_node(inv):
    forced = os.environ.get("FLEET_NODE")
    if forced:
        return forced
    want = "macos" if IS_MAC else "linux"
    matches = [n for n, v in inv["nodes"].items() if v.get("os") == want]
    if len(matches) == 1:
        return matches[0]
    sys.exit("Set FLEET_NODE: cannot pick a node from inventory.json")


# --------------------------------------------------------------------------- CPU

class _MacCpu:
    """Per-core tick counters via host_processor_info (no psutil)."""

    def __init__(self):
        self.lib = ctypes.CDLL("/usr/lib/libSystem.dylib")
        self.lib.mach_host_self.restype = ctypes.c_uint
        self.lib.host_processor_info.argtypes = [
            ctypes.c_uint, ctypes.c_int, ctypes.POINTER(ctypes.c_uint),
            ctypes.POINTER(ctypes.POINTER(ctypes.c_int)), ctypes.POINTER(ctypes.c_uint)]
        self.lib.vm_deallocate.argtypes = [ctypes.c_uint, ctypes.c_size_t, ctypes.c_size_t]
        self.task = ctypes.c_uint.in_dll(self.lib, "mach_task_self_").value
        self.host = self.lib.mach_host_self()

    def ticks(self):
        count = ctypes.c_uint()
        info = ctypes.POINTER(ctypes.c_int)()
        info_count = ctypes.c_uint()
        if self.lib.host_processor_info(self.host, 2, ctypes.byref(count), ctypes.byref(info),
                                        ctypes.byref(info_count)) != 0:
            return []
        try:
            # CPU_STATE_USER, SYSTEM, IDLE, NICE
            out = []
            for i in range(count.value):
                user, system, idle, nice = (info[i * 4 + j] & 0xFFFFFFFF for j in range(4))
                out.append((user + system + nice, user + system + nice + idle))
            return out
        finally:
            self.lib.vm_deallocate(self.task, ctypes.cast(info, ctypes.c_void_p).value,
                                   info_count.value * ctypes.sizeof(ctypes.c_int))


def _linux_ticks():
    out = []
    with open("/proc/stat") as f:
        for line in f:
            if re.match(r"cpu\d+ ", line):
                v = [int(x) for x in line.split()[1:]]
                idle = v[3] + (v[4] if len(v) > 4 else 0)
                total = sum(v[:8])
                out.append((total - idle, total))
    return out


# ---------------------------------------------------------------------- collector

class Collector:
    def __init__(self, inv, node):
        self.inv = inv
        self.node = node
        self.cfg = inv["nodes"][node]
        self.services = [s for s in inv["services"] if s["node"] == node]
        self.monitored_services = [s for s in self.services if s.get("monitor", True)]
        self.lock = threading.Lock()
        self.sample_lock = threading.Lock()
        self.details_requested = threading.Event()
        self.previous_usage = {}
        self.mac_total = self.boot = None
        self.mac_cpu = _MacCpu() if IS_MAC else None
        self.prev_ticks = self._ticks()
        self.tick_time = time.monotonic()
        self.prev_net = (time.monotonic(), self._net_bytes())
        self.cpu_name = self._cpu_name()
        self.cores, self.threads = self._cores()
        self.cache = None
        self.cache_time = 0.0
        mon = inv.get("monitoring") or {}
        lim = dict(mon.get("defaults") or {}, **(mon.get("nodes") or {}).get(node, {}))
        self.limits = lim
        self.ups_low_percent = lim.get("ups_percent", 30)
        self.slow = {"services": {}, "containers": None, "stats": {}, "tailscale": None,
                     "processes": None, "memory_pressure": None, "sampled_at": None}
        self.transitions = {}
        threading.Thread(target=self._detail_loop, daemon=True).start()
        threading.Thread(target=self._slow_loop, daemon=True).start()

    # --- static facts
    def _cpu_name(self):
        if IS_MAC:
            return run(["sysctl", "-n", "machdep.cpu.brand_string"])[1].strip() or platform.machine()
        try:
            with open("/proc/cpuinfo") as f:
                for line in f:
                    if line.startswith("model name"):
                        return re.sub(r"\s+", " ", line.split(":", 1)[1]).strip()
        except OSError:
            pass
        return platform.machine()

    def _cores(self):
        threads = os.cpu_count() or 1
        if IS_MAC:
            phys = run(["sysctl", "-n", "hw.physicalcpu"])[1].strip()
            return (int(phys) if phys.isdigit() else threads), threads
        try:
            pairs = set()
            phys = core = None
            with open("/proc/cpuinfo") as f:
                for line in f:
                    if line.startswith("physical id"):
                        phys = line.split(":")[1].strip()
                    elif line.startswith("core id"):
                        core = line.split(":")[1].strip()
                        pairs.add((phys, core))
            return (len(pairs) or threads), threads
        except OSError:
            return threads, threads

    # --- fast samples
    def _ticks(self):
        try:
            return self.mac_cpu.ticks() if IS_MAC else _linux_ticks()
        except Exception:
            return []

    def _cpu(self):
        cur = self._ticks()
        now = time.monotonic()
        elapsed = now - self.tick_time
        prev, self.prev_ticks, self.tick_time = self.prev_ticks, cur, now
        deltas = [(b - a, t - u) for (a, u), (b, t) in zip(prev, cur)]
        valid = len(cur) == len(prev) and deltas and all(0 <= b <= t and t > 0 for b, t in deltas)
        per = [round(100 * b / t, 1) for b, t in deltas] if valid else []
        total = round(100 * sum(b for b, t in deltas) / sum(t for b, t in deltas), 1) if valid else None
        return {
            "name": self.cpu_name, "physical_cores": self.cores, "threads": self.threads,
            "percent": total, "per_cpu": per, "load": [round(x, 2) for x in os.getloadavg()],
            "interval": round(elapsed, 2) if valid else None,
            "temp": self._temp(),
        }

    def _temp(self):
        if IS_MAC:
            return None
        best = None
        for base in sorted(os.listdir("/sys/class/hwmon")) if os.path.isdir("/sys/class/hwmon") else []:
            path = os.path.join("/sys/class/hwmon", base)
            try:
                with open(os.path.join(path, "name")) as f:
                    name = f.read().strip()
            except OSError:
                continue
            if name not in ("coretemp", "k10temp", "zenpower", "cpu_thermal"):
                continue
            try:
                with open(os.path.join(path, "temp1_input")) as f:
                    best = round(int(f.read().strip()) / 1000.0, 1)
                    break
            except (OSError, ValueError):
                continue
        return best

    def _memory(self):
        if IS_MAC:
            if not self.mac_total:
                raw = run(["sysctl", "-n", "hw.memsize"])[1].strip()
                self.mac_total = int(raw) if raw.isdigit() else None
            total = self.mac_total
            out = run(["vm_stat"])[1]
            match = re.search(r"page size of (\d+)", out)
            page = int(match[1]) if match else None
            v = {}
            for line in out.splitlines()[1:]:
                if ":" in line:
                    k, val = line.split(":", 1)
                    try:
                        v[k.strip()] = int(val.strip().rstrip("."))
                    except ValueError:
                        pass
            required = {"Anonymous pages", "Pages purgeable", "Pages wired down",
                        "Pages occupied by compressor", "File-backed pages", "Pages free"}
            if not total or not page or not required.issubset(v):
                raise ValueError("incomplete vm_stat")
            free = v["Pages free"] * page
            available = None
            # Estimate app + wired + physical compressor pages.
            app = v.get("Anonymous pages", 0) - v.get("Pages purgeable", 0)
            used = (app + v.get("Pages wired down", 0) + v.get("Pages occupied by compressor", 0)) * page
            cached = v.get("File-backed pages", 0) * page
            compressed = v.get("Pages occupied by compressor", 0) * page
            swap = run(["sysctl", "-n", "vm.swapusage"])[1]

            def mb(key):
                m = re.search(key + r" = ([\d.]+)M", swap)
                return int(float(m.group(1)) * 1024 * 1024) if m else None
            swap_total, swap_used = mb("total"), mb("used")
        else:
            info = {}
            with open("/proc/meminfo") as f:
                for line in f:
                    k, val = line.split(":", 1)
                    info[k] = int(val.split()[0]) * 1024
            total = info.get("MemTotal", 0)
            available, free = info["MemAvailable"], info["MemFree"]
            used = total - available
            cached = info.get("Cached", 0) + info.get("SReclaimable", 0)
            compressed = None
            swap_total = info.get("SwapTotal", 0)
            swap_used = swap_total - info.get("SwapFree", 0)
        if not total or not 0 <= used <= total:
            raise ValueError("invalid memory counters")

        def pct(a, b):
            if a is None or b is None:
                return None
            return round(100.0 * a / b, 1) if b else 0.0
        return {"total": total, "used": used, "percent": pct(used, total),
                "swap_total": swap_total, "swap_used": swap_used, "swap_percent": pct(swap_used, swap_total),
                "cached": cached, "compressed": compressed, "free": free, "available": available}

    def _disk(self):
        mount = "/System/Volumes/Data" if IS_MAC else "/"
        try:
            du = shutil.disk_usage(mount)
        except OSError:
            mount = "/"
            du = shutil.disk_usage(mount)
        return {"mount": mount, "available": du.free, "total": du.total, "used": du.used,
                "percent": round(100.0 * du.used / du.total, 1) if du.total else 0.0}

    def _net_bytes(self):
        rx = tx = 0
        found = False
        if IS_MAC:
            out = run(["netstat", "-ibn"])[1].splitlines()
            if not out:
                return None
            head = out[0].split()
            try:
                ib, ob = head.index("Ibytes"), head.index("Obytes")
            except ValueError:
                return None
            for line in out[1:]:
                cols = line.split()
                if len(cols) < len(head) - 1 or "<Link#" not in line:
                    continue
                name = cols[0]
                if not re.fullmatch(r"en[0-9]+", name):
                    continue
                # Link rows can lack the Address column; count from the right.
                off = len(cols) - len(head)
                try:
                    received, sent = int(cols[ib + off]), int(cols[ob + off])
                    rx += received
                    tx += sent
                    found = True
                except (ValueError, IndexError):
                    pass
        else:
            with open("/proc/net/dev") as f:
                for line in f.readlines()[2:]:
                    name, data = line.split(":", 1)
                    name = name.strip()
                    if not os.path.exists("/sys/class/net/%s/device" % name):
                        continue
                    cols = data.split()
                    found = True
                    rx += int(cols[0])
                    tx += int(cols[8])
        return (rx, tx) if found else None

    def _network(self):
        cur = self._net_bytes()
        now = time.monotonic()
        t0, prev = self.prev_net
        self.prev_net = (now, cur)
        dt = now - t0
        if dt <= 0 or not prev or not cur or any(b < a for a, b in zip(prev, cur)):
            return {"rx_rate": None, "tx_rate": None}
        return {"rx_rate": max(0, int((cur[0] - prev[0]) / dt)), "tx_rate": max(0, int((cur[1] - prev[1]) / dt))}

    def _uptime(self):
        if IS_MAC:
            if not self.boot:
                match = re.search(r"sec = (\d+)", run(["sysctl", "-n", "kern.boottime"])[1])
                self.boot = int(match[1]) if match else None
            return int(time.time() - self.boot) if self.boot else None
        with open("/proc/uptime") as f:
            return int(float(f.read().split()[0]))

    def _ups(self):
        """External UPS state from pmset on macOS (None if no UPS is attached)."""
        if not IS_MAC:
            return None
        code, out = run(["pmset", "-g", "ps", "-xml"], timeout=3)
        if code != 0 or not out.strip():
            return None
        try:
            info = plistlib.loads(out.encode())
        except Exception:
            return None
        if not info.get("Is Present") or info.get("Type") != "UPS":
            return None
        current, maximum = info.get("Current Capacity"), info.get("Max Capacity") or 100
        percent = round(100.0 * current / maximum, 1) if isinstance(current, int) and maximum else None
        minutes = info.get("Time to Empty")
        voltage = info.get("Voltage")
        return {
            "name": info.get("Name"),
            "present": True,
            "percent": percent,
            "source": info.get("Power Source State"),
            "on_battery": {"AC Power": False, "Battery Power": True, "UPS Power": True}.get(info.get("Power Source State")),
            "threshold": self.ups_low_percent,
            "low_battery": percent is not None and percent <= self.ups_low_percent,
            "charging": bool(info.get("Is Charging")),
            "runtime_minutes": minutes if isinstance(minutes, int) and minutes > 0 else None,
            "transport": info.get("Transport Type"),
            "voltage": round(voltage / 1000.0) if isinstance(voltage, int) and voltage > 0 else None,
        }

    def _processes(self):
        args = ["ps", "-Ao", "pcpu=,rss=,comm="] if IS_MAC else ["ps", "-eo", "pcpu=,rss=,comm="]
        code, out = run(args)
        if code:
            return None
        rows = []
        for line in out.splitlines():
            parts = line.split(None, 2)
            if len(parts) < 3:
                continue
            try:
                rows.append({"name": os.path.basename(parts[2].strip())[:40],
                             "cpu": float(parts[0]), "mem": int(parts[1]) * 1024})
            except ValueError:
                continue
        return {"cpu": sorted(rows, key=lambda p: p["cpu"], reverse=True)[:6],
                "memory": sorted(rows, key=lambda p: p["mem"], reverse=True)[:6]}

    def _memory_pressure(self):
        if IS_MAC:
            code, out = run(["memory_pressure"], timeout=5)
            match = re.search(r"System-wide memory free percentage:\s*(\d+)%", out)
            if code == 0 and match:
                free = int(match.group(1))
                return {"kind": "mac_free", "percent": free, "used_percent": max(0, 100 - free)}
            return None
        try:
            with open("/proc/pressure/memory") as f:
                match = re.search(r"^some avg10=([\d.]+)", f.read(), re.M)
            return {"kind": "linux_psi", "percent": float(match.group(1))} if match else None
        except OSError:
            return None

    # --- slow samples (background)
    def _probe(self, svc):
        url = "http://%s%s" % (svc["upstream"], svc.get("health", "/"))
        start = time.monotonic()
        code = 0
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "fleet-agent"})
            with urllib.request.urlopen(req, timeout=4) as r:
                code = r.status
        except urllib.error.HTTPError as e:
            code = e.code
        except Exception:
            code = 0
        ms = int((time.monotonic() - start) * 1000)
        up = 200 <= code < 400 or code in (401, 403)
        return svc["id"], {"up": up, "code": code, "ms": ms}

    def _containers(self):
        fmt = '{{.ID}} {{.Names}} {{.Image}} {{.State}} {{.Label "com.docker.compose.project"}}|{{.Status}}'
        code, out = run(["docker", "ps", "-a", "--no-trunc", "--format", fmt], timeout=8)
        rows = []
        if code != 0:
            return None
        for line in out.splitlines():
            try:
                cid, name, image, state, rest = line.split(None, 4)
                project, status = rest.split("|", 1)
            except ValueError:
                continue
            rows.append({"name": name, "image": image, "state": state, "status": status, "project": project or None, "_id": cid})
        return rows

    def _stats(self):
        code, out = run(["docker", "stats", "--no-stream", "--format", "{{json .}}"], timeout=15)
        stats = {}
        if code != 0:
            return stats
        for line in out.splitlines():
            try:
                s = json.loads(line)
            except ValueError:
                continue
            stats[s.get("Name")] = {"cpu": s.get("CPUPerc"), "mem": (s.get("MemUsage") or "").split(" / ")[0]}
        return stats

    @staticmethod
    def _ts_peer(p):
        """The fields the portal shows for one tailnet machine (no keys or account names)."""
        ips = p.get("TailscaleIPs") or []
        last_seen = p.get("LastSeen") or ""
        expiry = p.get("KeyExpiry") or ""
        return {
            "name": p.get("HostName"),
            "dns_name": (p.get("DNSName") or "").rstrip(".") or None,
            "os": p.get("OS"),
            "ip": next((ip for ip in ips if "." in ip), None),
            "online": p.get("Online"),
            "active": p.get("Active"),
            # Go's zero time means "never recorded"; Self and online peers report it.
            "last_seen": None if last_seen.startswith("0001-") else last_seen or None,
            "direct": p.get("CurAddr") or None,
            "relay": p.get("Relay") or None,
            "exit_node": bool(p.get("ExitNode")),
            "exit_node_option": bool(p.get("ExitNodeOption")),
            "key_expiry": None if expiry.startswith("0001-") else expiry or None,
        }

    def _tailscale_serve(self):
        """tailscale serve routes as {url, target, funnel} (HTTPS) or {port, target} (TCP)."""
        code, out = run([TAILSCALE, "serve", "status", "--json"], timeout=4)
        if code != 0 or not out.strip():
            return None
        try:
            cfg = json.loads(out)
        except ValueError:
            return None
        funnel = cfg.get("AllowFunnel") or {}
        routes = []
        for hostport, web in sorted((cfg.get("Web") or {}).items()):
            host, _, port = hostport.rpartition(":")
            base = "https://%s%s" % (host, "" if port == "443" else ":" + port)
            for path, h in sorted((web.get("Handlers") or {}).items()):
                target = h.get("Proxy") or h.get("Path") or ("text" if "Text" in h else None)
                routes.append({"url": base + path, "port": int(port) if port.isdigit() else None,
                               "target": target, "funnel": bool(funnel.get(hostport))})
        for port, tcp in sorted((cfg.get("TCP") or {}).items(), key=lambda kv: int(kv[0]) if kv[0].isdigit() else 0):
            if tcp.get("TCPForward"):
                routes.append({"url": None, "port": int(port) if port.isdigit() else None,
                               "target": "tcp://" + tcp["TCPForward"], "funnel": False})
        return routes

    def _tailscale(self):
        code, out = run([TAILSCALE, "status", "--json"], timeout=4)
        if code != 0 or not out:
            return None
        try:
            st = json.loads(out)
        except ValueError:
            return None
        me = self._ts_peer(st.get("Self") or {})
        peers = sorted((self._ts_peer(p) for p in (st.get("Peer") or {}).values()),
                       key=lambda p: (not p["online"], (p["name"] or "").lower()))
        return dict(me,
                    backend_state=st.get("BackendState"),
                    version=(st.get("Version") or "").split("-")[0] or None,
                    health=st.get("Health") or [],
                    magic_dns_suffix=st.get("MagicDNSSuffix"),
                    peers=peers,
                    serve=self._tailscale_serve())

    def _linux_usage(self, containers):
        # cgroup v2 counters avoid spawning docker stats and sampling every process.
        now = time.monotonic()
        stats, current = {}, {}
        for row in containers or []:
            cid = row["_id"]
            if row["state"] != "running" or not re.fullmatch("[0-9a-f]{64}", cid):
                continue
            root = Path("/sys/fs/cgroup/system.slice/docker-%s.scope" % cid)
            try:
                cpu = int(dict(line.split() for line in (root / "cpu.stat").read_text().splitlines())["usage_usec"])
                mem = int((root / "memory.current").read_text())
                inactive = int(dict(line.split() for line in (root / "memory.stat").read_text().splitlines())["inactive_file"])
            except (OSError, KeyError, ValueError):
                continue
            current[cid] = (now, cpu)
            working = max(0, mem - inactive)
            prev = self.previous_usage.get(cid)
            pct = None
            if prev and 0 < now - prev[0] < 45 and cpu >= prev[1]:
                pct = round((cpu - prev[1]) / (now - prev[0]) / 10000, 2)
            stats[row["name"]] = {"cpu": "–" if pct is None else "%.1f%%" % pct,
                                  "mem": "%.1f MiB" % (working / 2**20),
                                  "percent": pct, "working": working}
        self.previous_usage = current
        return stats

    def _detail_loop(self):
        while True:
            self.details_requested.wait()
            self.details_requested.clear()
            try:
                update = {"processes": self._processes()}
                if IS_MAC:
                    update["stats"] = self._stats()
                update["details_sampled_at"] = int(time.time())
                with self.lock:
                    self.slow.update(update)
            except Exception as exc:
                print("detail sample failed: %s" % exc, file=sys.stderr)
            self.details_requested.clear()
            time.sleep(25)

    @staticmethod
    def _io_pressure():
        try:
            line = Path("/proc/pressure/io").read_text().splitlines()[0]
            return float(re.search(r"some avg10=([\d.]+)", line)[1])
        except (OSError, IndexError, ValueError, TypeError):
            return None

    @staticmethod
    def _playback():
        try:
            value = json.loads(Path("/run/fleet-playback/status.json").read_text())
            if time.time() - value["time"] < 75:
                return {key: value.get(key) for key in ("mode", "slots", "streams", "downloads", "speed")}
        except (OSError, KeyError, TypeError, ValueError):
            pass
        return None

    def _slow_loop(self):
        pool = ThreadPoolExecutor(max_workers=6)
        tick = 0
        while True:
            start = time.monotonic()
            try:
                probes = [pool.submit(self._probe, svc) for svc in self.monitored_services]
                containers = self._containers()
                update = {"services": dict(f.result() for f in probes), "containers": containers,
                          "sampled_at": int(time.time())}
                if not IS_MAC:
                    update["stats"] = self._linux_usage(containers)
                if tick % 2 == 0:
                    update["memory_pressure"] = self._memory_pressure()
                    update["pressure_at"] = int(time.time())
                    update["ups"] = self._ups()
                with self.lock:
                    self.slow.update(update)
                if tick % 2 == 0:
                    ts = self._tailscale()
                    with self.lock:
                        self.slow.update(tailscale=ts, tailscale_at=int(time.time()))
            except Exception as exc:
                print("slow sample failed: %s" % exc, file=sys.stderr)
            tick += 1
            time.sleep(max(1, 15 - (time.monotonic() - start)))

    # --- stacks
    def stack_state(self, name):
        if name in self.transitions:
            return self.transitions[name]
        with self.lock:
            containers = self.slow.get("containers") or []
        wanted = [c for s in self.services if s.get("stack") == name for c in s.get("containers", [])]
        running = [c for c in containers if c["name"] in wanted and c["state"] == "running"]
        if wanted and len(running) == len(wanted):
            return "running"
        return "partial" if running else "stopped"

    def stack_action(self, name, action):
        if name not in self.cfg.get("controls", []):
            return 403, {"error": "stack %s is not controllable on %s" % (name, self.node)}
        if action not in ("start", "stop"):
            return 400, {"error": "action must be start or stop"}
        if name in self.transitions:
            return 409, {"state": self.transitions[name]}
        self.transitions[name] = "starting" if action == "start" else "stopping"

        def worker():
            try:
                # On-demand stacks are not boot-enabled units, so drive
                # Compose directly: the portal state stays authoritative in
                # every systemd state, and Docker's unless-stopped policy
                # preserves it across reboots. Other stacks use stack@.
                if IS_MAC or name in self.cfg.get("on_demand", []):
                    d = os.path.join(FLEET_DIR, "stacks", name)
                    if os.path.isdir(d):
                        args = ["docker", "compose", "up", "-d", "--wait"] if action == "start" else ["docker", "compose", "down"]
                        run(args, cwd=d, timeout=300)
                else:
                    run(["sudo", "-n", "systemctl", action, "stack@%s" % name], timeout=300)
            finally:
                refreshed = self._containers()
                with self.lock:
                    self.slow["containers"] = refreshed if refreshed is not None else self.slow.get("containers")
                self.transitions.pop(name, None)

        threading.Thread(target=worker, daemon=True).start()
        return 202, {"state": self.transitions[name]}

    # --- snapshot
    def snapshot(self, details=False):
        if details and time.time() - self.slow.get("details_sampled_at", 0) >= 30:
            self.details_requested.set()
        with self.sample_lock:
            if self.cache and time.monotonic() - self.cache_time < 2:
                return self.cache
            self.cache = self._snapshot()
            self.cache_time = time.monotonic()
            return self.cache

    def _snapshot(self):
        now = time.time()
        with self.lock:
            slow = dict(self.slow)
        if now - slow.get("pressure_at", 0) > 90:
            slow.update(memory_pressure=None, ups=None)
        if now - slow.get("tailscale_at", 0) > 90:
            slow["tailscale"] = None
        if now - slow.get("details_sampled_at", 0) > 90:
            slow["processes"] = None
            if IS_MAC:
                slow["stats"] = {}
        try:
            memory = self._memory()
        except (OSError, ValueError, KeyError):
            memory = dict.fromkeys(("total", "used", "percent", "swap_used", "swap_total",
                                    "swap_percent", "cached", "compressed", "free", "available"))
        containers = slow.get("containers")
        stats = slow.get("stats") or {}
        by_name = {c["name"]: c for c in (containers or [])}
        services = {}
        for s in self.monitored_services:
            probe = slow["services"].get(s["id"])
            names = s.get("containers", [])
            running = [n for n in names if by_name.get(n, {}).get("state") == "running"]
            if probe is None:
                status = "unknown"
            elif probe["up"]:
                status = "up"
            elif names and containers is not None and not running:
                status = "stopped"
            else:
                status = "down"
            res = [stats[n] for n in running if n in stats]
            resources = res[0] if len(res) == 1 else None
            if res and len(res) == len(running) and all("working" in item for item in res):
                pct = None if any(item["percent"] is None for item in res) else sum(item["percent"] for item in res)
                resources = {"percent": pct, "working": sum(item["working"] for item in res),
                             "cpu": "–" if pct is None else "%.1f%%" % pct,
                             "mem": "%.1f MiB" % (sum(item["working"] for item in res) / 2**20)}
            services[s["id"]] = dict(probe or {}, status=status, resources=resources)
        snap = {
            "limits": self.limits,
            "playback": self._playback() if "media-server" in self.cfg.get("controls", []) else None,
            "io_stall": None if IS_MAC else self._io_pressure(),
            "node": self.node,
            "hostname": socket.gethostname(),
            "os": "macos" if IS_MAC else "linux",
            "os_version": platform.mac_ver()[0] if IS_MAC else platform.release(),
            "cpu": self._cpu(),
            "memory": dict(memory, pressure=slow.get("memory_pressure")),
            "disk": self._disk(),
            "network": self._network(),
            "ups": slow.get("ups"),
            "uptime_seconds": self._uptime(),
            "top_processes": (slow.get("processes") or {}).get("cpu", []),
            "processes": slow.get("processes"),
            "slow_sampled_at": slow.get("sampled_at"),
            "details_sampled_at": slow.get("details_sampled_at"),
            "containers": [dict({k: v for k, v in c.items() if k != "_id"}, **({"resources": stats[c["name"]]} if c["name"] in stats else {}))
                           for c in (containers or [])],
            "docker": containers is not None,
            "services": services,
            "stacks": {n: self.stack_state(n) for n in self.cfg.get("controls", [])},
            "tailscale": slow.get("tailscale"),
            "timestamp": int(now),
        }
        return snap


# ------------------------------------------------------------------------ server

def make_handler(collector):
    class Handler(BaseHTTPRequestHandler):
        def _send(self, code, body):
            data = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def log_request(self, code="-", size="-"):
            if str(code) != "200":
                super().log_request(code, size)

        def _path(self):
            p = self.path.split("?", 1)[0].rstrip("/")
            return p[4:] if p.startswith("/api") else p  # accept /api/system too

        def do_GET(self):
            p = self._path()
            if p in ("", "/system"):
                return self._send(200, collector.snapshot(details=self.path.endswith("?details=1")))
            if p == "/health":
                return self._send(200, {"ok": True, "node": collector.node})
            m = re.match(r"^/stacks/([\w.-]+)$", p)
            if m:
                return self._send(200, {"state": collector.stack_state(m.group(1))})
            self._send(404, {"error": "not found"})

        def do_POST(self):
            m = re.match(r"^/stacks/([\w.-]+)$", self._path())
            if not m:
                return self._send(404, {"error": "not found"})
            try:
                length = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(length) or b"{}")
            except ValueError:
                return self._send(400, {"error": "invalid JSON"})
            code, out = collector.stack_action(m.group(1), body.get("action"))
            self._send(code, out)

        def log_message(self, fmt, *args):
            pass

    return Handler


def main():
    inv = load_inventory()
    node = detect_node(inv)
    port = int(os.environ.get("FLEET_AGENT_PORT") or inv["nodes"][node].get("agent_port", 9108))
    host = os.environ.get("FLEET_AGENT_HOST", "127.0.0.1")
    collector = Collector(inv, node)
    server = ThreadingHTTPServer((host, port), make_handler(collector))
    print("fleet-agent for %s listening on %s:%d" % (node, host, port), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
