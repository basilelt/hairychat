# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import json
import math
import os
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = sys.argv[1]
OUT = sys.argv[2]
os.makedirs(OUT, exist_ok=True)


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


def make_voice(path, seconds, freq):
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i",
         f"sine=frequency={freq}:duration={seconds}", "-c:a", "libopus", "-b:a", "24k", path],
        check=True)


def txn():
    txn.n += 1
    return f"seed{txn.n}"


txn.n = 0


def send(room, token, content):
    r = call("PUT", f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/send/m.room.message/{txn()}",
             content, token)
    assert "_error" not in r, r


def send_voice(room, token, name, seconds, freq):
    path = os.path.join(OUT, name + ".ogg")
    make_voice(path, seconds, freq)
    with open(path, "rb") as f:
        data = f.read()
    q = urllib.parse.urlencode({"filename": name + ".ogg"})
    mxc = call("POST", "/_matrix/media/v3/upload?" + q, token=token, raw=data, ctype="audio/ogg")["content_uri"]
    ms = int(seconds * 1000)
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
            {"name": "Voice Test", "preset": "public_chat", "invite": ["@bob:localhost"]},
            alice)["room_id"]
call("POST", f"/_matrix/client/v3/join/{urllib.parse.quote(room)}", {}, bob)

send_voice(room, bob, "voice1", 6, 330)
send_voice(room, bob, "voice2", 6, 440)
send_voice(room, bob, "voice3", 4, 550)
send(room, bob, {"msgtype": "m.text", "body": "break"})
send_voice(room, bob, "voice4", 16, 660)

with open(os.path.join(OUT, "room_id"), "w") as f:
    f.write(room)
print("room", room)
