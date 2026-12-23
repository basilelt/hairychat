// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart';

typedef ApnsInfo = ({String topic, String environment});

abstract class Apns {
  static const _channel = MethodChannel('io.github.basilelt.hairychat/apns');
  static const defaultAppGroup = 'group.io.github.basilelt.hairychat';

  /// The app group the provisioning profile grants. A re-signer such as
  /// SideStore can rename it. Read from the file so it also works in the
  /// background engine that handles notification actions. Null when the
  /// profile grants no app group, so callers use the app's own storage.
  static final String? appGroup = _readAppGroup();

  static String? _readAppGroup() {
    if (!PlatformInfos.isIOS) return defaultAppGroup;
    try {
      final profile = latin1.decode(
        File(
          join(
            File(Platform.resolvedExecutable).parent.path,
            'embedded.mobileprovision',
          ),
        ).readAsBytesSync(),
      );
      final groups = RegExp(
        r'<key>com\.apple\.security\.application-groups</key>\s*<array>(.*?)</array>',
        dotAll: true,
      ).firstMatch(profile)?.group(1);
      return RegExp(
        '<string>(${RegExp.escape(defaultAppGroup)}[^<]*)</string>',
      ).firstMatch(groups ?? '')?.group(1);
    } catch (e, s) {
      Logs().w(
        'Unable to read the app group from the provisioning profile',
        e,
        s,
      );
      return defaultAppGroup;
    }
  }

  static ApnsInfo? _info;

  static Future<ApnsInfo?> info() async {
    if (!PlatformInfos.isIOS) return null;
    if (_info != null) return _info;
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('info');
      if (map == null) return null;
      return _info = (
        topic: map['topic'] as String? ?? '',
        environment: map['environment'] as String? ?? '',
      );
    } catch (e, s) {
      Logs().w('[Push] Unable to read APNs info', e, s);
      return null;
    }
  }

  /// Base64 APNs device token, as Sygnal expects it as pushkey.
  static Future<String> register() async => (await _channel
      .invokeMethod<String>('register')
      .timeout(const Duration(seconds: 30)))!;

  static Future<void> removeDelivered(String clientName, String roomId) =>
      _channel.invokeMethod('removeDelivered', {
        'clientName': clientName,
        'roomId': roomId,
      });

  /// Stores the unread count of one account where the notification service
  /// extension also writes it, and returns the sum over all accounts. A null
  /// [unread] forgets the account.
  static Future<int?> setUnread(String clientName, int? unread) =>
      _channel.invokeMethod<int>('setUnread', {
        'clientName': clientName,
        'unread': unread,
      });

  /// Tells the notification service extension which accounts exist, so it
  /// labels notifications with the account when there are several.
  static Future<void> setAccounts(List<String> clientNames) =>
      _channel.invokeMethod('setAccounts', clientNames);

  static void onForegroundPush(
    Future<void> Function(Map<String, Object?> payload) handler,
  ) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onForegroundPush') return;
      await handler(Map<String, Object?>.from(call.arguments as Map));
    });
  }
}
