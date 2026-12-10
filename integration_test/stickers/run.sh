#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs a sticker integration test headless against the seeded Synapse.
# Usage: run.sh [test file] [extra flutter test args]
# Needs a Secret Service on Linux (flutter_secure_storage); dbus-run-session
# plus gnome-keyring-daemon provides one.
set -e
cd "$(dirname "$0")/../.."
TEST="${1:-integration_test/stickers/sticker_test.dart}"
shift || true
OUT="${SEED_OUT:-/tmp/hairy-seed}"
SHOTS="${SHOTS_DIR:-/tmp/hairy-shots}"
PORT="${PORT:-18008}"
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json

mkdir -p "$SHOTS"
dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x900x24" flutter test "$0" -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' \
    --dart-define=SEED_ROOM_FILE='"$OUT"'/room_id \
    --dart-define=SHOTS_DIR='"$SHOTS"' "$@"
' "$TEST" "$@"
