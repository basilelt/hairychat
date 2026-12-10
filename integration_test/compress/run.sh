#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs the compression integration test headless against the Synapse from
# start_synapse.sh. Usage: ASSETS_DIR=... OUT_DIR=... SHOTS_DIR=... run.sh [extra flutter test args]
# Needs a Secret Service on Linux (flutter_secure_storage); dbus-run-session
# plus gnome-keyring-daemon provides one.
set -e
cd "$(dirname "$0")/../.."
PORT="${PORT:-18509}"
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json

mkdir -p "$SHOTS_DIR" "$OUT_DIR"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$(mktemp -d)}"
dbus-run-session -- bash -c '
  echo -n test | ${KEYRING_CMD:-gnome-keyring-daemon} --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x900x24" flutter test ${TEST:-integration_test/compress/compress_test.dart} -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' \
    --dart-define=ASSETS_DIR='"$ASSETS_DIR"' \
    --dart-define=OUT_DIR='"$OUT_DIR"' \
    --dart-define=SHOTS_DIR='"$SHOTS_DIR"' \
    --dart-define=THEME='"${THEME:-light}"' \
    --dart-define=SHOTS_ONLY='"${SHOTS_ONLY:-false}"' "$@"
' "$@"
