#!/usr/bin/env bash
set -euo pipefail

SYNAPSE_VERSION="${SYNAPSE_VERSION:-1.166.0}"
PORT="${SYNAPSE_PORT:-8008}"
WORK="${SYNAPSE_DIR:-$RUNNER_TEMP/synapse}"
SRC="$(cd "$(dirname "$0")/.." && pwd)/integration_test"

source "$SRC/data/integration_users.env"

rm -rf "$WORK"
mkdir -p "$WORK/data"
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install --quiet "matrix-synapse==$SYNAPSE_VERSION"

sed -e "s#/data/#$WORK/data/#g" -e "s#- port: 80\$#- port: $PORT#" \
  "$SRC/synapse/data/homeserver.yaml" >"$WORK/data/homeserver.yaml"
cp "$SRC/synapse/data/localhost.log.config" "$SRC/synapse/data/localhost.signing.key" "$WORK/data/"

"$WORK/venv/bin/python" -m synapse.app.homeserver -c "$WORK/data/homeserver.yaml" >"$WORK/synapse.log" 2>&1 &
echo $! >"$WORK/synapse.pid"

for _ in $(seq 1 60); do
  curl -fs "http://localhost:$PORT/_matrix/client/v3/login" >/dev/null && break
  sleep 2
done
curl -fs "http://localhost:$PORT/_matrix/client/v3/login" >/dev/null || { cat "$WORK/synapse.log"; exit 1; }

for u in "$USER1_NAME:$USER1_PW" "$USER2_NAME:$USER2_PW"; do
  curl -fS --retry 3 -XPOST -d "{\"username\":\"${u%%:*}\",\"password\":\"${u#*:}\",\"inhibit_login\":true,\"auth\":{\"type\":\"m.login.dummy\"}}" \
    "http://localhost:$PORT/_matrix/client/r0/register" >/dev/null
done
echo "Synapse ready on localhost:$PORT"
