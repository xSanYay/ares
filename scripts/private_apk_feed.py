"""Publish an approved local APK or serve the private update folder on Tailscale."""

import argparse
import fcntl
import hashlib
import ipaddress
import json
import re
import shutil
import subprocess
import tempfile
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

FOLDER = Path.home() / ".local/share/ares-updates"
APK_NAME = re.compile(r"ares-[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-arm64\.apk")


class FeedHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(FOLDER), **kwargs)

    def send_head(self):
        path = urlsplit(self.path).path
        name = path.removeprefix("/ares-updates/")
        if name == path or (name != "manifest.json" and not APK_NAME.fullmatch(name)):
            self.send_error(404)
            return None
        file = FOLDER / name
        if file.is_symlink() or not file.is_file():
            self.send_error(404)
            return None
        self.path = "/" + name
        return super().send_head()

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def publish(apk, version, number):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or number < 1:
        raise SystemExit("Invalid version or build number.")
    subprocess.run([
        "python3", str(Path(__file__).with_name("check_local_apk.py")),
        str(apk), version, str(number),
    ], check=True)
    FOLDER.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (FOLDER / ".publish.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        publish_verified(apk, version, number)


def publish_verified(apk, version, number):
    name = f"ares-{version}-{number}-arm64.apk"
    version_code = number * 10 + 2
    current = FOLDER / "manifest.json"
    if current.exists() and json.loads(current.read_text())["versionCode"] >= version_code:
        raise SystemExit("The update feed already has this version code or a newer one.")
    with tempfile.TemporaryDirectory(dir=FOLDER) as staging:
        staged_apk = Path(staging) / name
        shutil.copyfile(apk, staged_apk)
        with staged_apk.open("rb") as source:
            digest = hashlib.file_digest(source, "sha256").hexdigest()
        manifest = {
            "version": version, "versionCode": version_code,
            "file": name, "size": staged_apk.stat().st_size, "sha256": digest,
        }
        staged_manifest = Path(staging) / "manifest.json"
        staged_manifest.write_text(json.dumps(manifest) + "\n")
        staged_apk.replace(FOLDER / name)
        staged_manifest.replace(current)
    print(f"Published to {current}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("serve")
    release = commands.add_parser("publish")
    release.add_argument("apk", type=Path)
    release.add_argument("version")
    release.add_argument("build_number", type=int)
    args = parser.parse_args()
    if args.command == "publish":
        publish(args.apk, args.version, args.build_number)
        return
    ip = ipaddress.IPv4Address(subprocess.check_output(
        ["tailscale", "ip", "-4"], text=True,
    ).strip())
    if ip not in ipaddress.IPv4Network("100.64.0.0/10"):
        raise SystemExit("Refusing to listen outside the Tailscale address range.")
    ThreadingHTTPServer((str(ip), 9120), FeedHandler).serve_forever()


if __name__ == "__main__":
    main()
