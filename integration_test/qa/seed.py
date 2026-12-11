# SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import json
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


def upload(token, path, name, ctype):
    with open(path, "rb") as f:
        data = f.read()
    q = urllib.parse.urlencode({"filename": name})
    r = call("POST", "/_matrix/media/v3/upload?" + q, token=token, raw=data, ctype=ctype)
    return r["content_uri"], len(data)


alice = register("alice", "AliceInWonderland")
bob = register("bob", "JoWirSchaffenDas")
q = urllib.parse.quote
txn = [0]


def send(room, token, content, typ="m.room.message"):
    txn[0] += 1
    r = call("PUT", f"/_matrix/client/v3/rooms/{q(room)}/send/{typ}/qa{txn[0]}", content, token)
    assert "_error" not in r, r
    return r["event_id"]


def text(room, token, body):
    return send(room, token, {"msgtype": "m.text", "body": body})


def create(name, token, **kw):
    r = call("POST", "/_matrix/client/v3/createRoom", {"name": name, **kw}, token)
    assert "_error" not in r, r
    return r["room_id"]


alice_id = "@alice:localhost"
bob_id = "@bob:localhost"

tmp = os.path.join(OUT, "media")
os.makedirs(tmp, exist_ok=True)
png = os.path.join(tmp, "photo.png")
subprocess.run(["convert", "-size", "640x480", "gradient:blue-orange", png], check=True)
png_up = upload(bob, png, "photo.png", "image/png")
subprocess.run(["ffmpeg", "-y", "-f", "lavfi", "-i", "testsrc=size=480x270:rate=24", "-t", "3", "-an",
                "-c:v", "libx264", "-pix_fmt", "yuv420p", os.path.join(tmp, "clip.mp4")], check=True, capture_output=True)
subprocess.run(["ffmpeg", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=3", "-c:a", "libopus",
                os.path.join(tmp, "voice.ogg")], check=True, capture_output=True)
voice_up = upload(bob, os.path.join(tmp, "voice.ogg"), "voice.ogg", "audio/ogg")
with open(os.path.join(tmp, "notes.txt"), "w") as f:
    f.write("example notes\n")

main = create("QA General", bob, preset="private_chat", invite=[alice_id], topic="Example topic for QA")
call("POST", f"/_matrix/client/v3/join/{q(main)}", {}, alice)
first = text(main, bob, "Welcome to the QA room")
text(main, alice, "Hello **bold** and _italic_ with `code`")
long = text(main, bob, "A very long message that should wrap across several lines in both narrow and wide layouts without clipping any of the text. " * 3)
text(main, bob, "See https://example.com/path for details")
for i in range(40):
    text(main, bob if i % 3 else alice, f"Filler message number {i}")
send(main, bob, {"msgtype": "m.image", "body": "photo.png", "url": png_up[0],
                 "info": {"mimetype": "image/png", "size": png_up[1], "w": 640, "h": 480}})
send(main, bob, {"msgtype": "m.file", "body": "report-with-a-quite-long-file-name-for-wrapping.pdf",
                 "url": png_up[0], "info": {"mimetype": "application/pdf", "size": 123456}})
send(main, bob, {"msgtype": "m.audio", "body": "Voice message", "url": voice_up[0],
                 "info": {"mimetype": "audio/ogg", "size": voice_up[1], "duration": 3000},
                 "org.matrix.msc3245.voice": {},
                 "org.matrix.msc1767.audio": {"duration": 3000, "waveform": [200, 600, 1000, 400, 800, 300, 900, 100] * 8}})
reply_to = text(main, bob, "Reply to me please")
send(main, alice, {"msgtype": "m.text", "body": "> <@bob:localhost> Reply to me please\n\nThis is a reply",
                   "m.relates_to": {"m.in_reply_to": {"event_id": reply_to}}})
ed = text(main, alice, "Typo in this mesage")
send(main, alice, {"msgtype": "m.text", "body": "* Fixed in this message",
                   "m.new_content": {"msgtype": "m.text", "body": "Fixed in this message"},
                   "m.relates_to": {"rel_type": "m.replace", "event_id": ed}})
for key in ["\U0001F44D", "❤️"]:
    send(main, bob, {"m.relates_to": {"rel_type": "m.annotation", "event_id": reply_to, "key": key}}, "m.reaction")
    send(main, alice, {"m.relates_to": {"rel_type": "m.annotation", "event_id": reply_to, "key": key}}, "m.reaction")
call("PUT", f"/_matrix/client/v3/rooms/{q(main)}/state/m.room.pinned_events", {"pinned": [first]}, bob)
text(main, bob, "Hey @alice:localhost are you there?")
text(main, bob, "Last message in QA General")

dm = create("", bob, preset="trusted_private_chat", invite=[alice_id], is_direct=True)
call("POST", f"/_matrix/client/v3/join/{q(dm)}", {}, alice)
call("PUT", f"/_matrix/client/v3/user/{q(alice_id)}/account_data/m.direct", {bob_id: [dm]}, alice)
text(dm, bob, "Direct message hello")
text(dm, bob, "Second direct message")

unread = []
for i in range(4):
    r = create(f"QA Unread {i}", bob, preset="private_chat", invite=[alice_id])
    call("POST", f"/_matrix/client/v3/join/{q(r)}", {}, alice)
    for n in range(i + 1):
        text(r, bob, f"Unread message {n}")
    unread.append(r)
call("PUT", f"/_matrix/client/v3/user/{q(alice_id)}/rooms/{q(unread[3])}/tags/m.favourite", {"order": 0.5}, alice)

enc = create("QA Encrypted", alice, preset="private_chat",
             initial_state=[{"type": "m.room.encryption", "state_key": "",
                             "content": {"algorithm": "m.megolm.v1.aes-sha2"}}])
send(enc, alice, {"algorithm": "m.megolm.v1.aes-sha2", "sender_key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                  "ciphertext": "AwgAEiBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                  "session_id": "bogus-session", "device_id": "BOGUSDEVICE"}, "m.room.encrypted")

inv = create("QA Invite", bob, preset="private_chat", invite=[alice_id])

with open(os.path.join(OUT, "rooms.json"), "w") as f:
    json.dump({"main": main, "dm": dm, "enc": enc, "inv": inv}, f)
print("seeded")
