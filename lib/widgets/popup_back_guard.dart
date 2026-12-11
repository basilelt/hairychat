// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

class RootPopupObserver extends NavigatorObserver {
  final ValueNotifier<bool> hasPopup = ValueNotifier(false);
  final Set<Route<dynamic>> _popups = {};

  void _sync() => SchedulerBinding.instance.addPostFrameCallback(
    (_) => hasPopup.value = _popups.isNotEmpty,
  );

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _popups.add(route);
    _sync();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _popups.remove(route);
    _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _popups.remove(route);
    _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _popups.remove(oldRoute);
    if (newRoute is PopupRoute) _popups.add(newRoute);
    _sync();
  }
}

/// Predictive back is dispatched to every page route that is current in its
/// own navigator, including pages of the shell navigator that sit below a
/// dialog of the root navigator. Disabling the pop on those pages while a
/// root popup is open leaves the gesture to the popup.
final rootPopupObserver = RootPopupObserver();

class PopupBackGuard extends StatelessWidget {
  final Widget child;

  const PopupBackGuard({required this.child, super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: rootPopupObserver.hasPopup,
    builder: (context, hasPopup, child) =>
        PopScope(canPop: !hasPopup, child: child!),
    child: child,
  );
}
