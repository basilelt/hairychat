#!/usr/bin/env bash
# Linux only: flutter_secure_storage needs a Secret Service. This unpacks gnome-keyring
# (no root needed) into ~/.cache/hairychat-perf/gk. Skip if gnome-keyring is installed.
set -euo pipefail
gk=${GK_ROOT:-$HOME/.cache/hairychat-perf/gk}
mkdir -p "$gk/debs" && cd "$gk/debs"
apt-get download gnome-keyring libgck-1-0 libgcr-base-3-1 libgcr-ui-3-1
for d in *.deb; do dpkg -x "$d" "$gk"; done
echo "unpacked into $gk"
