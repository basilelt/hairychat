#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs the space mute integration test headless against the seeded Synapse.
# Usage: THEME=dark run.sh [extra flutter test args]
# Needs a Secret Service on Linux (flutter_secure_storage); dbus-run-session
# plus gnome-keyring-daemon provides one.
set -e
cd "$(dirname "$0")/../.."
SHOTS="${SHOTS_DIR:-/tmp/hairy-space-mute-shots}"
PORT="${PORT:-18709}"
THEME="${THEME:-light}"
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json

mkdir -p "$SHOTS"
dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x1000x24" flutter test integration_test/space_mute/space_mute_test.dart -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' \
    --dart-define=THEME='"$THEME"' \
    --dart-define=SHOTS_DIR='"$SHOTS"' "$@"
' "$@"
