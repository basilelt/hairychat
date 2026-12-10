<!--
SPDX-FileCopyrightText: 2019-Present Christian Kußowski
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Performance benchmark

`integration_test/perf/` is a regression benchmark: a seeding script that builds a
realistic heavy account on a local Synapse, a scenario suite that drives the app like a
user, and a threshold gate. Everything is machine readable (JSON).

## Seeded account

`seed_homeserver.py` creates (about 8 minutes on a laptop):

- `alice` (the account under test), `bob` (live load) and 520 helper users with names and avatars
- 308 rooms: 108 DMs (with `m.direct`), 150 groups (40 encrypted but empty, 60% with avatars),
  10 communities of 60 members, 5 bridge-like rooms with 500 members, 8 `Hot N` rooms
  with 400 messages each (images, edits, reactions, read receipts)
- 10 spaces with nested sub spaces and 20 children each
- a `Stickers` room with 12 packs of 50 images (`im.ponies.room_emotes`, `m.room.image_pack`)
  and the `im.ponies.emote_rooms` account data

`live_load.py` makes `bob` send messages and typing notifications to alice's rooms while a
scenario runs, so unread badges, the chat list and timelines update under sync load.

## Running it

```sh
# once: tools for a headless Linux run (gnome-keyring for flutter_secure_storage, dunst)
integration_test/perf/setup_keyring.sh

# homeserver (port 80, persistent volume), then seed it once
docker volume create hc-synapse
docker run --rm -v hc-synapse:/data busybox chown 991:991 /data
docker build -t fluffychat-synapse integration_test/synapse
docker run -d --name hc-synapse -v hc-synapse:/data \
  -v "$PWD/integration_test/synapse/data/homeserver.yaml":/data/homeserver.yaml \
  -v "$PWD/integration_test/synapse/data/localhost.log.config":/data/localhost.log.config \
  -p 80:80 fluffychat-synapse
python3 integration_test/perf/seed_homeserver.py

# log in once (snapshots the populated app database), then run the scenarios
integration_test/perf/run.sh login login
integration_test/perf/run.sh scenarios mylabel          # results: integration_test/perf/out/mylabel.json
python3 integration_test/perf/count_requests.py run.log integration_test/perf/out/mylabel.json
python3 integration_test/perf/thresholds.py check integration_test/perf/out/mylabel.json integration_test/perf/thresholds.json
```

`run.sh` runs under `xvfb-run` with an isolated `XDG_*` directory, restores the same app
snapshot before every run and starts the live load. Useful variables: `PERF_ONLY=a,b`
(scenario names), `PERF_IDLE_SECONDS`, `PERF_LIVE=0`, `PERF_PROFILE=true` (prints a Dart CPU
profile per scenario), `PERF_LAYOUT=wide` (desktop layout instead of the 450 dp phone layout).
Run the app's own `flutter drive` on a device with `run.sh scenarios label <device id>`;
the Linux-only parts (window resize, XDG isolation, live load) are skipped there.

Each result has: wall ms, build p50/p90/p99/worst (ms), missed build frames, frames,
process and UI-thread CPU ms, and (after `count_requests.py`) homeserver requests per
scenario. `summarize.py` prints the median of several runs; `thresholds.py generate` derives the
gate from them.

## Measuring caveats

- Xvfb rasterizes in software: use build/UI-thread numbers, never raster times.
- Frame times on a shared machine are noisy (the same scenario varied 20 to 80 ms in p99
  between runs); compare medians of three runs and prefer UI-thread CPU and request counts.
- Semantics are enabled by the driver in every run (about 12% of UI time is semantics tree
  flushing); a real device without a screen reader does not pay it.
- End-to-end encryption is not exercised: login skips the bootstrap and encrypted rooms are empty.

## Baseline

`integration_test/perf/baseline_table.md` holds the median of three full runs (phone layout,
live load on, shared 6-core machine). `thresholds.json` is the worst of those runs times 1.5.
Quiet idle (no live load, 120 s): 0 frames, 0 requests, about 1 s UI-thread CPU per 120 s.

## Not covered

Sending images and files, the reactions picker, jump to reply / unread marker, image zoom and
swipe, global search, key verification, warm start, and `send_text` (the send button tap does not
reach the server in the harness; reported as failed and excluded from gating).
