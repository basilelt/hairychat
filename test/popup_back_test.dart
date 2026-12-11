// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/widgets/popup_back_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Future<void> backGesture(
  WidgetTester t,
  String method,
  Map<String, Object?> a,
) async {
  final data = SystemChannels.backGesture.codec.encodeMethodCall(
    MethodCall(method, a),
  );
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    data,
    (_) {},
  );
  await t.pump();
}

Future<void> swipeBack(WidgetTester t) async {
  final ev = {
    'touchOffset': [5.0, 300.0],
    'progress': 0.0,
    'swipeEdge': 0,
  };
  await backGesture(t, 'startBackGesture', ev);
  await backGesture(t, 'updateBackGestureProgress', {...ev, 'progress': 0.5});
  await backGesture(t, 'commitBackGesture', ev);
  await t.pumpAndSettle();
}

void main() {
  for (final wide in [false, true]) {
    for (final swipe in [true, false]) {
      testWidgets('back closes root dialog first wide=$wide swipe=$swipe', (
        t,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        t.view.physicalSize = Size(wide ? 1400 : 400, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        final router = GoRouter(
          initialLocation: '/rooms/a',
          observers: [rootPopupObserver],
          routes: [
            ShellRoute(
              pageBuilder: AppRoutes.noTransitionPageBuilder,
              routes: [
                GoRoute(
                  path: '/rooms',
                  pageBuilder: (c, s) =>
                      AppRoutes.defaultPageBuilder(c, s, const Text('LIST')),
                  routes: [
                    GoRoute(
                      path: ':id',
                      pageBuilder: (c, s) => AppRoutes.defaultPageBuilder(
                        c,
                        s,
                        Builder(
                          builder: (c) => TextButton(
                            onPressed: () => showDialog(
                              context: c,
                              builder: (_) =>
                                  const Dialog(child: Text('VIEWER')),
                            ),
                            child: const Text('CHAT'),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
        await t.pumpWidget(MaterialApp.router(routerConfig: router));
        await t.pumpAndSettle();
        await t.tap(find.text('CHAT'));
        await t.pumpAndSettle();
        expect(find.text('VIEWER'), findsOneWidget);

        Future<void> back() =>
            swipe ? swipeBack(t) : t.binding.handlePopRoute();

        await back();
        await t.pumpAndSettle();
        expect(find.text('VIEWER'), findsNothing);
        expect(find.text('CHAT'), findsOneWidget);

        await back();
        await t.pumpAndSettle();
        expect(find.text('CHAT'), findsNothing);
        expect(find.text('LIST'), findsOneWidget);
      });
    }
  }
}
