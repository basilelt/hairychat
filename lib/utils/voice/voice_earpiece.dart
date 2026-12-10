// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

class VoiceEarpieceController {
  final Stream<bool> Function() proximity;
  final Future<void> Function(bool earpiece) route;
  final Future<void> Function(bool off) screenOff;
  final Future<bool> Function() outputIsExternal;

  StreamSubscription<bool>? _sub;
  bool _near = false;

  VoiceEarpieceController({
    required this.proximity,
    required this.route,
    required this.screenOff,
    required this.outputIsExternal,
  });

  bool get active => _sub != null;
  bool get isNear => _near;

  void start() {
    if (_sub != null) return;
    _sub = proximity().listen(_onProximity);
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    if (_near) {
      _near = false;
      await screenOff(false);
      await route(false);
    }
  }

  Future<void> _onProximity(bool near) async {
    if (near == _near) return;
    if (near && await outputIsExternal()) return;
    _near = near;
    await route(near);
    await screenOff(near);
  }
}
