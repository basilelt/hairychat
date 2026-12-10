#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Headless transcription integration test against the seeded Synapse.
# Needs a Secret Service on Linux (dbus-run-session + gnome-keyring-daemon) and
# the native library: cmake -S packages/hairy_whisper/src -B build/hw
set -e
cd "$(dirname "$0")/../.."
OUT="${SEED_OUT:-/tmp/hairy-transcription-seed}"
SHOTS="${SHOTS_DIR:-/tmp/hairy-transcription-shots}"
PORT="${PORT:-18209}"
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json

mkdir -p "$SHOTS"
dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x900x24" flutter test integration_test/transcription/transcription_test.dart -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' \
    --dart-define=SEED_DIR='"$OUT"' \
    --dart-define=SHOTS_DIR='"$SHOTS"' "$@"
' "$@"
