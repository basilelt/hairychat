#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Starts an isolated Synapse for the compression integration test and
# registers the test user. Usage: start_synapse.sh [port]
set -e
cd "$(dirname "$0")/../.."
PORT="${1:-18509}"
NAME=hairy-compress-synapse

docker rm -f "$NAME" 2>/dev/null || true
docker build -q -t fluffychat-synapse integration_test/synapse >/dev/null
docker run -d --name "$NAME" --tmpfs /data \
    --volume="$(pwd)/integration_test/synapse/data/homeserver.yaml":/data/homeserver.yaml:rw \
    --volume="$(pwd)/integration_test/synapse/data/localhost.log.config":/data/localhost.log.config:rw \
    -p "$PORT":80 fluffychat-synapse >/dev/null

while ! curl -fs "http://localhost:$PORT/_matrix/client/v3/login" >/dev/null 2>&1; do
    sleep 2
done
curl -fs -X POST "http://localhost:$PORT/_matrix/client/r0/register" \
    -H 'Content-Type: application/json' \
    -d '{"username":"alice","password":"AliceInWonderland","inhibit_login":true,"auth":{"type":"m.login.dummy"}}' >/dev/null
echo "Synapse up on $PORT"
