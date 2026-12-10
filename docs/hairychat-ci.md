# HairyChat CI/CD

Workflows (all on GitHub-hosted runners; upstream workflow files are untouched and disabled on the fork):

- `hairy-sync-upstream.yml`: every 6h and on demand, merges `krille-chan/fluffychat` `main` into `main` with a merge commit. On conflict it pushes nothing and opens or updates a single issue "Upstream sync conflict"; the issue is closed by the next clean sync. After each sync it disables any newly added non-`hairy-` workflow.
- `hairy-ci.yml`: format, analyze, unit tests and debug builds for Android (x64), Linux, Windows, macOS and iOS on pull requests and non-main branches. Every app build except Windows compiles the on-device translation engine (`packages/hairy_translate/native`, Mozilla's Bergamot) from source through a build hook, which adds roughly 10 to 20 minutes per target architecture; unit tests skip it with `packages/hairy_translate/.skip-native`.
- `hairy-macos.yml`: on changes under `macos/`, `lib/`, `integration_test/`, builds the ad-hoc-signed macOS app, verifies signature/architectures/icon/zip round trip/launch, builds a .dmg, and runs `integration_test/macos_test.dart` against a native Synapse (`scripts/macos_synapse.sh`), uploading screenshots (`macos-screenshots` artifact).
- `hairy-release.yml`: on a `v*` tag (or manual dispatch) builds Android, iOS, macOS (Apple Silicon), Windows (installer + zip) and Linux (x64 and arm64: tarball + AppImage) and publishes a public GitHub release. Tags containing `-` are prereleases. Dispatch with the `tag` input empty only builds artifacts.
- The SideStore source is kept on the `sidestore` branch, updated for stable (non-prerelease) tags only.

SideStore source URL: `https://raw.githubusercontent.com/basilelt/hairychat/sidestore/source.json`

## Secrets

Repository, Settings, Secrets and variables, Actions.

Android signing (required, the release job fails without them):

```
keytool -genkeypair -v -keystore hairychat.jks -alias hairychat -keyalg RSA -keysize 4096 -validity 36500
base64 -w0 hairychat.jks
```

- `ANDROID_KEYSTORE_B64`: the base64 output
- `ANDROID_KEYSTORE_PASSWORD`: keystore password
- `ANDROID_KEY_ALIAS`: `hairychat`
- `ANDROID_KEY_PASSWORD`: key password (the same as the store password for PKCS12)

Keep the keystore backed up: losing it means users cannot update in place.

Optional `GOOGLE_SERVICES_JSON`: the `google-services.json` of a Firebase project with an Android app whose package name is `io.github.basilelt.hairychat`, either base64 (`base64 -w0 google-services.json`) or the raw JSON. When set, the Android build runs `scripts/add-firebase-messaging.sh` and includes FCM. When absent the build is UnifiedPush only. The file is written only on the runner and is git-ignored.

Optional `SYNC_TOKEN`: needed as soon as an upstream merge touches `.github/workflows/`, because `GITHUB_TOKEN` cannot push workflow changes. Create it at Settings, Developer settings, Personal access tokens, Fine-grained tokens:

1. Resource owner: your account; Repository access: Only select repositories, `hairychat`.
2. Repository permissions: Contents Read and write, Workflows Read and write, Issues Read and write (Metadata read is added automatically).
3. Pick an expiry and renew it before it lapses.
4. Add it as the secret `SYNC_TOKEN`.

Pushes made with this token also trigger other workflows, unlike `GITHUB_TOKEN`.

## iOS and SideStore

The IPA is unsigned; SideStore re-signs it with your Apple ID. The sideload IPA `HairyChat-<version>.ipa` has the Share and Notification Service extensions stripped (`PlugIns/` removed): free Apple IDs are limited to 10 App IDs per week and app groups are not available, and the notification extension is useless without APNs anyway. Consequences: no share-sheet integration, no iOS push notifications. `HairyChat-<version>-with-extensions.ipa` keeps them, for paid developer accounts.

Free Apple ID limits: apps expire after 7 days (SideStore refreshes them in the background), at most 3 active sideloaded apps.

## macOS

The app is ad-hoc signed only (also shipped as a .dmg). After unzipping or installing: `xattr -dr com.apple.quarantine HairyChat.app`.

Notifications: there is no Apple push for an unsigned app, so messages only arrive while HairyChat is running. By default closing the window keeps the app running and syncing (Settings, Notifications, "Keep running when the window is closed"; optional "Launch at login"). Notifications follow the account's push rules, are grouped per room, support quick reply and mark as read, and the dock badge shows the unread notification count.

## Dependencies

`.github/dependabot.yml` (replaces upstream's; the sync keeps ours on conflict) runs weekly for pub, github-actions, gradle (`/android`), bundler (`/android`, `/ios`, `/macos`) and docker, grouping minor and patch updates per ecosystem. Dependabot PRs run `hairy-ci`.

Bulk upgrade: run the "Hairy upgrade deps" workflow (optionally with `major`), which opens a PR, or locally `flutter pub upgrade --major-versions`. With `SYNC_TOKEN` unset, the repository setting "Allow GitHub Actions to create pull requests" must be on.

Sync lockfile handling: if an upstream merge conflicts only in `pubspec.lock` (and/or `.github/dependabot.yml`), the sync takes upstream's lock, runs `flutter pub get` with the pinned Flutter version so it fits the merged `pubspec.yaml`, and commits the merge. Any other conflict, including `pubspec.yaml`, aborts and opens the issue.
