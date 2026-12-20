# Transcript and translation sync

HairyChat devices of one account share voice message transcripts and message translations
through a private, end-to-end encrypted room that only the account's user is in. A HairyChat
server device (a headless device of the same account, `hairy-server`) can join in: it transcribes voice messages and translates
messages on request, so phones don't run models.

All events below are sent by the user (any of their devices) into the sync room, encrypted
like every other event of an encrypted room. Devices ignore events from other senders.

## Finding the room

- Global account data `chat.hairy.transcripts_room`: `{"room_id": "!…"}`.
- The room is created with `creation_content.type = "chat.hairy.transcripts"`,
  `m.room.encryption` (`m.megolm.v1.aes-sha2`) and `m.room.retention`
  (`max_lifetime` 90 days) in its initial state. Clients hide it from their room list.
- If two devices create a room at the same time, the last pointer written wins and every
  device moves to that room. A device that finds the pointer missing or the room left creates
  a new one.

## Keys

Every message is identified by its source room and event: `room_id` and `event_id` of the
voice message or text message. A device id (`device_id`) is always the sending device's.

## Transcripts

### `chat.hairy.transcript.claim`

```json
{"room_id": "!src", "event_id": "$voice", "device_id": "ABCD", "ttl_ms": 120000, "nonce": "x1y2"}
```

- Sent by a device right before it starts transcribing. Expires `ttl_ms` after its
  `origin_server_ts`. `ttl_ms: 0` releases the claim (job cancelled or failed); a release
  doesn't need `room_id`.
- The first unexpired claim in timeline order wins. A device that sees an earlier unexpired
  claim from another device for the same message gives up. To decide, a device waits for its
  own claim to come back through sync (it matches `nonce`), at most 10 s.
- A device renews a long job by sending another claim; a renewal keeps the device's place in
  the order.
- Clients only track claims they receive live, not from history.

### `chat.hairy.transcript`

```json
{"room_id": "!src", "event_id": "$voice", "device_id": "ABCD", "text": "…", "language": "fr",
 "model": "large-v3-turbo", "created_at": 1766000000000}
```

- The result. `created_at` is in milliseconds. It clears every claim for the message.
- The newest `created_at` wins when two transcripts exist for one message.
- Deletion is a tombstone: `{"event_id": "$voice", "device_id": "ABCD", "deleted": true,
  "created_at": …}`. It removes any transcript older than it. The deleting device also redacts
  the transcript event it knows.
- When the voice message itself is redacted, each device deletes its copy and redacts the
  transcript event; no tombstone is sent.
- Failure: `{"room_id", "event_id", "device_id", "error": "failed" | "too_long" |
  "unreadable_audio" | "not_found", "attempts": 3, "created_at"}`, with no `text`. It is sent by
  a device that gave up (the server after its retries) and clears that device's claim. It is not
  a transcript: clients do not store it, it never replaces a transcript, and a new request after
  it is honoured. Clients show it on the message with a way to try again or transcribe on the
  device.

### `chat.hairy.transcript.request`

```json
{"room_id": "!src", "event_id": "$voice", "device_id": "ABCD"}
```

Asks the server device to transcribe a message (a user tapped "Transcribe", or automatic
transcription is on). Clients only send it while the server is online (see below). The server
answers with a claim right away, even when the job has to wait in its queue, then with a
transcript or a failure. A client that sees no claim within 30 s, or sees the server's claim
expire without a result, tells the user the server did not respond; it never switches to
on-device transcription by itself.

## Translations

### `chat.hairy.translation.request`

```json
{"room_id": "!src", "event_id": "$msg", "edit_event_id": "$edit", "target": "fr",
 "device_id": "ABCD", "request_id": "r1"}
```

`target` is an ISO 639-1 code (the codes of `languageNames` in `hairy_translate`). The server
reads the source message itself (it is a device of the account and can decrypt it), so the
request carries no message text. `event_id` is the event the device displays: for an edited
message that is the latest `m.replace` event, and the server translates its `m.new_content`.
`edit_event_id` is optional, for clients that key by the original: it names the `m.replace`
event to translate and must be an edit of `event_id` by the same sender, otherwise the answer
is `not_found`. HairyChat sends `event_id` only.

### `chat.hairy.translation`

```json
{"room_id": "!src", "event_id": "$msg", "edit_event_id": "$edit", "target": "fr", "source": "en", "text": "…",
 "html": "<p>…</p>", "device_id": "SERVER", "request_id": "r1", "created_at": 1766000000000}
```

- `text` translates the message `body`; `html` translates `formatted_body` and is only present
  when the message has one. Markup is kept, only text nodes are translated.
- On failure: `{"room_id", "event_id", "target", "device_id", "request_id",
  "error": "unsupported_language" | "failed" | "not_found", "attempts": 3, "created_at"}`.
  `failed` is only sent after the retries.
- Clients wait up to 60 s for the result while the server is online, then tell the user the
  server did not respond, with a way to try again or translate on the device.
- `edit_event_id` is echoed from the request (absent when it was absent).
- When `source` equals `target`, `text` and `html` are the original content; clients show the
  message as not needing translation.
- Every device caches results by `(event_id, edit_event_id, target)`, so a translation
  requested on one device shows on the others, and an edit makes the old result stale.

## Server device

Global account data `chat.hairy.server`:

```json
{"device_id": "HAIRYSERVER", "transcribe": true, "translate": true,
 "languages": ["en", "fr", "…"], "model": "large-v3-turbo", "updated_at": 1766000000000,
 "alive_at": 1766000060000}
```

- Written by the server device on start, and again every 60 s with a fresh `alive_at`
  (milliseconds). Clients trust it only while `device_id` is in the account's device list.
- The server is **online** while `alive_at` is less than 3 minutes old. While it is online,
  clients send it every transcription and translation and wait for it. While it is offline, they
  say so and work on the device as if there were no server.
- The server transcribes every new voice message in the account's joined rooms (up to 30 min
  of audio), claims with a `ttl_ms` of at least 2 min and renews every `ttl_ms / 2` while the job
  is queued, running or being retried.
- Retries: temporary errors (Whisper or the translation API unreachable or timing out, media
  download errors) are retried, 3 attempts in all, after 5 s and 20 s for transcriptions and
  after 1 s and 4 s for translations. Permanent errors (audio that cannot be decoded, longer
  than 30 min, message not found) are reported at once. After the last attempt the server sends
  the failure form of the result.
