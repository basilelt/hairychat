# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = sys.argv[1]
OUT = sys.argv[2]
os.makedirs(OUT, exist_ok=True)

ROOMS = 30
MESSAGE = "launch codes are 1234"


def call(method, path, body=None, token=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if token:
        req.add_header("Authorization", "Bearer " + token)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return {"_error": e.code, "body": e.read().decode()}


def register(name, pw):
    call("POST", "/_matrix/client/r0/register", {
        "username": name, "password": pw, "inhibit_login": True,
        "auth": {"type": "m.login.dummy"}})
    r = call("POST", "/_matrix/client/v3/login", {
        "type": "m.login.password",
        "identifier": {"type": "m.id.user", "user": name}, "password": pw})
    return r["access_token"]


alice = register("alice", "AliceInWonderland")
register("bob", "JoWirSchaffenDas")

room_ids = []
for i in range(ROOMS):
    r = call("POST", "/_matrix/client/v3/createRoom", {
        "name": f"Canary Room {i:02d}",
        "topic": f"Topic canary {i:02d}",
        "preset": "private_chat",
    }, alice)
    rid = r["room_id"]
    room_ids.append(rid)
    for n in range(3):
        call("PUT", f"/_matrix/client/v3/rooms/{urllib.parse.quote(rid)}/send/m.room.message/seed{i}x{n}",
             {"msgtype": "m.text", "body": f"{MESSAGE} {i}-{n}"}, alice)

space = call("POST", "/_matrix/client/v3/createRoom", {
    "name": "Canary Space Hq",
    "preset": "private_chat",
    "creation_content": {"type": "m.space"},
}, alice)["room_id"]
for rid in room_ids[:8]:
    call("PUT", f"/_matrix/client/v3/rooms/{urllib.parse.quote(space)}/state/m.space.child/{urllib.parse.quote(rid)}",
         {"via": ["localhost"]}, alice)

with open(os.path.join(OUT, "canaries.json"), "w") as f:
    json.dump({"rooms": room_ids, "space": space, "message": MESSAGE}, f)
print("seeded", len(room_ids), "rooms and a space")
