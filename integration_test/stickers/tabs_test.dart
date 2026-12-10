// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../utils/fluffy_chat_tester.dart';
import 'harness.dart';

const phoneTabWidth = (360 - 16) / 4 - 8;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Picker tab labels fit at phone width', (widgetTester) async {
    final tester = await widgetTester.startFluffyChatTest();
    await tester.loginAndOpenGroup();
    await tester.tap(find.byTooltip('Emojis'));
    await widgetTester.pump(const Duration(seconds: 1));
    for (final label in ['Emojis', 'Stickers', 'Custom', 'GIFs']) {
      final finder = find.descendant(
        of: find.byType(TabBar),
        matching: find.text(label),
      );
      expect(finder, findsOneWidget);
      final p = widgetTester.renderObject<RenderParagraph>(finder);
      expect(p.didExceedMaxLines, false, reason: '$label truncated');
      final painter = TextPainter(
        text: p.text,
        textDirection: TextDirection.ltr,
      )..layout();
      expect(
        painter.width,
        lessThanOrEqualTo(phoneTabWidth),
        reason: '$label too wide for a 360dp screen',
      );
    }
    await tester.shot('picker_tabs');
  });
}
