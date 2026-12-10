// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:matrix/matrix.dart';

abstract class DeviceConditions {
  Future<bool> isUnmetered();

  /// True when running on battery that is low or in power saving mode.
  Future<bool> isBatteryConstrained();
}

const lowBatteryPercent = 20;

class PlatformDeviceConditions implements DeviceConditions {
  final Battery _battery = Battery();

  @override
  Future<bool> isUnmetered() async {
    try {
      final result = await Connectivity().checkConnectivity();
      return result.contains(ConnectivityResult.wifi) ||
          result.contains(ConnectivityResult.ethernet);
    } catch (e, s) {
      Logs().w('Unable to read connectivity', e, s);
      return true;
    }
  }

  @override
  Future<bool> isBatteryConstrained() async {
    try {
      final state = await _battery.batteryState;
      if (state == BatteryState.charging || state == BatteryState.full) {
        return false;
      }
      if (await _battery.isInBatterySaveMode) return true;
      return await _battery.batteryLevel < lowBatteryPercent;
    } catch (_) {
      return false;
    }
  }
}
