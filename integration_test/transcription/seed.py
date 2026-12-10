# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import json
import math
import os
import shutil
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE, OUT, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(OUT, exist_ok=True)
ORDER = ["en_short", "fr_short", "en_med", "fr_med", "mixed", "noise", "silence"]


def call(method, path, body=None, token=None, raw=None, ctype=None):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if token:
        req.add_header("Authorization", "Bearer " + token)
    if raw is not None:
        req.add_header("Content-Type", ctype)
    elif data is not None:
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


def txn():
    txn.n += 1
    return f"seed{txn.n}"


txn.n = 0


def send(room, token, content):
    r = call("PUT", f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/send/m.room.message/{txn()}",
             content, token)
    assert "_error" not in r, r


def send_voice(room, token, name):
    path = os.path.join(CLIPS, name + ".ogg")
    shutil.copy(path, os.path.join(OUT, name + ".ogg"))
    expected = os.path.join(CLIPS, name + ".txt")
    if os.path.exists(expected):
        shutil.copy(expected, os.path.join(OUT, name + ".txt"))
    with open(path, "rb") as f:
        data = f.read()
    q = urllib.parse.urlencode({"filename": name + ".ogg"})
    mxc = call("POST", "/_matrix/media/v3/upload?" + q, token=token, raw=data, ctype="audio/ogg")["content_uri"]
    ms = int(len(data) / 3.0)
    wave = [int(100 + 700 * abs(math.sin(i / 3.0))) for i in range(100)]
    send(room, token, {
        "msgtype": "m.audio", "body": name + ".ogg", "url": mxc,
        "info": {"mimetype": "audio/ogg", "size": len(data), "duration": ms},
        "org.matrix.msc1767.audio": {"duration": ms, "waveform": wave},
        "org.matrix.msc3245.voice": {},
    })


alice = register("alice", "AliceInWonderland")
bob = register("bob", "JoWirSchaffenDas")
room = call("POST", "/_matrix/client/v3/createRoom",
            {"name": "Transcription Test", "preset": "public_chat", "invite": ["@bob:localhost"]},
            alice)["room_id"]
call("POST", f"/_matrix/client/v3/join/{urllib.parse.quote(room)}", {}, bob)

for name in ORDER:
    if os.path.exists(os.path.join(CLIPS, name + ".ogg")):
        send_voice(room, bob, name)

with open(os.path.join(OUT, "room_id"), "w") as f:
    f.write(room)
print("room", room)
