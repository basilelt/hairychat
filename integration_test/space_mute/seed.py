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
    return r["access_token"], r["user_id"]


alice, alice_id = register("alice", "AliceInWonderland")
bob, bob_id = register("bob", "JoWirSchaffenDas")


def q(value):
    return urllib.parse.quote(value, safe="")


def create_room(name, token, space=False, public=False):
    body = {"name": name, "preset": "public_chat" if public else "private_chat"}
    if space:
        body["creation_content"] = {"type": "m.space"}
    return call("POST", "/_matrix/client/v3/createRoom", body, token)["room_id"]


def add_child(space, child):
    call("PUT", f"/_matrix/client/v3/rooms/{q(space)}/state/m.space.child/{q(child)}",
         {"via": ["localhost"]}, alice)


def bob_joins(room):
    call("POST", f"/_matrix/client/v3/rooms/{q(room)}/invite", {"user_id": bob_id}, alice)
    call("POST", f"/_matrix/client/v3/rooms/{q(room)}/join", {}, bob)


space = create_room("Alpha Space", alice, space=True)
sub = create_room("Beta Subspace", alice, space=True)
add_child(space, sub)

rooms = {}
for key, name, parent in [
    ("general", "General", space),
    ("random", "Random", space),
    ("deep", "Deep Chat", sub),
    ("outside", "Outside Chat", None),
]:
    rid = create_room(name, alice)
    bob_joins(rid)
    if parent:
        add_child(parent, rid)
    rooms[key] = rid

late = create_room("Late Chat", bob, public=True)
add_child(space, late)
rooms["late"] = late

call("PUT", f"/_matrix/client/v3/pushrules/global/room/{q(rooms['deep'])}",
     {"actions": []}, alice)

with open(os.path.join(OUT, "space_mute.json"), "w") as f:
    json.dump({"space": space, "sub": sub, "rooms": rooms}, f)
print("seeded", len(rooms), "rooms")
