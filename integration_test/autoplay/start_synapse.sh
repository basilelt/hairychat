#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Starts an isolated Synapse for the autoplay integration test and seeds it.
# Usage: start_synapse.sh [port]
set -e
cd "$(dirname "$0")/../.."
PORT="${1:-18408}"
NAME=hairy-autoplay-synapse

docker rm -f "$NAME" 2>/dev/null || true
docker build -q -t fluffychat-synapse integration_test/synapse >/dev/null
docker run -d --name "$NAME" --tmpfs /data \
    --volume="$(pwd)/integration_test/synapse/data/homeserver.yaml":/data/homeserver.yaml:rw \
    --volume="$(pwd)/integration_test/synapse/data/localhost.log.config":/data/localhost.log.config:rw \
    -p "$PORT":80 fluffychat-synapse >/dev/null

while ! curl -fs "http://localhost:$PORT/_matrix/client/v3/login" >/dev/null 2>&1; do
    sleep 2
done
echo "Synapse up on $PORT"
python3 -I integration_test/autoplay/seed.py "http://localhost:$PORT" "${SEED_OUT:-/tmp/hairy-autoplay-seed}"
