# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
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


def make_image(path, label, hue, animated=False, big=False):
    size = "900x900" if big else "256x256"
    if animated:
        cmd = ["convert", "-delay", "10", "-loop", "0", "-size", "160x160"]
        for i in range(6):
            cmd += ["xc:none", "-fill", f"hsl({(hue + i * 20) % 360},80%,55%)",
                    "-draw", f"circle 80,80 {80},{20 + i * 12}"]
        cmd += [path]
    else:
        cmd = ["convert", "-size", size, "xc:none", "-fill", f"hsl({hue},70%,55%)",
               "-draw", "roundrectangle 16,16 240,240 40,40", "-fill", "white",
               "-pointsize", "64", "-gravity", "center", "-annotate", "0", label, path]
    subprocess.run(cmd, check=True, capture_output=True)


def upload(token, path, name, ctype):
    with open(path, "rb") as f:
        data = f.read()
    q = urllib.parse.urlencode({"filename": name})
    r = call("POST", "/_matrix/media/v3/upload?" + q, token=token, raw=data, ctype=ctype)
    return r["content_uri"], len(data)


alice = register("alice", "AliceInWonderland")
bob = register("bob", "JoWirSchaffenDas")
alice_id = "@alice:localhost"
bob_id = "@bob:localhost"

room = call("POST", "/_matrix/client/v3/createRoom",
            {"name": "Stickers", "preset": "public_chat", "invite": [bob_id]},
            alice)["room_id"]
call("POST", f"/_matrix/client/v3/join/{urllib.parse.quote(room)}", {}, bob)

packs = [
    ("cats", "Cats", 150, ["sticker", "emoticon"]),
    ("dogs", "Dogs", 120, ["sticker"]),
    ("memes", "Memes (é)", 100, None),
    ("emoji", "Emoji", 30, ["emoticon"]),
]
tmp = os.path.join(OUT, "img")
os.makedirs(tmp, exist_ok=True)
uploaded = 0
for key, title, count, usage in packs:
    images = {}
    for i in range(count):
        code = f"{key}_{i:03d}" if i % 7 else f"{key}_é_{i:03d}".replace("é", "e")
        if key == "memes" and i == 3:
            code = "dancing_blob"
        animated = key == "memes" and i == 3
        p = os.path.join(tmp, code + (".gif" if animated else ".png"))
        make_image(p, str(i), (i * 37 + hash(key) % 360) % 360, animated=animated)
        mxc, size = upload(alice, p, os.path.basename(p), "image/gif" if animated else "image/png")
        images[code] = {"url": mxc, "body": f"{title} number {i}",
                        "info": {"mimetype": "image/gif" if animated else "image/png",
                                 "size": size, "w": 256, "h": 256}}
        uploaded += 1
    pack = {"display_name": title}
    if usage:
        pack["usage"] = usage
    content = {"pack": pack, "images": dict(reversed(list(images.items())))}
    for t in ("m.room.image_pack", "im.ponies.room_emotes"):
        r = call("PUT", f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/state/{t}/{key}", content, alice)
        assert "_error" not in r, r

state = call("GET", f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/state/m.room.image_pack/cats", token=alice)
keys = list(state["images"].keys())
print("order preserved (reverse insertion):", keys[0].startswith("cats_149"))

with open(os.path.join(OUT, "config.json"), "w") as f:
    json.dump({"io.github.basilelt.hairychat": {"sticker_rooms": [room]}}, f)
with open(os.path.join(OUT, "room_id"), "w") as f:
    f.write(room)
print("room", room, "uploaded", uploaded)
