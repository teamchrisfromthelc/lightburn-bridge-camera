#!/bin/bash
# Install a USB camera stream on a LightBurn Bridge (Raspberry Pi).
# Safe to re-run: settings in /etc/default/lbcamstream are kept.
#
# Run on the Bridge from a copy of this repo:  sudo ./install.sh
# Or from your computer:                       ./deploy.sh <bridge-ip>
#
# See README.md for details.
set -euo pipefail

USTREAMER_REPO=https://github.com/pikvm/ustreamer.git
# v6.62 and later need kernel media headers newer than Buster ships.
USTREAMER_TAG=v6.61
USTREAMER_SRC=/usr/local/src/ustreamer
BRIDGE_DIR=/root/LBBridge
CONFIG=/etc/default/lbcamstream
HERE="$(cd "$(dirname "$0")" && pwd)"

log() { printf '\n== %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }

# --- Preflight ---------------------------------------------------------------

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo $0" >&2; exit 1; }
for f in files/lbcamstream.service files/lbcamstream.conf files/lbdash \
         files/lbwebdash-camera.conf files/wifi-powersave-off.conf lib/lbcam_dashboard.py; do
    [ -f "$HERE/$f" ] || { echo "Missing $f. Run from a full copy of the repo." >&2; exit 1; }
done

IS_BRIDGE=0
if [ -d "$BRIDGE_DIR/LBBridge" ]; then
    IS_BRIDGE=1
else
    warn "$BRIDGE_DIR not found. This doesn't look like a LightBurn Bridge."
    warn "Installing the camera stream only (no dashboard changes)."
fi
if [ "$(cut -d. -f1 /etc/debian_version 2>/dev/null)" != "10" ]; then
    warn "Expected Raspberry Pi OS Buster (Debian 10). Continuing anyway."
fi

# --- Packages ----------------------------------------------------------------

log "apt: package sources"
# Buster's original mirror is gone. Point it at the legacy archive.
if grep -qs "raspbian.raspberrypi.org/raspbian/ buster" /etc/apt/sources.list; then
    cp -n /etc/apt/sources.list /etc/apt/sources.list.orig
    sed -i 's#http://raspbian.raspberrypi.org/raspbian/#http://legacy.raspbian.org/raspbian/#' /etc/apt/sources.list
    echo "Switched to legacy.raspbian.org (original kept as sources.list.orig)"
fi
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    build-essential git libevent-dev libjpeg62-turbo-dev libbsd-dev v4l-utils

# --- ustreamer ---------------------------------------------------------------

log "ustreamer ${USTREAMER_TAG}"
if [ "$(/usr/local/bin/ustreamer --version 2>/dev/null || true)" = "${USTREAMER_TAG#v}" ]; then
    echo "Already installed"
else
    [ -d "$USTREAMER_SRC/.git" ] || git clone -q "$USTREAMER_REPO" "$USTREAMER_SRC"
    git -C "$USTREAMER_SRC" fetch -q --tags
    git -C "$USTREAMER_SRC" checkout -q "$USTREAMER_TAG"
    make -C "$USTREAMER_SRC" clean >/dev/null
    echo "Building (takes a few minutes on a Pi 3B)..."
    make -C "$USTREAMER_SRC" -j3 >/dev/null
    make -C "$USTREAMER_SRC" install PREFIX=/usr/local >/dev/null
    /usr/local/bin/ustreamer --version
fi

# --- Network fixes -----------------------------------------------------------

log "sshd: turn off QoS marking"
# Marked SSH packets stall on the Pi 3B's Wi-Fi during large transfers.
if ! grep -q "^IPQoS" /etc/ssh/sshd_config; then
    cp -n /etc/ssh/sshd_config /etc/ssh/sshd_config.orig
    echo "IPQoS none" >> /etc/ssh/sshd_config
    sshd -t && systemctl reload ssh
fi

log "Wi-Fi power save off"
install -D -m 644 "$HERE/files/wifi-powersave-off.conf" \
    /etc/NetworkManager/conf.d/wifi-powersave-off.conf
if ip link show wlan0 >/dev/null 2>&1; then
    /sbin/iw dev wlan0 set power_save off || true
fi

# --- Camera stream service ---------------------------------------------------

log "lbcamstream service"
if [ -f "$CONFIG" ]; then
    echo "Keeping existing $CONFIG"
else
    install -m 644 "$HERE/files/lbcamstream.conf" "$CONFIG"
fi
install -m 644 "$HERE/files/lbcamstream.service" /etc/systemd/system/lbcamstream.service
systemctl daemon-reload
systemctl enable lbcamstream.service >/dev/null
systemctl restart lbcamstream.service

# --- Dashboards --------------------------------------------------------------

if [ "$IS_BRIDGE" -eq 1 ]; then
    log "Dashboards: add the Camera row"
    install -d -m 755 /opt/lbcam
    install -m 644 "$HERE/lib/lbcam_dashboard.py" /opt/lbcam/lbcam_dashboard.py
    install -D -m 644 "$HERE/files/lbwebdash-camera.conf" \
        /etc/systemd/system/lbwebdash.service.d/camera.conf
    # Keep the Bridge's console launcher so uninstall.sh can restore it.
    if [ -f /usr/local/bin/lbdash ] && ! grep -q lbcam_dashboard /usr/local/bin/lbdash; then
        cp -n /usr/local/bin/lbdash /usr/local/bin/lbdash.orig
    fi
    install -m 755 "$HERE/files/lbdash" /usr/local/bin/lbdash
    systemctl daemon-reload
    systemctl restart lbwebdash.service
fi

# --- Result ------------------------------------------------------------------

sleep 3
log "Status"
if systemctl is-active --quiet lbcamstream.service; then
    echo "lbcamstream: running"
else
    echo "lbcamstream: NOT running. Check: journalctl -u lbcamstream" >&2
    exit 1
fi
if [ "$IS_BRIDGE" -eq 1 ]; then
    if systemctl is-active --quiet lbwebdash.service; then
        echo "lbwebdash:   running"
    else
        echo "lbwebdash:   NOT running. Check: journalctl -u lbwebdash" >&2
    fi
fi

PORT=$(sed -n 's/^LBCAM_PORT=//p' "$CONFIG")
IP=$(hostname -I | awk '{print $1}')
echo
echo "Camera URL for LightBurn: http://${IP}:${PORT}/stream"
echo "Settings:                 $CONFIG"
