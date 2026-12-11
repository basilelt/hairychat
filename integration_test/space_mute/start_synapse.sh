#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Starts an isolated, seeded Synapse for the space mute test.
# Usage: start_synapse.sh [port]
set -e
cd "$(dirname "$0")/../.."
PORT="${1:-18709}"
NAME="${SYNAPSE_NAME:-hairy-space-mute-synapse}"

CONFIG="$(mktemp -d)"
cp integration_test/synapse/data/homeserver.yaml integration_test/synapse/data/localhost.log.config "$CONFIG"/
printf 'rc_room_creation:\n  per_second: 1000\n  burst_count: 1000\n' >>"$CONFIG/homeserver.yaml"

docker rm -f "$NAME" 2>/dev/null || true
docker build -q -t fluffychat-synapse integration_test/synapse >/dev/null
docker run -d --name "$NAME" --tmpfs /data \
    --volume="$CONFIG/homeserver.yaml":/data/homeserver.yaml:rw \
    --volume="$CONFIG/localhost.log.config":/data/localhost.log.config:rw \
    -p "$PORT":80 fluffychat-synapse >/dev/null

while ! curl -fs "http://localhost:$PORT/_matrix/client/v3/login" >/dev/null 2>&1; do
    sleep 2
done
echo "Synapse up on $PORT"
python3 -I integration_test/space_mute/seed.py "http://localhost:$PORT" "${SEED_OUT:-/tmp/hairy-space-mute-seed}"
