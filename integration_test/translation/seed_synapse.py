#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026-Present HairyChat contributors
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import json
import sys
import urllib.request

base = sys.argv[1] if len(sys.argv) > 1 else 'http://localhost:18309'


def call(method, path, body=None, token=None):
    req = urllib.request.Request(
        base + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={'Authorization': f'Bearer {token}'} if token else {},
    )
    with urllib.request.urlopen(req) as r:
        return json.load(r)


def login(user, password):
    r = call('POST', '/_matrix/client/v3/login', {
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': user},
        'password': password,
    })
    return r['access_token']


bob = login('bob', 'JoWirSchaffenDas')
alice = login('alice', 'AliceInWonderland')
room = call('POST', '/_matrix/client/v3/createRoom', {
    'name': 'Polyglot',
    'preset': 'private_chat',
    'invite': ['@alice:localhost'],
}, bob)['room_id']
call('POST', f'/_matrix/client/v3/join/{room}', {}, alice)

messages = [
    {'msgtype': 'm.text', 'body': "Salut tout le monde ! On se retrouve demain à huit heures devant la gare pour aller au marché, n'oubliez pas vos sacs."},
    {'msgtype': 'm.text', 'body': 'Sounds great, I will bring some coffee and a few snacks for everyone.'},
    {'msgtype': 'm.text', 'body': '¡Hola a todos! Mañana nos vemos a las ocho delante de la estación, no olviden traer las bolsas.'},
    {'msgtype': 'm.text', 'body': 'Guten Morgen zusammen! Wir treffen uns morgen um acht Uhr vor dem Bahnhof und fahren dann gemeinsam zum Markt.'},
    {
        'msgtype': 'm.text',
        'body': 'Salut alice, regarde ce guide et lance flutter run demain matin, merci beaucoup !',
        'format': 'org.matrix.custom.html',
        'formatted_body': 'Salut <a href="https://matrix.to/#/@alice:localhost">alice</a>, regarde <a href="https://example.com/guide">ce guide</a> et lance <code>flutter run</code> demain matin, <strong>merci beaucoup</strong> ! 😂',
    },
]
for i, content in enumerate(messages):
    call('PUT', f'/_matrix/client/v3/rooms/{room}/send/m.room.message/seed{i}', content, bob)
print(room)
