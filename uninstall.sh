#!/bin/bash
# Remove lightburn-bridge-camera from a LightBurn Bridge.
#
#   sudo ./uninstall.sh         Remove the camera stream and dashboard changes.
#   sudo ./uninstall.sh --all   Also undo the network fixes and apt source change.
#
# Build packages installed by install.sh (build-essential, git, -dev libraries)
# are left in place.
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo $0" >&2; exit 1; }
ALL=0
case "${1:-}" in
    "") ;;
    --all) ALL=1 ;;
    *) echo "usage: sudo $0 [--all]" >&2; exit 1 ;;
esac

echo "== Camera stream"
systemctl disable --now lbcamstream.service 2>/dev/null || true
rm -f /etc/systemd/system/lbcamstream.service /etc/default/lbcamstream
rm -f /usr/local/bin/ustreamer /usr/local/bin/ustreamer-dump \
      /usr/local/share/man/man1/ustreamer.1.gz /usr/local/share/man/man1/ustreamer-dump.1.gz
rm -rf /usr/local/src/ustreamer

echo "== Dashboards"
rm -f /etc/systemd/system/lbwebdash.service.d/camera.conf
rmdir /etc/systemd/system/lbwebdash.service.d 2>/dev/null || true
if [ -f /usr/local/bin/lbdash.orig ]; then
    mv -f /usr/local/bin/lbdash.orig /usr/local/bin/lbdash
fi
rm -rf /opt/lbcam
systemctl daemon-reload
if systemctl cat lbwebdash.service >/dev/null 2>&1; then
    systemctl restart lbwebdash.service
fi

if [ "$ALL" -eq 1 ]; then
    echo "== Network fixes and apt sources"
    rm -f /etc/NetworkManager/conf.d/wifi-powersave-off.conf
    if [ -f /etc/ssh/sshd_config.orig ]; then
        mv -f /etc/ssh/sshd_config.orig /etc/ssh/sshd_config
        systemctl reload ssh
    fi
    if [ -f /etc/apt/sources.list.orig ]; then
        mv -f /etc/apt/sources.list.orig /etc/apt/sources.list
    fi
fi

echo
echo "Done. The console dashboard on the Pi's screen switches back at the next login or reboot."
