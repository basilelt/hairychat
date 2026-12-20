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

The IPAs are unsigned; SideStore re-signs them with your Apple ID. On each stable release the `sidestore` branch gets two sources:

- `source.json` serves `HairyChat-<version>.ipa`, with the Share and Notification Service extensions stripped (`PlugIns/` removed), for free Apple IDs: they are limited to 10 App IDs per week and have no app groups or push. Apps expire after 7 days (SideStore refreshes them in the background), at most 3 active sideloaded apps.
- `source-paid.json` serves `HairyChat-<version>-with-extensions.ipa`, for paid developer accounts: share sheet, rich notifications and push.

How SideStore re-signs the extensions build for a paid account (bundle id, app group, push entitlement) is not verified yet. It may register its own App IDs and an app group with your team ID appended, so the app and the notification extension read the app group from their embedded provisioning profile instead of assuming `group.io.github.basilelt.hairychat`. The share extension (`receive_sharing_intent`) derives the group from its own bundle id, which only matches if SideStore renames both the same way.

### Push on a paid SideStore install

iOS builds without FCM register directly with APNs and set a pusher with app id `io.github.basilelt.hairychat-ios.<device id>`, the base64 device token as pushkey and format `event_id_only`. The pusher's `default_payload` makes the push a mutable alert carrying `client_name`, so the notification extension can fetch, decrypt and show the message.

1. In the Apple developer portal, create an APNs auth key (Keys, Apple Push Notifications service) and download the `.p8`. One key works for every bundle id in the team.
2. Install from `source-paid.json`, log in, then open Settings, Notifications and tap the HairyChat pusher. It shows `apns_topic` (the bundle id SideStore signed the app with) and `apns_environment` (expected to be `development`, since SideStore signs with a development certificate). If `apns_environment` is empty, the profile has no push entitlement and APNs registration fails: SideStore did not enable push on the App ID, and only a build signed in CI (TestFlight or ad hoc) can get push.
3. Add the app to Sygnal. The glob must not overlap the Android one, because Sygnal rejects app ids that match two entries:

   ```yaml
   apps:
     io.github.basilelt.hairychat-ios.*:
       type: apns
       keyfile: /path/to/AuthKey_KEYID.p8
       key_id: KEYID
       team_id: TEAMID
       topic: <apns_topic>
       platform: sandbox
       push_type: alert
   ```

   Use `platform: production` only when `apns_environment` is `production`.

If registration fails, the app shows the push error and logs `[Push] APNs registration failed`.

## macOS

The release is Developer ID signed with the hardened runtime and notarized when all of the secrets below are set (repository secrets of `basilelt/hairychat`), otherwise it is ad-hoc signed with a warning annotation and the release stays green. Setting the certificate secrets without the App Store Connect key fails the job on purpose, instead of shipping an app Gatekeeper blocks.

- `APPLE_CERTIFICATE`: base64 `.p12` of the Developer ID Application certificate together with the Developer ID G2 intermediate
- `APPLE_CERTIFICATE_PASSWORD`
- `APPLE_SIGNING_IDENTITY`: the certificate name, e.g. `Developer ID Application: Name (TEAMID)`
- `APPLE_TEAM_ID`
- `APPLE_KEY_ID`, `APPLE_ISSUER_ID`, `APPLE_KEY_CONTENT`: App Store Connect API key (Developer role) and the `.p8` text, used by `notarytool`

`scripts/hairy-macos-sign.sh` imports the `.p12` into a temporary keychain, signs every Mach-O and nested bundle inside out and then the app with `macos/Runner/Release.entitlements`, notarizes and staples, and verifies team, hardened runtime, stapled ticket and `spctl` (`source=Notarized Developer ID`). The zip and dmg are built from the stapled app. The keychain and the `.p8` are removed at the end of the job. The app was built ad-hoc first and is re-signed afterwards, so no provisioning profile is involved.

The entitlements keep the app sandbox, network client, audio input, camera and location, plus temporary exceptions that let the sandboxed updater write to `/Applications` and `~/Applications` (see the macOS self update in the README). The keychain access group entitlement is removed in CI: it is a restricted entitlement and needs a provisioning profile. The `flutter_secure_storage` macOS default is the data protection keychain, which needs that entitlement, so with any non-profile signing the secure storage falls back or fails. Either create a Developer ID provisioning profile with Keychain Sharing for `io.github.basilelt.hairychat` and embed it as `Contents/embedded.provisionprofile` before signing, or switch the app to the file-based keychain (`MacOsOptions(usesDataProtectionKeychain: false)`), which needs neither.

Notifications: there is no Apple push for an unsigned app, so messages only arrive while HairyChat is running. By default closing the window keeps the app running and syncing (Settings, Notifications, "Keep running when the window is closed"; optional "Launch at login"). Notifications follow the account's push rules, are grouped per room, support quick reply and mark as read, and the dock badge shows the unread notification count.

Without notarization, after unzipping or installing by hand: `xattr -dr com.apple.quarantine HairyChat.app`.

## Homebrew tap

The `tap` job of `hairy-release.yml` runs after a stable (non-prerelease) tag has been published. It checks out `basilelt/homebrew-tap` with the deploy key, runs `scripts/hairy-update-tap.sh <version> tap` (renders `Casks/hairychat.rb` from the release's macOS zip and the asset digest GitHub reports; arm64 only, `auto_updates true`, `livecheck` on the latest release, a quarantine `postflight` only when the release is not notarized) and force-pushes the branch `bump/hairychat-<version>`. The tap's own workflow tests `bump/**` branches and merges them into `main`. `scripts/hairy-update-tap.test.sh` checks the script against a fake `gh`.

- `HOMEBREW_TAP_DEPLOY_KEY`: private half of an SSH deploy key with write access on `basilelt/homebrew-tap`. Without it the job is skipped with a warning and the tap keeps the previous version.

## Dependencies

`.github/dependabot.yml` (replaces upstream's; the sync keeps ours on conflict) runs weekly for pub, github-actions, gradle (`/android`), bundler (`/android`, `/ios`, `/macos`) and docker, grouping minor and patch updates per ecosystem. Dependabot PRs run `hairy-ci`.

Bulk upgrade: run the "Hairy upgrade deps" workflow (optionally with `major`), which opens a PR, or locally `flutter pub upgrade --major-versions`. With `SYNC_TOKEN` unset, the repository setting "Allow GitHub Actions to create pull requests" must be on.

Sync lockfile handling: if an upstream merge conflicts only in `pubspec.lock` (and/or `.github/dependabot.yml`), the sync takes upstream's lock, runs `flutter pub get` with the pinned Flutter version so it fits the merged `pubspec.yaml`, and commits the merge. Any other conflict, including `pubspec.yaml`, aborts and opens the issue.

## Caches

GitHub keeps 10 GB of caches per repository and a tag run can only read caches saved on `main`. The pipelines therefore save on `main` only and every other ref restores.

- Linux packages: `.github/actions/apt-deps` restores one shared package set per runner image (`ImageOS` and `ImageVersion` are part of the key). It checks the result and falls back to `apt-get` when something is missing. A runner image rotation is a cold run.
- Rust (`flutter_vodozemac`, built from source by cargokit on every platform): `.github/actions/sccache`, one cache per platform and cargo profile.
- Native translation engine: `.github/actions/ccache`.
- Release profile caches (`*-release` sccache keys) are saved when `Hairy release` runs from `main` through `workflow_dispatch` without a tag. Run it once after a runner image rotation or a dependency bump to warm the next tag.
- Windows jobs do not use the Flutter SDK and pub caches: restoring them took 105 to 154 s per job and held 2 GB of the budget.
