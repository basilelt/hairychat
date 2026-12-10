#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Linux only: flutter_secure_storage needs a Secret Service. This unpacks gnome-keyring
# (no root needed) into ~/.cache/hairychat-perf/gk. Skip if gnome-keyring is installed.
# Also unpacks dunst: the live-sync benchmark triggers desktop notifications, which need a daemon.
set -euo pipefail
gk=${GK_ROOT:-$HOME/.cache/hairychat-perf/gk}
mkdir -p "$gk/debs" && cd "$gk/debs"
apt-get download gnome-keyring libgck-1-0 libgcr-base-3-1 libgcr-ui-3-1
for d in *.deb; do dpkg -x "$d" "$gk"; done
echo "unpacked into $gk"

dunst=${DUNST_ROOT:-$HOME/.cache/hairychat-perf/dunst}
mkdir -p "$dunst/debs" && cd "$dunst/debs"
apt-get download dunst
dpkg -x dunst_*.deb "$dunst/root"
