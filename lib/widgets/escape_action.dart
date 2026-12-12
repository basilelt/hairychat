// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

String? escapeTarget(String path) {
  final segments = Uri(path: path).pathSegments.where((s) => s.isNotEmpty);
  if (segments.length < 2 || segments.first != 'rooms') return null;
  return '/${segments.take(segments.length - 1).join('/')}';
}

class EscapeHandler extends StatelessWidget {
  final GoRouter router;
  final Widget child;

  const EscapeHandler({required this.router, required this.child, super.key});

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      final target = escapeTarget(
        router.routerDelegate.currentConfiguration.uri.path,
      );
      if (target != null) router.go(target);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKeyEvent,
    child: child,
  );
}
