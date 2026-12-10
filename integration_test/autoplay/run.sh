#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs an autoplay integration test headless against the seeded Synapse
# (start_synapse.sh). Usage: run.sh [test file] [extra flutter test args]
set -e
cd "$(dirname "$0")/../.."
TEST="${1:-integration_test/autoplay/autoplay_test.dart}"
shift || true
SHOTS="${SHOTS_DIR:-/tmp/hairy-autoplay-shots}"
PORT="${PORT:-18408}"
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json

mkdir -p "$SHOTS"
dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x1600x24" flutter test "$0" -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' \
    --dart-define=SHOTS_DIR='"$SHOTS"' "$@"
' "$TEST" "$@"
