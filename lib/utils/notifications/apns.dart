// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

typedef ApnsInfo = ({String topic, String environment, String appGroup});

abstract class Apns {
  static const _channel = MethodChannel('io.github.basilelt.hairychat/apns');
  static const defaultAppGroup = 'group.io.github.basilelt.hairychat';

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
        appGroup: map['appGroup'] as String? ?? defaultAppGroup,
      );
    } on PlatformException catch (e, s) {
      Logs().w('[Push] Unable to read APNs info', e, s);
      return null;
    }
  }

  static Future<String> appGroup() async =>
      (await info())?.appGroup ?? defaultAppGroup;

  /// Base64 APNs device token, as Sygnal expects it as pushkey.
  static Future<String> register() async =>
      (await _channel.invokeMethod<String>('register'))!;

  static Future<void> removeDelivered(String clientName, String roomId) =>
      _channel.invokeMethod('removeDelivered', {
        'clientName': clientName,
        'roomId': roomId,
      });

  static void onForegroundPush(
    Future<void> Function(Map<String, Object?> payload) handler,
  ) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onForegroundPush') return;
      await handler(Map<String, Object?>.from(call.arguments as Map));
    });
  }
}
