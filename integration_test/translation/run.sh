#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026-Present HairyChat contributors
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs the translation integration test on Linux against a throwaway local Synapse.
# Env: SHOTS (screenshot dir), PORT (Synapse port, default 18309)
set -euo pipefail
cd "$(dirname "$0")/../.."
port=${PORT:-18309}
name=hairy-translate-synapse
export SHOTS=${SHOTS:-$PWD/build/translate-shots}
mkdir -p "$SHOTS"
docker rm -f "$name" >/dev/null 2>&1 || true
docker build -q -t fluffychat-synapse integration_test/synapse >/dev/null
docker run -d --name "$name" --tmpfs /data \
  --volume="$PWD/integration_test/synapse/data/homeserver.yaml":/data/homeserver.yaml:rw \
  --volume="$PWD/integration_test/synapse/data/localhost.log.config":/data/localhost.log.config:rw \
  -p "$port":80 fluffychat-synapse >/dev/null
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
until curl -fs "http://localhost:$port/_matrix/client/v3/login" >/dev/null; do sleep 2; done
source integration_test/data/integration_users.env
for u in "$USER1_NAME:$USER1_PW" "$USER2_NAME:$USER2_PW"; do
  curl -fsS -XPOST -d "{\"username\":\"${u%%:*}\",\"password\":\"${u#*:}\",\"inhibit_login\":true,\"auth\":{\"type\":\"m.login.dummy\"}}" \
    "http://localhost:$port/_matrix/client/r0/register" >/dev/null
done
python3 integration_test/translation/seed_synapse.py "http://localhost:$port" >/dev/null

root=${TRANSLATE_TEST_ROOT:-$HOME/.cache/hairychat-translate-test}
rm -rf "$root/home"
mkdir -p "$root/home"
export XDG_DATA_HOME=$root/home/data XDG_CONFIG_HOME=$root/home/config XDG_CACHE_HOME=$root/home/cache
export NO_AT_BRIDGE=1
export __EGL_VENDOR_LIBRARY_FILENAMES=${__EGL_VENDOR_LIBRARY_FILENAMES:-/usr/share/glvnd/egl_vendor.d/50_mesa.json}
gk=${GK_ROOT:-$HOME/.cache/hairychat-perf/gk}
keyring=""
if [ -x "$gk/usr/bin/gnome-keyring-daemon" ]; then
  export LD_LIBRARY_PATH=$gk/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}
  keyring="echo -n test | $gk/usr/bin/gnome-keyring-daemon --unlock --components=secrets >/dev/null; GK=\$(pgrep -n -x gnome-keyring-d); trap 'kill \$GK 2>/dev/null' EXIT;"
fi
dbus-run-session -- bash -c "$keyring"' xvfb-run -a -s "-screen 0 1280x800x24" "$@"' _ \
  flutter test integration_test/translation/translation_test.dart -d linux \
  --dart-define=HOMESERVER=localhost:"$port" --dart-define=SHOTS="$SHOTS"
