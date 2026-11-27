# LightBurn Bridge Camera

Plug a USB camera into your LightBurn Bridge and use it in LightBurn over the network.

The Bridge (LightBurn's Raspberry Pi image for running a Ruida laser over Wi-Fi) only relays laser traffic. It has no camera support, so a USB camera normally has to plug into the computer running LightBurn. This project turns the Bridge into a network camera: it streams the USB camera as MJPEG over HTTP, and LightBurn picks that up with its **Network URL** camera option. The Bridge's own status screens also get a working **Camera** row.

LightBurn Software didn't make this and doesn't support it. It doesn't change how the Bridge talks to your laser.

## Contents

- [What you need](#what-you-need)
- [Install](#install)
- [Add the camera in LightBurn](#add-the-camera-in-lightburn)
- [Settings](#settings)
- [Bridge dashboards](#bridge-dashboards)
- [After reflashing or updating the Bridge](#after-reflashing-or-updating-the-bridge)
- [Uninstall](#uninstall)
- [Troubleshooting](#troubleshooting)
- [Security](#security)
- [How it works](docs/how-it-works.md)

## What you need

- **A LightBurn Bridge** on a Raspberry Pi. This was built and tested on Bridge **1.0.0-RC3** on a Pi 3B. The camera stream should work on other Bridge versions too; the dashboard camera row only turns on for versions it's been tested against.
- **The Bridge on your network over Wi-Fi**, set up the normal way through LightBurn's Bridge setup. You need its IP address. It's on the Bridge's web dashboard (open `http://lightburnbridge.local` in a browser) and on the screen if one's plugged into the Pi.
- **A USB camera that supports MJPEG.** Most UVC webcams do. Tested with a Logitech C270. Cameras that only do YUYV work too, but they're much heavier on a Pi 3B (see [Settings](#settings)).
- **A LightBurn version with network camera support** (LightBurn 2.x has a Network URL field in Camera Control).
- **SSH access to the Bridge.** The Bridge image has SSH turned on. The login is the Raspberry Pi default: user `pi`, password `raspberry`. Change that password once you're in (see [Security](#security)).
- **Internet access on the Bridge** during install. The installer pulls packages from the Raspbian archive and builds [ustreamer](https://github.com/pikvm/ustreamer) from GitHub.

## Install

Plug the camera into the Pi first. Option A works from any computer. Options B and C are there if you'd rather copy files over yourself.

### Option A: download it on the Bridge (Windows, macOS or Linux)

You only need an SSH connection to the Bridge. The Bridge downloads the files itself.

**1. Open a terminal.**

- **Windows 10 or 11:** open **PowerShell** (Start menu, type "PowerShell"). Windows already includes the `ssh` command.
- **macOS:** open **Terminal**.
- **Linux:** open your terminal app.

**2. Connect to the Bridge.** Replace `192.168.0.110` with your Bridge's IP:

```sh
ssh -o IPQoS=none pi@192.168.0.110
```

The first time, it asks whether to trust the Bridge's key. Type `yes`. The password is `raspberry` unless you've changed it, and nothing shows on screen while you type it. (The `-o IPQoS=none` part works around an SSH stall on the Pi's Wi-Fi until the installer fixes it. See [Troubleshooting](#troubleshooting).)

**3. Download and install.** On the Bridge, paste these three lines:

```sh
curl -L https://github.com/teamchrisfromthelc/lightburn-bridge-camera/archive/refs/heads/main.tar.gz | tar xz
cd lightburn-bridge-camera-main
sudo ./install.sh
```

When it finishes, it prints the camera URL. Type `exit` to close the SSH connection.

### Option B: deploy from macOS or Linux

If you've cloned the repo onto your computer, `deploy.sh` copies it to the Bridge and runs the installer in one step:

```sh
git clone https://github.com/teamchrisfromthelc/lightburn-bridge-camera.git
cd lightburn-bridge-camera
./deploy.sh 192.168.0.110
```

You'll get a password prompt unless you've set up an SSH key. On Windows, `deploy.sh` runs under [WSL](https://learn.microsoft.com/windows/wsl/install), but Option A or C is simpler.

### Option C: copy the folder over from Windows

Use this if you've already downloaded the repo, say with GitHub's **Code > Download ZIP**.

1. Extract the ZIP. You'll get a folder named `lightburn-bridge-camera-main`.
2. In PowerShell, go to the folder that *contains* it (for example `cd $HOME\Downloads`) and copy it to the Bridge:

   ```powershell
   scp -r -o IPQoS=none .\lightburn-bridge-camera-main pi@192.168.0.110:
   ```

   Keep the `:` on the end. It puts the folder in the `pi` user's home folder.
3. Connect and run the installer:

   ```powershell
   ssh -o IPQoS=none pi@192.168.0.110
   ```

   ```sh
   cd lightburn-bridge-camera-main
   sudo bash install.sh
   ```

Use `sudo bash install.sh` here, not `./install.sh`. Windows doesn't keep the file's executable flag, so `./install.sh` fails with "Permission denied".

If you'd rather click than type, [WinSCP](https://winscp.net/) copies the folder too (SFTP to the Bridge's IP, user `pi`), and [PuTTY](https://www.putty.org/) can stand in for the `ssh` command. Don't edit the scripts in Notepad, because Windows line endings break them on the Pi.

### What the installer does

The first run takes about a minute on a Pi 3B. It:

1. Points apt at `legacy.raspbian.org`, because Buster's original mirror is gone. The old file is kept as `/etc/apt/sources.list.orig`.
2. Installs build tools and the libraries ustreamer needs.
3. Builds ustreamer v6.61 and installs it to `/usr/local/bin`.
4. Adds `IPQoS none` to `/etc/ssh/sshd_config`, which stops SSH stalling on the Pi's Wi-Fi. The old file is kept as `sshd_config.orig`.
5. Turns off Wi-Fi power save, which otherwise adds 100 to 400 ms lag spikes.
6. Installs the `lbcamstream` service and its settings file, `/etc/default/lbcamstream`.
7. Adds the Camera row to the Bridge dashboards.

It ends by printing the camera URL. Running it again is safe. It keeps your settings and skips the ustreamer build if v6.61 is already installed.

## Add the camera in LightBurn

1. Open the stream in a browser first: `http://<bridge-ip>:8080/stream`. You should see live video. If you don't, sort that out before going into LightBurn (see [Troubleshooting](#troubleshooting)).
2. In LightBurn, open **Camera Control**, choose the network camera option and paste the same URL into the **Network URL** field. LightBurn's [camera troubleshooting page](https://docs.lightburnsoftware.com/2.2/Troubleshooting/CameraTroubleshooting/#network-cameras) covers this screen.
3. Calibrate the lens and camera alignment the same way you would for a USB camera.

Pick your final resolution before you calibrate. Calibration is tied to it, so changing `LBCAM_RESOLUTION` later means calibrating again.

For a still image, use `http://<bridge-ip>:8080/snapshot`.

## Settings

Settings live in `/etc/default/lbcamstream` on the Bridge. Edit it, then restart the service:

```sh
sudo nano /etc/default/lbcamstream
sudo systemctl restart lbcamstream
```

| Setting | Default | What it does |
|---|---|---|
| `LBCAM_DEVICE` | `/dev/video0` | Camera device. The first USB camera on a Bridge is `/dev/video0`. |
| `LBCAM_RESOLUTION` | `1280x720` | Capture size. Use one your camera lists for MJPEG (command below). |
| `LBCAM_FPS` | `10` | Frames per second sent out. LightBurn only needs a few. Lower it if Wi-Fi struggles. |
| `LBCAM_PORT` | `8080` | HTTP port. Don't use 80, which the Bridge dashboard already has. |
| `LBCAM_FORMAT` | `MJPEG` | Format to request from the camera. |
| `LBCAM_ENCODER` | `HW` | `HW` passes the camera's own JPEG frames through untouched. |
| `LBCAM_DEVICE_TIMEOUT` | `5` | Seconds to wait for a frame before resetting the camera. |
| `LBCAM_EXTRA_ARGS` | (empty) | Any other [ustreamer](https://github.com/pikvm/ustreamer) options. |

To see what your camera supports:

```sh
v4l2-ctl --list-formats-ext -d /dev/video0
```

Look for the `MJPG` section and pick a size from it. The C270, for example, goes up to `1280x960`.

If your camera has no MJPEG, set `LBCAM_FORMAT=YUYV` and `LBCAM_ENCODER=CPU`. The Pi then compresses every frame itself, so drop the resolution and frame rate (something like `800x600` at `5` fps on a Pi 3B).

## Bridge dashboards

The Bridge has two status screens: the console dashboard on a screen plugged into the Pi, and the web dashboard at `http://<bridge-ip>/`. Both have always had a "Camera:" heading in their code with nothing behind it. After install, both show a real Camera row:

| Row | Meaning |
|---|---|
| Green: `1280x960 @ 30 fps, 1 viewer(s) - http://...` | Streaming. The link is the URL for LightBurn. |
| Yellow: `No camera device found` | The service is running but no camera is plugged in. |
| Yellow: `Camera service not responding` | The service is running but not answering yet (often just starting up). |
| Red: `Camera service is not running` | The `lbcamstream` service is stopped or crashed. |

The fps shown is what the camera captures. The stream sends at `LBCAM_FPS`. LightBurn counts as a viewer whenever it has the camera open.

None of LightBurn's files get edited. A small launcher loads the Bridge's own dashboard code, adds the row and starts it (details in [How it works](docs/how-it-works.md#dashboard-camera-row)). On a Bridge version it hasn't been tested with, the dashboards start unchanged.

The camera service log is also on the web dashboard, at `http://<bridge-ip>/service_log/lbcamstream`.

## After reflashing or updating the Bridge

Updating the Bridge means flashing a new image, which wipes everything this project installed. Just install again.

Run the same [install](#install) steps again. Check your settings afterward, because the settings file goes back to the defaults.

The fresh image also has a new SSH host key, so `ssh` will warn that the host key changed. Clear the old one with `ssh-keygen -R <bridge-ip>` (that works on Windows too) and connect again. If you used an SSH key to log in, copy it back over with `ssh-copy-id pi@<bridge-ip>` (macOS and Linux).

To update to a newer version of this project, run the install again from the new copy. It keeps your settings.

## Uninstall

On the Bridge, from the folder you installed from:

```sh
sudo bash uninstall.sh          # remove the camera stream and dashboard changes
sudo bash uninstall.sh --all    # also undo the SSH, Wi-Fi and apt changes
```

If that folder's gone, download a fresh copy the same way as [Option A](#option-a-download-it-on-the-bridge-windows-macos-or-linux) and run it from there. With `deploy.sh` on macOS or Linux, use `./deploy.sh <bridge-ip> uninstall` (add `--all` for the extra cleanup).

Uninstall removes the service, the settings file, ustreamer and the dashboard launcher, and puts the Bridge's original console launcher back. The build packages stay installed. The console dashboard on the Pi's screen switches back at the next login or reboot.

## Troubleshooting

Start with the service status and log on the Bridge:

```sh
systemctl status lbcamstream
journalctl -u lbcamstream -n 50
```

**Black or nearly black image.** The camera's working but sees nothing. Check the room's lit and the lens isn't covered. Most webcams take a second or two to settle exposure after starting.

**"No camera device found" or `CAP: Device select() timeout` in the log.** Check the camera shows up: `lsusb` should list it and `ls /dev/video*` should show `/dev/video0`. If the log keeps showing `select() timeout`, raise `LBCAM_DEVICE_TIMEOUT`. Some cameras take a while to send the first frame.

**Camera not at `/dev/video0`.** If you have more than one camera, or the numbering changed, set `LBCAM_DEVICE`. For a path that doesn't change between reboots, use the one under `/dev/v4l/by-id/`.

**Stream is choppy or slow.** It's going over the Pi's 2.4 GHz Wi-Fi. A 1280x960 MJPEG frame is around 100 KB, so 10 fps needs about 8 Mbps. Lower `LBCAM_FPS` or `LBCAM_RESOLUTION`, or move the Pi closer to the router.

**LightBurn says the URL seems to be invalid.** Make sure the URL ends in `/stream` and opens as plain video in a browser. Check that your computer and the Bridge are on the same network.

**SSH freezes partway through a command or copy.** That's the Wi-Fi QoS problem the installer fixes on the Pi. Until then, adding `-o IPQoS=none` to `ssh` and `scp` keeps copies *to* the Pi working, as the install steps do (`deploy.sh` adds it for you). Large output *from* the Pi can still stall before the install, so don't copy big files off it until then. The normal install steps don't.

**`./install.sh: Permission denied`.** The copy lost its executable flag, which happens with files copied from Windows. Run `sudo bash install.sh` instead.

**`$'\r': command not found` or `bad interpreter` errors.** The scripts got Windows line endings, usually from opening them in a Windows editor. Download a fresh copy with Option A, or fix them on the Pi with `sed -i 's/\r$//' *.sh files/*`.

**ustreamer won't build.** Builds of the latest ustreamer fail on Buster with `media_v2_pad has no member named index`. The installer pins v6.61 for that reason. If someone changed `USTREAMER_TAG`, set it back.

**Dashboard has no Camera row.** Run `journalctl -u lbwebdash -n 20`. A line saying the Bridge "is not a tested version" means your Bridge version needs adding to `SUPPORTED_VERSIONS` in `lib/lbcam_dashboard.py` (after checking it still works).

## Security

- The stream has no password. Anyone on your network can view it. Don't forward port 8080 to the internet.
- Change the `pi` password from the default with `passwd`, because the Bridge has SSH turned on.

## License

[MIT](LICENSE). LightBurn and LightBurn Bridge belong to LightBurn Software. This repo doesn't contain any of their code.
