# How it works

These are notes from taking apart the LightBurn Bridge 1.0.0-RC3 image, plus the reasons behind each part of this project. Read this if you're changing the code or something's broken in a way the README doesn't cover.

## What's inside the Bridge image

The Bridge image is Raspberry Pi OS Buster (Debian 10, 32-bit, kernel 5.10) with LightBurn's software in `/root/LBBridge/`. That software is compiled Python 3.7 (`.pyc` files only, no source), run by four systemd services:

| Service | Code | Job |
|---|---|---|
| `lbrelay` | `lbrelay.pyc`, `LBBridge/relay.pyc` | Takes LightBurn's connection on TCP port **5005** and relays it to the Ruida controller over UDP (ports 50200 out, 40200 back) on the direct Ethernet link. |
| `lbnetwork` | `lbnetwork.pyc`, `LBBridge/network.pyc` | Wi-Fi setup through NetworkManager and `wifi-connect`, plus the direct Ethernet link to the laser (`LBBDirect`, laser at `10.0.3.3` by default). |
| `lbpistatus` | `lbpistatus.pyc` | Watches the Pi's health (undervoltage and so on). |
| `lbwebdash` | `lbwebdash.pyc`, `LBBridge/webdash.pyc` | Web dashboard on port **80**, built on Bottle. |

There's also a console dashboard (`lbdash.pyc`, `LBBridge/dash.pyc`), a curses screen that `/home/pi/.profile` starts on the Pi's autologin console through `/usr/local/bin/lbdash`.

The services share status through small files in `/mnt/lbproc` (a tmpfs). Bridge settings (`device_type`, `laser_ip`, `ap_name`) live in `/boot/bridge.json`.

Avahi runs, so the Bridge also answers at `lightburnbridge.local`.

## The camera code LightBurn never finished

The image includes a camera server that no service starts: `lbcamera.pyc` and `LBBridge/camera.pyc`. It opens the first camera with OpenCV, switches it to MJPEG and serves frames on TCP port **5006** with a homemade protocol (a `T` or `F` byte, a 4-byte length, then a JPEG).

It can't run as shipped:

- OpenCV (`cv2`) and `turbojpeg` aren't installed on the image.
- It has bugs. `stop` is both a method and a flag, so the flag overwrites the method and shutdown can't work. The client loop also looks unfinished.
- Nothing on the LightBurn side speaks that protocol. LightBurn staff have said on the forum that the Bridge doesn't support cameras.

The dashboards show the same abandoned plan. Both have a `"Camera:"` header, and the console dashboard has a `status_camera()` method that always says "No camera device found". Neither dashboard calls it.

Reviving the port 5006 server wouldn't help, because LightBurn can't read it. LightBurn *can* read a plain MJPEG-over-HTTP stream through its Network URL camera option, so that's what this project serves.

## Camera stream

[ustreamer](https://github.com/pikvm/ustreamer) (from the PiKVM project) does the streaming. With `--format=MJPEG --encoder=HW` it hands out the camera's own JPEG frames without decoding them, so a Pi 3B runs it at about 3% CPU. It also handles camera unplug and replug on its own, has a `/state` JSON endpoint the dashboards read, and serves `/stream` (MJPEG) and `/snapshot` (single JPEG).

**Why v6.61.** Buster's kernel headers are too old for newer releases. v6.62 and later use a `media_v2_pad.index` field Buster's headers don't have, and the build fails. v6.61 is the newest release that builds. Raspbian Buster doesn't package ustreamer, so the installer builds it from source.

**Why `--device-timeout=5`.** ustreamer's default is 1 second. The Logitech C270 takes longer than that to send its first frame, so ustreamer kept resetting it in a loop and never streamed.

**Service hardening.** `lbcamstream` runs with `DynamicUser=yes` (a throwaway user that only exists while the service runs) plus the `video` group, so it can reach the camera and nothing else.

**Bandwidth.** A 1280x960 MJPEG frame is about 100 KB. At 10 fps that's about 8 Mbps over the Pi 3B's 2.4 GHz Wi-Fi. In testing, about 6 to 7.5 fps actually arrived. LightBurn captures stills for its overlay, so that's plenty.

## Network fixes

Two problems showed up on the test Bridge. Both are worth fixing on any Bridge.

### Wi-Fi power save

The Bridge image leaves the Pi's Wi-Fi power save on. Ping times jumped between 2 and 388 ms. With power save off they stayed between 3 and 28 ms. `files/wifi-powersave-off.conf` turns it off through NetworkManager (`wifi.powersave = 2`), and the installer also turns it off right away with `iw`.

### SSH stalls (IPQoS)

Small SSH commands worked, but anything over about 20 KB coming *from* the Pi stalled and never finished. TCP showed lost segments and the retransmit timer backing off. HTTP downloads of the same size from the Pi worked fine.

The cause was SSH's QoS marking. sshd tags its packets with a DSCP value, and the Wi-Fi path dropped tagged packets once they came in bursts. Setting `IPQoS none` in `sshd_config` fixed it. The camera stream is HTTP, which doesn't get tagged, so this only matters for SSH. `deploy.sh` also passes `-o IPQoS=none`, which covers the traffic from your computer.

## Dashboard camera row

LightBurn's dashboards are compiled code, and LightBurn owns them. Editing them in place, or shipping recompiled copies, would mean redistributing LightBurn's code and would break on every Bridge update. So this project patches the running code at startup instead:

1. `lib/lbcam_dashboard.py` (installed to `/opt/lbcam/`) adds `/root/LBBridge` to Python's path and imports the Bridge's own `dash` or `webdash` module, the same way LightBurn's launchers do.
2. It checks `version.version_str()`. On anything other than a tested version (`SUPPORTED_VERSIONS`), it starts the dashboard unchanged.
3. On a tested version it swaps in two methods. The console's `Dashboard.update()` gets a version that also calls a working `status_camera()`. The web dashboard's `WebDash.index()` gets a version that adds a camera row. Both replacements copy the 1.0.0-RC3 originals line for line, plus the camera row. The web version escapes the camera text before putting it in the page.
4. Then it calls the module's normal `run()`.

The camera row reads `http://127.0.0.1:<LBCAM_PORT>/state` from ustreamer, caching it for 2 seconds. If that request fails, it asks `systemctl` whether `lbcamstream` is running, so the row can tell "stopped" apart from "starting".

Two small files switch the dashboards over to the launcher:

- `files/lbwebdash-camera.conf` is a systemd drop-in at `/etc/systemd/system/lbwebdash.service.d/camera.conf`. It replaces the web dashboard's `ExecStart`. LightBurn's unit file stays as it was.
- `files/lbdash` replaces `/usr/local/bin/lbdash`, the console launcher. The original (one line: `sudo /usr/bin/python3 /root/LBBridge/lbdash.pyc --cs`) is kept as `lbdash.orig` and comes back on uninstall.

## Files on the Bridge after install

| Path | From | Removed by uninstall |
|---|---|---|
| `/usr/local/bin/ustreamer`, `ustreamer-dump` | built from source | yes |
| `/usr/local/src/ustreamer/` | git clone | yes |
| `/etc/systemd/system/lbcamstream.service` | `files/lbcamstream.service` | yes |
| `/etc/default/lbcamstream` | `files/lbcamstream.conf` (only if missing) | yes |
| `/opt/lbcam/lbcam_dashboard.py` | `lib/lbcam_dashboard.py` | yes |
| `/etc/systemd/system/lbwebdash.service.d/camera.conf` | `files/lbwebdash-camera.conf` | yes |
| `/usr/local/bin/lbdash` (original kept as `lbdash.orig`) | `files/lbdash` | restored |
| `/etc/NetworkManager/conf.d/wifi-powersave-off.conf` | `files/wifi-powersave-off.conf` | with `--all` |
| `/etc/ssh/sshd_config` (`IPQoS none` added, original kept as `.orig`) | installer | restored with `--all` |
| `/etc/apt/sources.list` (legacy archive, original kept as `.orig`) | installer | restored with `--all` |
| apt packages: `build-essential`, `git`, `libevent-dev`, `libjpeg62-turbo-dev`, `libbsd-dev`, `v4l-utils` | installer | no |

## Adding support for a new Bridge version

1. Install on the new version. The camera stream doesn't depend on the Bridge version.
2. Check the dashboard log: `journalctl -u lbwebdash -n 20`. It'll say the version isn't tested.
3. Decompile the new `LBBridge/dash.pyc` and `LBBridge/webdash.pyc` (`uncompyle6` handles Python 3.7) and compare `Dashboard.update()` and `WebDash.index()` with the copies in `lib/lbcam_dashboard.py`.
4. If they match, add the version to `SUPPORTED_VERSIONS`. If they don't, update the copies to match first.
