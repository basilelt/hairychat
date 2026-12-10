#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Seeds a local Synapse with a realistic heavy account for performance runs.

Usage: seed_homeserver.py [--hs http://localhost] [--rooms 300] [--stickers-packs 12]
Creates alice (heavy user), bob (live-load user) and many helper users.
"""
import argparse
import hashlib
import hmac
import json
import random
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib
from concurrent.futures import ThreadPoolExecutor

HS = "http://localhost"
ALICE = ("alice", "AliceInWonderland")
BOB = ("bob", "JoWirSchaffenDas")
rnd = random.Random(42)


def call(method, path, token=None, body=None, raw=None, ctype=None, retries=6):
    url = HS + path
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    headers = {}
    if token:
        headers["Authorization"] = "Bearer " + token
    if raw is not None:
        headers["Content-Type"] = ctype or "application/octet-stream"
    elif data is not None:
        headers["Content-Type"] = "application/json"
    for attempt in range(retries):
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            payload = e.read()
            if e.code == 429:
                time.sleep(1 + attempt)
                continue
            raise RuntimeError(f"{method} {path} -> {e.code} {payload[:200]!r}")
    raise RuntimeError(f"{method} {path}: retries exhausted")


SHARED_SECRET = "*_854H=YMj.QsE;~~3S,+785vsc#f9f=~nw8aa0Da&~Ye=24=l"


def admin_register(name, pw, admin=False):
    nonce = call("GET", "/_synapse/admin/v1/register")["nonce"]
    mac = hmac.new(SHARED_SECRET.encode(), digestmod=hashlib.sha1)
    mac.update("\x00".join((nonce, name, pw, "admin" if admin else "notadmin")).encode())
    return call("POST", "/_synapse/admin/v1/register", body={
        "nonce": nonce, "username": name, "password": pw, "admin": admin,
        "mac": mac.hexdigest()})


def register_or_login(name, pw, admin=False):
    try:
        r = admin_register(name, pw, admin)
    except RuntimeError:
        r = call("POST", "/_matrix/client/v3/login", body={
            "type": "m.login.password", "identifier": {"type": "m.id.user", "user": name},
            "password": pw})
    return r["user_id"], r["access_token"]


def png(w, h, seed):
    r = random.Random(seed)
    base = [r.randrange(256) for _ in range(3)]
    rows = b""
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            row += bytes(((base[0] + x) & 255, (base[1] + y) & 255, (base[2] + (x ^ y)) & 255, 255))
        rows += bytes(row)

    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))


def upload(token, data, name):
    q = urllib.parse.urlencode({"filename": name})
    return call("POST", "/_matrix/media/v3/upload?" + q, token, raw=data, ctype="image/png")["content_uri"]


def create_room(token, name, invite=(), direct=False, encrypted=False, space=False, preset="private_chat"):
    body = {"preset": "trusted_private_chat" if direct else preset, "invite": list(invite)}
    if name:
        body["name"] = name
    if direct:
        body["is_direct"] = True
    if space:
        body["creation_content"] = {"type": "m.space"}
    if encrypted:
        body["initial_state"] = [{"type": "m.room.encryption", "state_key": "",
                                  "content": {"algorithm": "m.megolm.v1.aes-sha2"}}]
    return call("POST", "/_matrix/client/v3/createRoom", token, body)["room_id"]


def send(token, room, content, typ="m.room.message"):
    txn = f"{time.time_ns()}{rnd.randrange(10**6)}"
    path = f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/send/{typ}/{txn}"
    return call("PUT", path, token, content)["event_id"]


def state(token, room, typ, key, content):
    path = f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/state/{typ}/{urllib.parse.quote(key)}"
    return call("PUT", path, token, content)["event_id"]


def join(token, room):
    call("POST", f"/_matrix/client/v3/join/{urllib.parse.quote(room)}", token, {})


WORDS = ("hello meeting lunch tomorrow photo thanks great ok see you later deploy build "
         "release bug fixed review merge coffee weekend plan idea cool nice lol wow").split()


def sentence():
    return " ".join(rnd.choice(WORDS) for _ in range(rnd.randrange(3, 28))).capitalize()


def main():
    global HS
    ap = argparse.ArgumentParser()
    ap.add_argument("--hs", default=HS)
    ap.add_argument("--rooms", type=int, default=300)
    ap.add_argument("--helpers", type=int, default=520)
    ap.add_argument("--packs", type=int, default=12)
    ap.add_argument("--pack-size", type=int, default=50)
    a = ap.parse_args()
    HS = a.hs
    t0 = time.time()
    pool = ThreadPoolExecutor(12)

    _, admin_tok = register_or_login("perfadmin", "Perf-admin-123", admin=True)

    def unlimit(uid):
        call("POST", f"/_synapse/admin/v1/users/{urllib.parse.quote(uid)}/override_ratelimit",
             admin_tok, {"messages_per_second": 0, "burst_count": 0})

    alice_id, at = register_or_login(*ALICE)
    bob_id, bt = register_or_login(*BOB)
    unlimit(alice_id)
    unlimit(bob_id)
    print("alice", alice_id, "bob", bob_id)

    def mk(i):
        return register_or_login(f"user{i:04d}", "Helper-pass-123")
    helpers = list(pool.map(mk, range(a.helpers)))
    list(pool.map(lambda h: unlimit(h[0]), helpers))
    print("helpers", len(helpers), round(time.time() - t0))

    img_small = upload(at, png(96, 96, 1), "a.png")
    photos = [upload(at, png(640, 480, s), f"p{s}.png") for s in range(6)]

    avatars = [upload(at, png(128, 128, 5000 + i), f"av{i}.png") for i in range(8)]

    def profile(i):
        uid, tok = helpers[i]
        q = urllib.parse.quote(uid)
        call("PUT", f"/_matrix/client/v3/profile/{q}/displayname", tok, {"displayname": f"User {i:04d}"})
        if i % 2 == 0:
            call("PUT", f"/_matrix/client/v3/profile/{q}/avatar_url", tok, {"avatar_url": avatars[i % 8]})
    list(pool.map(profile, range(len(helpers))))

    rooms = []

    n_dm = int(a.rooms * 0.35)
    n_big = 5
    n_mid = 10
    n_enc = int(a.rooms * 0.13)
    n_group = a.rooms - n_dm - n_big - n_mid

    def mkdm(i):
        uid, tok = helpers[i % 40]
        r = create_room(at, None, [uid], direct=True)
        join(tok, r)
        return ("dm", r, [tok])
    rooms += list(pool.map(mkdm, range(n_dm)))

    def mkgroup(i):
        members = rnd.sample(helpers, rnd.randrange(2, 9))
        r = create_room(at, f"Group {i:03d} {rnd.choice(WORDS)}", [m[0] for m in members],
                        encrypted=i < n_enc)
        for _, tok in members:
            join(tok, r)
        return ("enc" if i < n_enc else "group", r, [m[1] for m in members])
    rooms += list(pool.map(mkgroup, range(n_group)))

    def withavatar(item):
        kind, r, _ = item
        if kind in ("group", "mid") and rnd.random() < 0.6:
            state(at, r, "m.room.avatar", "", {"url": rnd.choice(avatars)})
    list(pool.map(withavatar, rooms))

    def mkmid(i):
        members = rnd.sample(helpers, 60)
        r = create_room(at, f"Community {i}", [m[0] for m in members])
        for _, tok in members:
            join(tok, r)
        return ("mid", r, [m[1] for m in members])
    rooms += list(pool.map(mkmid, range(n_mid)))

    def mkbig(i):
        r = create_room(at, f"Bridge-like {i} (500)", [], preset="public_chat")
        pool2 = ThreadPoolExecutor(8)
        list(pool2.map(lambda m: join(m[1], r), helpers[:500]))
        return ("big", r, [m[1] for m in helpers[:30]])
    rooms += [mkbig(i) for i in range(n_big)]

    def mkhot(i):
        members = rnd.sample(helpers, 6)
        r = create_room(at, f"Hot {i}", [m[0] for m in members] + [bob_id])
        for _, tok in members:
            join(tok, r)
        join(bt, r)
        return ("hot", r, [m[1] for m in members] + [bt])
    hot = list(pool.map(mkhot, range(8)))
    rooms += hot
    print("rooms", len(rooms), round(time.time() - t0))

    bob_rooms = rooms[:60] + hot
    for kind, r, _ in rooms[:60]:
        try:
            call("POST", f"/_matrix/client/v3/rooms/{urllib.parse.quote(r)}/invite", at, {"user_id": bob_id})
            join(bt, r)
        except RuntimeError as e:
            print("bob join failed", e)

    direct = {}
    for (kind, r, _), i in zip(rooms[:n_dm], range(n_dm)):
        direct.setdefault(helpers[i % 40][0], []).append(r)
    call("PUT", f"/_matrix/client/v3/user/{urllib.parse.quote(alice_id)}/account_data/m.direct", at, direct)

    spaces = []
    for i in range(10):
        sp = create_room(at, f"Space {i}", [], space=True)
        spaces.append(sp)
        for kind, r, _ in rooms[i * 20:(i + 1) * 20]:
            state(at, sp, "m.space.child", r, {"via": ["localhost"]})
    for i in range(1, 10, 3):
        state(at, spaces[0], "m.space.child", spaces[i], {"via": ["localhost"]})
    for i in range(3, 10, 4):
        state(at, spaces[1], "m.space.child", spaces[i], {"via": ["localhost"]})
    print("spaces", len(spaces))

    def fill(item):
        kind, r, toks = item
        if kind == "enc":
            return
        hot = r in hot_set
        n = 400 if hot else rnd.randrange(3, 25)
        senders = [at] + toks[:5]
        ids = []
        for k in range(n):
            tok = rnd.choice(senders)
            roll = rnd.random()
            if roll < 0.07:
                ev = send(tok, r, {"msgtype": "m.image", "body": "photo.png", "url": rnd.choice(photos),
                                   "info": {"w": 640, "h": 480, "mimetype": "image/png"}})
            elif roll < 0.14 and ids:
                send(tok, r, {"msgtype": "m.text", "body": "* " + sentence(),
                              "m.new_content": {"msgtype": "m.text", "body": sentence()},
                              "m.relates_to": {"rel_type": "m.replace", "event_id": rnd.choice(ids)}})
                continue
            elif roll < 0.25 and ids:
                try:
                    send(tok, r, {"m.relates_to": {"rel_type": "m.annotation", "event_id": rnd.choice(ids),
                                                   "key": rnd.choice(["👍", "❤️", "😂", "🎉", "🔥", "👀"])}},
                         "m.reaction")
                except RuntimeError:
                    pass
                continue
            else:
                ev = send(tok, r, {"msgtype": "m.text", "body": sentence()})
            ids.append(ev)
        if ids:
            call("POST", f"/_matrix/client/v3/rooms/{urllib.parse.quote(r)}/receipt/m.read/{urllib.parse.quote(ids[-1])}",
                 at, {})
    hot_set = {r for _, r, _ in hot}
    list(pool.map(fill, rooms))
    print("messages sent", round(time.time() - t0))

    sticker_room = create_room(at, "Stickers", [])
    emote_rooms = {sticker_room: {}}
    for p in range(a.packs):
        images = {}
        for i in range(a.pack_size):
            mxc = upload(at, png(128, 128, p * 1000 + i), f"s{p}_{i}.png")
            images[f"pack{p}_{i}"] = {"url": mxc, "usage": ["sticker", "emoticon"],
                                      "info": {"w": 128, "h": 128, "mimetype": "image/png"}}
        key = f"pack{p}"
        content = {"pack": {"display_name": f"Sticker pack {p}", "avatar_url": img_small,
                            "usage": ["sticker", "emoticon"]}, "images": images}
        state(at, sticker_room, "im.ponies.room_emotes", key, content)
        state(at, sticker_room, "m.room.image_pack", key, content)
        emote_rooms[sticker_room][key] = {}
    call("PUT", f"/_matrix/client/v3/user/{urllib.parse.quote(alice_id)}/account_data/im.ponies.emote_rooms",
         at, {"rooms": emote_rooms})
    print("stickers done", round(time.time() - t0))
    json.dump({"sticker_room": sticker_room, "hot_rooms": sorted(hot_set), "spaces": spaces,
               "bob_rooms": [r for _, r, _ in bob_rooms]}, open("seed_result.json", "w"))
    print("DONE", round(time.time() - t0), "s")


if __name__ == "__main__":
    sys.exit(main())
