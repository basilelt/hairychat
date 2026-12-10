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
GIFS = 30
VIDEOS = 10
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


def run(*cmd):
    subprocess.run(cmd, check=True, capture_output=True)


def make_gif(path, hue):
    cmd = ["convert", "-delay", "8", "-loop", "0", "-size", "320x240"]
    for i in range(24):
        cmd += ["xc:white", "-fill", f"hsl({(hue + i * 12) % 360},80%,55%)",
                "-draw", f"circle {40 + i * 10},120 {40 + i * 10},{50 + (i % 6) * 10}"]
    run(*cmd, path)


def make_video(path, kind):
    src = "testsrc=size=480x270:rate=24" if kind == "plain" else "mandelbrot=size=480x270:rate=24"
    cmd = ["ffmpeg", "-y", "-f", "lavfi", "-i", src, "-t", "4"]
    if kind == "plain":
        cmd += ["-f", "lavfi", "-i", "sine=frequency=440:duration=4", "-c:a", "aac"]
    cmd += ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags", "+faststart", path]
    run(*cmd)


def upload(token, path, name, ctype):
    with open(path, "rb") as f:
        data = f.read()
    q = urllib.parse.urlencode({"filename": name})
    r = call("POST", "/_matrix/media/v3/upload?" + q, token=token, raw=data, ctype=ctype)
    return r["content_uri"], len(data)


alice = register("alice", "AliceInWonderland")
bob = register("bob", "JoWirSchaffenDas")

tmp = os.path.join(OUT, "media")
os.makedirs(tmp, exist_ok=True)
gifs = []
for i in range(5):
    p = os.path.join(tmp, f"g{i}.gif")
    make_gif(p, i * 70)
    gifs.append((p, *upload(alice, p, f"g{i}.gif", "image/gif")))
webp = os.path.join(tmp, "anim.webp")
run("convert", gifs[0][0], webp)
webp_up = upload(alice, webp, "anim.webp", "image/webp")
gifv = os.path.join(tmp, "bridged.mp4")
make_video(gifv, "gif")
gifv_up = upload(alice, gifv, "bridged.mp4", "video/mp4")
mp4 = os.path.join(tmp, "regular.mp4")
make_video(mp4, "plain")
mp4_up = upload(alice, mp4, "regular.mp4", "video/mp4")
png = os.path.join(tmp, "still.png")
run("convert", "-size", "320x240", "gradient:blue-orange", png)
png_up = upload(alice, png, "still.png", "image/png")

mau_flags = {"fi.mau.discord.gifv": True, "fi.mau.gif": True, "fi.mau.loop": True,
             "fi.mau.autoplay": True, "fi.mau.hide_controls": True, "fi.mau.no_audio": True}


def room_with(name, items):
    room = call("POST", "/_matrix/client/v3/createRoom",
                {"name": name, "preset": "public_chat"}, alice)["room_id"]
    for n, (body, msgtype, upl, mime, extra) in enumerate(items):
        mxc, size = upl
        info = {"mimetype": mime, "size": size, "w": 320 if msgtype == "m.image" else 480,
                "h": 240 if msgtype == "m.image" else 270, **extra}
        r = call("PUT", f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/send/m.room.message/seed{n}",
                 {"msgtype": msgtype, "body": body, "filename": body, "url": mxc, "info": info}, alice)
        assert "_error" not in r, r
    return room


small = [
    ("still.png", "m.image", png_up, "image/png", {}),
    ("party.gif", "m.image", gifs[0][1:], "image/gif", {}),
    ("anim.webp", "m.image", webp_up, "image/webp", {}),
    ("bridged.mp4", "m.video", gifv_up, "video/mp4", mau_flags),
    ("regular.mp4", "m.video", mp4_up, "video/mp4", {}),
]
perf = []
for i in range(max(GIFS, VIDEOS)):
    if i < GIFS:
        g = gifs[i % len(gifs)]
        perf.append((f"g{i}.gif", "m.image", g[1:], "image/gif", {}))
    if i < VIDEOS:
        perf.append((f"v{i}.mp4", "m.video", mp4_up, "video/mp4", {}))

rooms = {"Test Group 01": room_with("Test Group 01", small),
         "Autoplay Perf": room_with("Autoplay Perf", perf)}
with open(os.path.join(OUT, "rooms.json"), "w") as f:
    json.dump(rooms, f)
print(rooms)
