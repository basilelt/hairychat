#!/usr/bin/env bash
# Usage: integration_test/perf/run.sh <login|scenarios> <label> [device]
#   login      logs alice in once, waits for the first sync and snapshots the app data
#   scenarios  restores the snapshot (identical populated DB every run), runs all scenarios
# Env: PERF_HOME (isolated app data dir), PERF_OUT (result dir), HOMESERVER, PERF_IDLE_SECONDS
set -euo pipefail
phase=${1:-scenarios}
label=${2:-run}
device=${3:-linux}
root=${PERF_ROOT:-$HOME/.cache/hairychat-perf}
export PERF_OUT=${PERF_OUT:-$PWD/perf_out} PERF_LABEL=$label
mkdir -p "$PERF_OUT"
cmd=(flutter drive --profile -d "$device"
  --driver=integration_test/perf/driver.dart
  --target=integration_test/perf/perf_test.dart
  --dart-define=HOMESERVER="${HOMESERVER:-localhost}"
  --dart-define=PERF_PHASE="$phase" --dart-define=PERF_LABEL="$label"
  --dart-define=PERF_IDLE_SECONDS="${PERF_IDLE_SECONDS:-120}" --dart-define=PERF_LAYOUT="${PERF_LAYOUT:-narrow}")
if [ "$device" != linux ]; then
  PERF_OUT=$PERF_OUT "${cmd[@]}"
  exit
fi
export __EGL_VENDOR_LIBRARY_FILENAMES=${__EGL_VENDOR_LIBRARY_FILENAMES:-/usr/share/glvnd/egl_vendor.d/50_mesa.json}
home=$root/home
if [ "$phase" = login ]; then
  rm -rf "$home" "$root/snapshot"
elif [ -d "$root/snapshot" ]; then
  rm -rf "$home"
  cp -a "$root/snapshot" "$home"
fi
mkdir -p "$home"
export XDG_DATA_HOME=$home/data XDG_CONFIG_HOME=$home/config XDG_CACHE_HOME=$home/cache
gk=${GK_ROOT:-$root/gk}
if [ -x "$gk/usr/bin/gnome-keyring-daemon" ]; then
  export LD_LIBRARY_PATH=$gk/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}
  keyring="echo -n perf | $gk/usr/bin/gnome-keyring-daemon --unlock --components=secrets >/dev/null;"
else
  keyring=""
fi
dbus-run-session -- bash -c "$keyring"' exec nice -n 10 xvfb-run -a -s "-screen 0 1280x800x24" "$@"' _ "${cmd[@]}"
if [ "$phase" = login ]; then
  rm -rf "$root/snapshot" && cp -a "$home" "$root/snapshot"
fi
