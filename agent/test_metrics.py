import importlib.util
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import Mock, patch, mock_open


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    obj = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(obj)
    return obj


here = Path(__file__).resolve().parent
agent = module("fleet_agent", here / "fleet-agent.py")
media = module("playback", here.parent / "stacks/media-server/playback.py")


class Metrics(unittest.TestCase):
    def setUp(self):
        self.c = agent.Collector.__new__(agent.Collector)

    def test_cpu(self):
        c = self.c
        c.cpu_name = "test"
        c.cores = c.threads = 2
        c._temp = lambda: None
        c.tick_time = time.monotonic() - 1
        c.prev_ticks = [(0, 0), (0, 0)]
        c._ticks = lambda: [(1, 10), (80, 90)]
        self.assertEqual(c._cpu()["percent"], 81)
        self.assertIsNone(c._cpu()["percent"])
        c._ticks = lambda: [(0, 1), (0, 1)]
        self.assertIsNone(c._cpu()["percent"])

    @patch.object(agent, "IS_MAC", False)
    def test_linux_memory(self):
        data = "MemTotal: 1000 kB\nMemAvailable: 600 kB\nMemFree: 80 kB\nCached: 590 kB\nSReclaimable: 40 kB\n"
        with patch("builtins.open", mock_open(read_data=data)):
            m = self.c._memory()
        self.assertEqual(m["percent"], 40)
        self.assertEqual(m["free"], 80 * 1024)
        self.assertEqual(m["available"], 600 * 1024)
        self.assertEqual(m["cached"], 630 * 1024)

    @patch.object(agent, "IS_MAC", True)
    def test_mac_memory(self):
        self.c.mac_total = 100 * 16384
        data = ("page size of 16384 bytes\nAnonymous pages: 45.\nPages purgeable: 5.\n"
                "Pages wired down: 15.\nPages occupied by compressor: 5.\n"
                "File-backed pages: 28.\nPages free: 7.\n")
        with patch.object(agent, "run", side_effect=[(0, data), (1, ""), (1, "")]):
            m = self.c._memory()
            self.assertEqual(m["percent"], 60)
            self.assertIsNone(m["swap_used"])
            self.assertEqual(m["free"], 7 * 16384)
            with self.assertRaises(ValueError):
                self.c._memory()

    def test_network_reset(self):
        self.c.prev_net = (time.monotonic() - 1, (100, 150))
        self.c._net_bytes = lambda: (50, 160)
        self.assertIsNone(self.c._network()["rx_rate"])

    def test_poll_burst(self):
        c = self.c
        c.cache = None
        c.sample_lock = agent.threading.Lock()
        c._snapshot = Mock(return_value={"timestamp": 1})
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(lambda _: c.snapshot(), range(16)))
        c._snapshot.assert_called_once()

    def test_cgroup(self):
        c = self.c
        cid = "a" * 64
        c.previous_usage = {cid: (10, 0)}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "cpu.stat").write_text("usage_usec 1000000")
            (root / "memory.stat").write_text("inactive_file 200")
            (root / "memory.current").write_text("300")
            with patch.object(agent, "Path", return_value=root), patch.object(agent.time, "monotonic", return_value=20):
                stats = c._linux_usage([{"name": "test", "state": "running", "_id": cid}])
            self.assertEqual(stats["test"]["percent"], 10)
            self.assertEqual(stats["test"]["working"], 100)

    def test_media(self):
        session = {"NowPlayingItem": {"Type": "Video"}, "PlayState": {"PlayMethod": "DirectPlay"}}
        self.assertEqual(media.playback([session]), "Direct play")
        session["TranscodingInfo"] = {"IsVideoDirect": True}
        self.assertEqual(media.playback([session]), "Remuxing")
        session["TranscodingInfo"]["IsVideoDirect"] = False
        self.assertEqual(media.playback([session]), "Transcoding")
        session["PlayState"]["IsPaused"] = True
        self.assertEqual(media.playback([session]), "Idle")

    def test_download_activity(self):
        data = [{"dlspeed": speed, "name": "private"} for speed in (100, 0, 200)]
        with patch.object(media, "request", return_value=media.json.dumps(data)):
            self.assertEqual(media.downloads(), {"downloads": 2, "speed": 300})

    def test_queue(self):
        with patch.dict(media.os.environ, MEDIA_USER="test", MEDIA_PASSWORD="test"):
            for slots, login in [(1, b""), (2, b"Ok.")]:
                prefs = media.json.dumps({"queueing_enabled": True, "max_active_downloads": slots})
                with patch.object(media, "request", side_effect=[login, "{}", b"", prefs]) as req:
                    media.login()
                    media.configure(slots)
                    self.assertEqual(req.call_args_list[2].args[1]["json"], prefs)


if __name__ == "__main__":
    unittest.main()
