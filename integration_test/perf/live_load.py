#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2019-Present Christian Kußowski
# SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
#
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Simulates a second user sending messages and typing in alice's rooms.

Usage: live_load.py [--hs http://localhost] [--seconds 120] [--rate 2]
Needs seed_result.json (written by seed_homeserver.py) in the cwd.
"""
import argparse
import json
import random
import time
import urllib.parse

import seed_homeserver as s

ap = argparse.ArgumentParser()
ap.add_argument("--hs", default="http://localhost")
ap.add_argument("--seconds", type=int, default=120)
ap.add_argument("--rate", type=float, default=2.0, help="messages per second")
ap.add_argument("--no-typing", action="store_true")
a = ap.parse_args()
s.HS = a.hs
uid, tok = s.register_or_login(*s.BOB)
rooms = json.load(open("seed_result.json"))["bob_rooms"]
random.seed(7)
end = time.time() + a.seconds
while time.time() < end:
    r = random.choice(rooms)
    q = urllib.parse.quote(r)
    if not a.no_typing:
        s.call("PUT", f"/_matrix/client/v3/rooms/{q}/typing/{urllib.parse.quote(uid)}", tok,
               {"typing": True, "timeout": 3000})
    s.send(tok, r, {"msgtype": "m.text", "body": s.sentence()})
    time.sleep(1.0 / a.rate)
