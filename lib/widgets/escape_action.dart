// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

String? escapeTarget(String path) {
  final segments = Uri(path: path).pathSegments.where((s) => s.isNotEmpty);
  if (segments.length < 2 || segments.first != 'rooms') return null;
  return '/${segments.take(segments.length - 1).join('/')}';
}

class EscapeAction extends DismissAction {
  final GoRouter router;

  EscapeAction(this.router);

  @override
  Object? invoke(DismissIntent intent) {
    final target = escapeTarget(
      router.routerDelegate.currentConfiguration.uri.path,
    );
    if (target != null) router.go(target);
    return null;
  }
}
