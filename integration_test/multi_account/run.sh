#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs the desktop multi account test headless against the space mute Synapse
# (integration_test/space_mute/start_synapse.sh seeds alice and bob).
# The account window runs the app, not this test: build it and keep a copy,
# as flutter test overwrites the bundle.
# Usage: run.sh [extra flutter test args]
set -e
cd "$(dirname "$0")/../.."
PORT="${PORT:-18709}"
APP_DIR="$(mktemp -d)"
flutter build linux --debug
cp -r build/linux/x64/debug/bundle "$APP_DIR/"
BUNDLE="$APP_DIR/bundle/fluffychat"
export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json

dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x1000x24" flutter test integration_test/multi_account/multi_account_test.dart -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' \
    --dart-define=APP_BUNDLE='"$BUNDLE"' "$@"
' "$@"
