#!/usr/bin/env bash

# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Starts a throwaway Synapse and seeds a room with the voice clips found in
# $CLIPS_DIR (*.ogg, optional *.txt with the expected transcript).
set -e
cd "$(dirname "$0")/../.."
PORT="${1:-18209}"
NAME=hairy-transcription-synapse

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
python3 -I integration_test/transcription/seed.py "http://localhost:$PORT" "${SEED_OUT:-/tmp/hairy-transcription-seed}" "${CLIPS_DIR:?set CLIPS_DIR}"
