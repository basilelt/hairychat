# Debugging push notifications

## How the background path works

1. The push gateway delivers an `event_id_only` notification (Matrix push gateway spec) through FCM or UnifiedPush.
2. The app starts in detached "background fetch" mode (`lib/main.dart`) and calls `pushHelper` (`lib/utils/notifications/push_helper.dart`).
3. `loadPushEvent` (`push_event_loader.dart`) fetches the event with `GET /rooms/{roomId}/event/{eventId}`, refreshes the access token if the server rejects it, and decrypts. If the megolm key is missing it waits (bounded) for a `/sync` that delivers the to-device key, then asks key backup.
4. If anything fails within `pushTotalBudget` (22 s), a fallback notification is shown: the real room name and "Encrypted message" when the room is known, otherwise "New message in HairyChat".

## Logs

    adb logcat -s flutter:V FlutterLocalNotifPlugin:V FirebaseMessaging:V FCM:V UnifiedPush:V ForegroundService:V

Useful lines: `Push helper has been started (background=...)`, `Load event...`, `access token rejected, refreshing it`, `Push helper has been completed!`. Verbose logging is on (`Level.verbose`).

Check that the OS is not holding the push back: `adb shell dumpsys deviceidle`, `adb shell dumpsys notification | grep -A5 hairychat`, and that the app is not battery-restricted (Settings, Apps, Battery, Unrestricted). The gateway must send FCM with high priority, otherwise Doze delays delivery.

## Crash report

Unexpected exceptions (not timeouts, IO or Matrix errors) are stored in SharedPreferences under `push_helper_crash_report` (`AppConfig.pushHelperCrashReportKey`) as `[error, stacktrace]` and shown on the next app start if error reports are enabled. On a debuggable build:

    adb shell run-as io.github.basilelt.hairychat cat shared_prefs/FlutterSharedPreferences.xml | grep -A3 push_helper_crash_report

(Flutter prefixes the key with `flutter.`.)

## Testing with a push gateway

Send a notification to the gateway directly (replace URL and pushkey):

    curl -X POST "$GATEWAY/_matrix/push/v1/notify" -H 'Content-Type: application/json' -d '{
      "notification": {
        "event_id": "$event", "room_id": "!room:server",
        "counts": {"unread": 1}, "prio": "high",
        "devices": [{"app_id": "io.github.basilelt.hairychat.DEVICEID", "pushkey": "PUSHKEY",
                     "data": {"client_name": "HairyChat"}}]
      }}'

A push with `"counts": {"unread": 0}` and no event clears notifications. Gateway and pusher URL are in Settings, Notifications; the pusher format is `event_id_only`.

## Automated tests

`test/push_helper_test.dart` runs the handler against a real Synapse (`integration_test/synapse`). Start one and point the test at it:

    docker build -t fluffychat-synapse integration_test/synapse
    docker run -d --name push-synapse --tmpfs /data \
      -v $PWD/integration_test/synapse/data/homeserver.yaml:/data/homeserver.yaml \
      -v $PWD/integration_test/synapse/data/localhost.log.config:/data/localhost.log.config \
      -p 18109:80 fluffychat-synapse
    HAIRY_TEST_SYNAPSE=http://localhost:18109 flutter test test/push_helper_test.dart

Without a reachable Synapse the tests are skipped.

## Default gateway

Release builds take the default push gateway from the `HAIRY_PUSH_GATEWAY` repository variable (passed as `--dart-define`). Builds without it start with no gateway and ask the user for one in Settings, Notifications. A gateway must accept the app id `io.github.basilelt.hairychat.*` and hold the FCM credentials of the Firebase project the build was made with.
