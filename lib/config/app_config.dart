// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:fluffychat/utils/platform_infos.dart';

abstract class AppConfig {
  static const Color primaryColor = Color(0xFF261386);

  static const Color chatColor = primaryColor;
  static double get messageFontSize => PlatformInfos.isDesktop ? 14.0 : 16.0;
  static const bool allowOtherHomeservers = true;
  static const bool enableRegistration = true;
  static const bool hideTypingUsernames = false;

  static const String inviteLinkPrefix = 'https://matrix.to/#/';
  static const String deepLinkPrefix = 'io.github.basilelt.hairychat://chat/';
  static const String schemePrefix = 'matrix:';
  static const String pushNotificationsChannelId = 'hairychat_push';
  static const String pushNotificationsAppId = 'io.github.basilelt.hairychat';
  // Must not match the Android app id glob io.github.basilelt.hairychat.* in Sygnal
  static const String apnsPushAppId = 'io.github.basilelt.hairychat-ios';
  static const double borderRadius = 18.0;
  static const double spaceBorderRadius = 11.0;
  static const double columnWidth = 360.0;

  static const String enablePushTutorial =
      'https://basilelt.github.io/hairychat/help/push/';
  static const String encryptionTutorial =
      'https://basilelt.github.io/hairychat/help/encryption/';
  static const String howDoIGetStickersTutorial =
      'https://basilelt.github.io/hairychat/help/stickers/';
  static const String appId = 'io.github.basilelt.hairychat';
  static const String appOpenUrlScheme = 'io.github.basilelt.hairychat';
  static const String appSsoUrlScheme = 'io.github.basilelt.hairychat.auth';
  // Identifies the notification activation callback on Windows. Never change!
  static const String windowsNotificationGuid =
      '4894dfda-c70a-4ebc-b139-acae55f3988d';

  static const String sourceCodeUrl = 'https://github.com/basilelt/hairychat';
  static const String supportUrl =
      'https://github.com/basilelt/hairychat/issues';
  static const String changelogUrl =
      'https://github.com/basilelt/hairychat/releases';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/basilelt/hairychat/releases/latest';

  static const Set<String> defaultReactions = {'👍', '❤️', '😂', '😮', '😢'};

  static final Uri newIssueUrl = Uri(
    scheme: 'https',
    host: 'github.com',
    path: '/basilelt/hairychat/issues/new',
  );

  static const String problemReportTemplate = 'problem_report.yml';

  static final Uri homeserverList = Uri(
    scheme: 'https',
    host: 'raw.githubusercontent.com',
    path: 'krille-chan/fluffychat/refs/heads/main/recommended_homeservers.json',
  );

  static const String mainIsolatePortName = 'main_isolate';
  static const String pushIsolatePortName = 'push_isolate';
  static const String pushHelperCrashReportKey = 'push_helper_crash_report';

  static const String vodozemacVersion = '0.10.0';
}
