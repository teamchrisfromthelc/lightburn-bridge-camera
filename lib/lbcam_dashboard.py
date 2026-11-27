#!/usr/bin/env python3
"""Add a working Camera row to the LightBurn Bridge console and web dashboards.

LightBurn Bridge 1.0.0-RC3 defines a "Camera:" header and a stub
Dashboard.status_camera(), but neither dashboard displays it. This launcher
imports the Bridge's own modules from /root/LBBridge, adds a camera row that
reads ustreamer's /state endpoint, then starts the dashboard as usual.
LightBurn's files are not modified.

Usage (as root, like the Bridge dashboards):
    lbcam_dashboard.py web [--cs]      # stands in for: lbwebdash.pyc --cs
    lbcam_dashboard.py console [--cs]  # stands in for: lbdash.pyc --cs

On a Bridge version this was not written against, the dashboard starts
unpatched.

Standard library only. Targets Python 3.7 (Raspberry Pi OS Buster).
"""
import html
import json
import subprocess
import sys
import time
import urllib.request

BRIDGE_DIR = "/root/LBBridge"
SUPPORTED_VERSIONS = ("1.0.0-RC3",)
CONFIG_FILE = "/etc/default/lbcamstream"
DEFAULT_PORT = 8080
SERVICE = "lbcamstream"
CACHE_SECONDS = 2
HTTP_TIMEOUT = 1.0


def read_port():
    """Read LBCAM_PORT from the stream config file, if present."""
    try:
        with open(CONFIG_FILE) as f:
            for line in f:
                key, sep, value = line.strip().partition("=")
                if sep and key.strip() == "LBCAM_PORT":
                    return int(value.strip().strip("\"'"))
    except (OSError, ValueError):
        pass
    return DEFAULT_PORT


def service_active():
    return subprocess.run(["systemctl", "is-active", "--quiet", SERVICE]).returncode == 0


def primary_ip():
    try:
        out = subprocess.run(
            ["hostname", "-I"], stdout=subprocess.PIPE, universal_newlines=True
        ).stdout.split()
    except OSError:
        return None
    return out[0] if out else None


class CameraStatus:
    """Camera state from ustreamer's /state endpoint, cached briefly."""

    def __init__(self, status_enum, port):
        self.STATUS = status_enum
        self.port = port
        self._cached = None
        self._cached_at = 0.0

    def stream_url(self, host):
        return f"http://{host}:{self.port}/stream"

    def get(self):
        """Return (STATUS, message)."""
        now = time.monotonic()
        if self._cached is None or now - self._cached_at >= CACHE_SECONDS:
            self._cached = self._query()
            self._cached_at = now
        return self._cached

    def _query(self):
        S = self.STATUS
        url = f"http://127.0.0.1:{self.port}/state"
        try:
            with urllib.request.urlopen(url, timeout=HTTP_TIMEOUT) as resp:
                state = json.load(resp)["result"]
            source = state["source"]
            online = bool(source["online"])
            width = source["resolution"]["width"]
            height = source["resolution"]["height"]
            fps = source.get("captured_fps", 0)
            viewers = state.get("stream", {}).get("clients", 0)
        except (OSError, ValueError, KeyError, TypeError):
            if service_active():
                return (S.warn, "Camera service not responding")
            return (S.error, "Camera service is not running")

        if not online:
            return (S.warn, "No camera device found")
        return (S.ok, f"{width}x{height} @ {fps} fps, {viewers} viewer(s)")


def patch_console(dash, camera):
    Dashboard = dash.Dashboard

    def status_camera(self):
        status, msg = camera.get()
        if status == camera.STATUS.ok:
            ip = primary_ip()
            if ip:
                msg = f"{msg} - {camera.stream_url(ip)}"
        # curses raises if a line runs past the screen edge.
        width = max(self.scr.getmaxyx()[1] - self.val_col - 1, 0)
        self.addheader(dash.HEADERS["cam"], status)
        self.addval(msg[:width])

    def update(self):
        # Mirrors Dashboard.update() from Bridge 1.0.0-RC3, plus the camera row.
        self.line = 0
        self.scr.clear()
        self.add_title()
        self.addline()
        self.status_time()
        self.status_wifi()
        self.status_relay()
        self.status_relay_info()
        self.status_camera()
        self.status_pi()
        self.scr.refresh()

    Dashboard.status_camera = status_camera
    Dashboard.update = update


def patch_web(webdash, camera):
    bottle = webdash.bottle
    STATUS = webdash.STATUS
    HEADERS = webdash.HEADERS

    def index(self):
        # Mirrors WebDash.index() from Bridge 1.0.0-RC3, plus the camera row.
        rows = []
        for proc, key in (
            (self.proc_wifi, "net"),
            (self.proc_relay, "relay"),
            (self.proc_relay_details, "relay_info"),
        ):
            status, msg = proc.GetStatus()
            rows.append((self.make_header(status, HEADERS[key]), msg))

        status, msg = camera.get()
        msg = html.escape(msg)
        if status == STATUS.ok:
            host = bottle.request.urlparts.hostname or primary_ip()
            if host:
                url = html.escape(camera.stream_url(host))
                msg = f'{msg} - <a href="{url}">{url}</a>'
        rows.append((self.make_header(status, HEADERS["cam"]), msg))

        status, msg = self.proc_pi.GetStatus()
        if msg:
            msg = msg[0]
        else:
            status, msg = STATUS.ok, "No issues found"
        rows.append((self.make_header(status, HEADERS["pi"]), msg))
        return bottle.template("index", title=self.title, status=rows)

    # WebDash binds self.index as the "/" route in __init__, so patching the
    # class before run() constructs the app is enough.
    webdash.WebDash.index = index


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("web", "console"):
        sys.exit(f"usage: {sys.argv[0]} web|console [--cs]")
    # The Bridge's run() functions read "--cs" from sys.argv[1].
    mode = sys.argv.pop(1)

    sys.path.insert(0, BRIDGE_DIR)
    if mode == "web":
        from LBBridge import log

        log.init_logger("lbwebdash")
        from LBBridge import webdash as module
    else:
        from LBBridge import dash as module
    from LBBridge import version
    from LBBridge.proc_status import STATUS

    bridge_version = version.version_str()
    if bridge_version in SUPPORTED_VERSIONS:
        camera = CameraStatus(STATUS, read_port())
        if mode == "web":
            patch_web(module, camera)
        else:
            patch_console(module, camera)
    else:
        print(
            f"lbcam: Bridge {bridge_version} is not a tested version; "
            "starting dashboard without the camera row",
            file=sys.stderr,
        )
    module.run()


if __name__ == "__main__":
    main()
