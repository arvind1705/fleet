"""Keep the inventory table and repository-local Markdown links current."""
import argparse
import json
import re
import subprocess
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
START, END = "<!-- inventory:start -->", "<!-- inventory:end -->"


def directory(inv):
    def link(url):
        return f"[{url.split('://', 1)[-1]}]({url})"

    def names(hosts, domain, path=""):
        return ", ".join(link(f"http://{host}.{domain}{path}") for host in hosts)

    domain, portal = inv["domain"], inv["portal"]
    edge = next(key for key, node in inv["nodes"].items() if node.get("edge"))
    rows = [("Portal", edge, names(portal["local_names"], "local"), names(portal["names"], domain))]
    for svc in inv["services"]:
        host, path = svc.get("name_host"), svc.get("link_path", "")
        lan = names([host], "local", path) if host else "—"
        remote = names([host], domain, path) if host else "—"
        if svc.get("url"):
            remote = link(svc["url"])
        rows.append((svc["name"], svc["node"], lan, remote))
    return "\n".join(["| Service | Node | LAN | Tailnet |", "| --- | --- | --- | --- |"] +
                     ["| " + " | ".join(row) + " |" for row in rows])


def prose(text):
    return re.sub(r"^ *```.*?^ *```[ \t]*$", "", text, flags=re.M | re.S)


def check_links():
    paths = subprocess.check_output(["git", "ls-files", "-z", "--cached", "--others",
                                     "--exclude-standard", "--", "*.md"], cwd=ROOT).decode().split("\0")
    for name in filter(None, paths):
        src = ROOT / name
        if not src.is_file():
            continue
        for line in prose(src.read_text()).splitlines():
            for href in re.findall(r"\]\(([^)\s]+)\)", line):
                url = urlsplit(href)
                if url.scheme or url.netloc:
                    continue
                dest = (src.parent / unquote(url.path)).resolve() if url.path else src
                if ROOT not in dest.parents or not dest.exists():
                    yield f"{name}: missing target {href}"
                elif url.fragment and dest.suffix == ".md":
                    headings = re.findall(r"^#+\s+(.+)$", prose(dest.read_text()), re.M)
                    anchors = {re.sub(r"[^\w -]", "", h.lower()).replace(" ", "-") for h in headings}
                    if unquote(url.fragment) not in anchors:
                        yield f"{name}: missing heading {href}"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="refresh the README service directory")
    args = parser.parse_args()
    path = ROOT / "README.md"
    text = path.read_text()
    before, rest = text.split(START)
    _, after = rest.split(END)
    table = directory(json.loads((ROOT / "inventory.json").read_text()))
    updated = before + START + "\n" + table + "\n" + END + after
    if args.write:
        path.write_text(updated)
    elif updated != text:
        raise SystemExit("Service directory changed. Run python3 scripts/docs.py --write")
    errors = list(check_links())
    if errors:
        raise SystemExit("\n".join(errors))
    print("inventory directory and local Markdown links ok")
