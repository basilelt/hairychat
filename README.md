<!--
SPDX-FileCopyrightText: 2019-Present Christian Kußowski
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat

SPDX-License-Identifier: AGPL-3.0-or-later
-->

<img src="assets/logo/img/logo.png" width="160">

# HairyChat

HairyChat is a fork of [FluffyChat](https://github.com/krille-chan/fluffychat), the open source [Matrix](https://matrix.org) client written in [Flutter](https://flutter.dev). It aims for a snappier UI and better management of custom emoji and stickers.

Website: https://basilelt.github.io/hairychat

## Install

Download from the [latest release](https://github.com/basilelt/hairychat/releases/latest): the universal `.apk` (Android), `-windows-x64-setup.exe` (Windows), `.AppImage` or tarball (Linux x64 and arm64), `-macos.zip` or `.dmg` (macOS, Apple Silicon). iOS is installed through SideStore: add the source `https://raw.githubusercontent.com/basilelt/hairychat/sidestore/source.json` (free Apple ID, no push or share extension) or `https://raw.githubusercontent.com/basilelt/hairychat/sidestore/source-paid.json` (paid Apple ID, with push and the share extension; see [docs/hairychat-ci.md](docs/hairychat-ci.md#ios-and-sidestore)). SideStore caches sources: pull to refresh the Sources tab after a release.

### macOS (Homebrew)

```sh
brew install --cask basilelt/tap/hairychat
```

The full `basilelt/tap/hairychat` name taps the repository on first use. Homebrew is only the first install: the app updates itself afterwards (see below) and the cask declares `auto_updates true`, so `brew upgrade` leaves it alone. While a release is not notarized the cask removes the quarantine flag after installing, because Gatekeeper would otherwise block the ad-hoc signed app; notarized releases need no workaround.

## Updates

HairyChat can update itself from the public GitHub releases of this repository on Android, Windows, Linux (AppImage) and macOS. It never installs anything without asking.

- It looks for a newer stable release at most once a day on start, and on demand with Settings, Check for updates. The only request is an unauthenticated `GET` to `api.github.com` with the user agent `HairyChat/<version>`; nothing identifying is sent. Turn the daily check off in Settings, Check for updates automatically.
- A prompt shows the release notes with Update, Later and Skip this version.
- The download comes from github.com over HTTPS and is checked against the SHA-256 digest GitHub publishes for the asset. Without a digest, or on a mismatch, it is refused.
- Android: the APK is handed to the system installer (you allow "install unknown apps" for HairyChat once). Android only accepts it when it is signed with the same key. Builds installed from a store are not offered updates.
- Windows: the setup program is started and HairyChat closes.
- Linux AppImage: the file is replaced in place and HairyChat offers to restart. Tarball and distribution installs open the release page.
- macOS: the app is replaced in place (also for a Homebrew install) and restarts. If the app folder is not writable, the `.dmg` is opened instead.

## Build

You need [Flutter](https://flutter.dev) and [Rust](https://www.rust-lang.org/tools/install).

```sh
git clone https://github.com/basilelt/hairychat.git
cd hairychat
flutter pub get
flutter run
```

See the upstream [FluffyChat repository](https://github.com/krille-chan/fluffychat) for the full build documentation, `config.json` and MDM configuration.

## Credits and license

HairyChat is based on FluffyChat by Christian Kußowski and contributors. Like FluffyChat it is licensed under the [GNU AGPL-3.0](LICENSE). The HairyChat logo is adapted from the FluffyChat logo by Fabiyamada ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)): the ears were removed and fur was added.
