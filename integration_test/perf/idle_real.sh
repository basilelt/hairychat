#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Usage: idle_real.sh [seconds]
# Runs the plain profile bundle (no test binding) on the logged-in snapshot and prints the
# CPU time used by every thread while the app idles on the chat list.
set -euo pipefail
secs=${1:-60}
root=${PERF_ROOT:-$HOME/.cache/hairychat-perf}
repo=$(cd "$(dirname "$0")/../.." && pwd)
home=$root/home-real
rm -rf "$home" && cp -a "$root/snapshot" "$home"
export FLUTTER_ENGINE_SWITCHES=1 FLUTTER_ENGINE_SWITCH_1=enable-dart-profiling=true
export NO_AT_BRIDGE=1 XDG_DATA_HOME=$home/data XDG_CONFIG_HOME=$home/config XDG_CACHE_HOME=$home/cache
export __EGL_VENDOR_LIBRARY_FILENAMES=${__EGL_VENDOR_LIBRARY_FILENAMES:-/usr/share/glvnd/egl_vendor.d/50_mesa.json}
gk=${GK_ROOT:-$root/gk}
export LD_LIBRARY_PATH=$gk/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}
dbus-run-session -- bash -c "echo -n perf | $gk/usr/bin/gnome-keyring-daemon --unlock --components=secrets >/dev/null
xvfb-run -a -s '-screen 0 1280x800x24' bash -c '
$repo/build/linux/x64/profile/bundle/fluffychat >/tmp/idle_real.out 2>&1 &
pid=\$!
sleep ${IDLE_WARMUP:-25}
snap() { for t in /proc/\$pid/task/*; do echo \"\$(basename \$t):\$(cat \$t/comm | tr \" \" _) \$(awk \"{print \\\$14+\\\$15}\" \$t/stat)\"; done; }
snap | sort > /tmp/idle_real.a
if [ -n \"\${PROFILE:-}\" ]; then
url=\$(grep -o \"http://127.0.0.1:[0-9]*/[^ ]*/\" /tmp/idle_real.out | head -1)
(cd $repo && dart run integration_test/perf/real_profile.dart \$url $secs)
else
sleep $secs
fi
snap | sort > /tmp/idle_real.b
kill \$pid
join -j1 /tmp/idle_real.a /tmp/idle_real.b | awk \"{d=\\\$3-\\\$2; if (d>0) print d*10\\\" ms \\\"\\\$1}\" | sort -rn | head -12
'"
