#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs the app's transcript sync against a real hairy-server device (from the
# matrix-stack repo) on a throwaway Synapse, with a real Wyoming Whisper server
# (HAIRY_WYOMING_ADDR, host:port) and translation API (HAIRY_TRANSLATE_URL).
set -euo pipefail
cd "$(dirname "$0")/../.."
SERVER_SRC="${HAIRY_SERVER_SRC:?path to matrix-stack/hairy-server}"
VOICE="${VOICE_FILE:?a short French voice message as .ogg}"
PORT="${PORT:-18909}"
SYN=hairy-cross-synapse
SRV=hairy-cross-server
trap 'docker rm -f "$SYN" "$SRV" >/dev/null 2>&1 || true' EXIT

docker rm -f "$SYN" "$SRV" >/dev/null 2>&1 || true
docker build -q -t fluffychat-synapse integration_test/synapse >/dev/null
docker build -q -t hairy-server:cross "$SERVER_SRC" >/dev/null
docker run -d --name "$SYN" --tmpfs /data \
    --volume="$(pwd)/integration_test/synapse/data/homeserver.yaml":/data/homeserver.yaml:rw \
    --volume="$(pwd)/integration_test/synapse/data/localhost.log.config":/data/localhost.log.config:rw \
    -p "$PORT":80 fluffychat-synapse >/dev/null
HS="http://localhost:$PORT"
until curl -fs "$HS/_matrix/client/v3/login" >/dev/null 2>&1; do sleep 2; done

for u in alice:AliceInWonderland bob:JoWirSchaffenDas; do
    curl -fs -XPOST "$HS/_matrix/client/v3/register" -H 'Content-Type: application/json' \
        -d "{\"username\":\"${u%%:*}\",\"password\":\"${u#*:}\",\"auth\":{\"type\":\"m.login.dummy\"},\"inhibit_login\":true}" >/dev/null
done
TOKEN=$(curl -fs -XPOST "$HS/_matrix/client/v3/login" -H 'Content-Type: application/json' \
    -d '{"type":"m.login.password","identifier":{"type":"m.id.user","user":"alice"},"password":"AliceInWonderland","device_id":"HAIRYSRV","initial_device_display_name":"HairyChat server"}' \
    | python3 -c 'import json,sys;print(json.load(sys.stdin)["access_token"])')

docker run -d --name "$SRV" --network host \
    -e HAIRY_HOMESERVER="$HS" -e HAIRY_USER_ID=@alice:localhost \
    -e HAIRY_ACCESS_TOKEN="$TOKEN" -e HAIRY_DEVICE_ID=HAIRYSRV \
    -e HAIRY_WYOMING_ADDR="${HAIRY_WYOMING_ADDR:?host:port of a Wyoming Whisper server}" \
    -e HAIRY_TRANSLATE_URL="${HAIRY_TRANSLATE_URL:?base URL of the translation API}" \
    hairy-server:cross >/dev/null

export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json
status=0
dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets --foreground >/dev/null 2>&1 &
  sleep 3
  xvfb-run -a -s "-screen 0 1280x900x24" flutter test integration_test/transcription/server_cross_test.dart -d linux \
    --dart-define=HOMESERVER=localhost:'"$PORT"' --dart-define=VOICE_FILE='"$VOICE"'
' || status=$?
[ "$status" = 0 ] || docker logs "$SRV" 2>&1 | tail -40
exit "$status"
