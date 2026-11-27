#!/bin/bash
# Copy this repo to a LightBurn Bridge over SSH and run the installer.
#
#   ./deploy.sh <bridge>                 Install or update.
#   ./deploy.sh <bridge> uninstall       Uninstall.
#   ./deploy.sh <bridge> uninstall --all Uninstall and undo the network fixes.
#
# <bridge> is an IP or hostname, with or without "user@" (default user: pi).
# You'll be asked for the Pi's password unless you've set up an SSH key.
set -euo pipefail

usage() { echo "usage: $0 <bridge-ip-or-host> [install|uninstall] [--all]" >&2; exit 1; }
[ $# -ge 1 ] || usage
TARGET=$1
ACTION=${2:-install}
EXTRA=${3:-}
case "$ACTION" in install|uninstall) ;; *) usage ;; esac
case "$TARGET" in *@*) ;; *) TARGET="pi@$TARGET" ;; esac

HERE="$(cd "$(dirname "$0")" && pwd)"
REMOTE_DIR=/tmp/lightburn-bridge-camera

# COPYFILE_DISABLE and --no-xattrs keep macOS metadata out of the archive.
# IPQoS=none avoids SSH stalls on the Pi's Wi-Fi (see docs/how-it-works.md).
COPYFILE_DISABLE=1 tar --no-xattrs -C "$HERE" -cf - \
        install.sh uninstall.sh files lib \
    | ssh -o IPQoS=none "$TARGET" \
        "rm -rf $REMOTE_DIR && mkdir -p $REMOTE_DIR && tar -C $REMOTE_DIR -xf - \
         && sudo bash $REMOTE_DIR/$ACTION.sh $EXTRA; rc=\$?; rm -rf $REMOTE_DIR; exit \$rc"
