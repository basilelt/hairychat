import 'package:fluffychat/utils/save_file_remembering.dart';
import 'package:fluffychat/widgets/escape_action.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

GoRouter _router() => GoRouter(
  initialLocation: '/rooms/!a:example.org',
  routes: [
    GoRoute(
      path: '/rooms',
      builder: (_, _) => const Scaffold(body: Text('list')),
      routes: [
        GoRoute(
          path: ':roomid',
          builder: (context, _) => Scaffold(
            body: Column(
              children: [
                const Focus(autofocus: true, child: Text('timeline')),
                TextButton(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => const Dialog(child: Text('viewer')),
                  ),
                  child: const Text('open'),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  ],
);

Future<GoRouter> _pump(WidgetTester tester) async {
  final router = _router();
  await tester.pumpWidget(
    EscapeHandler(
      router: router,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

String _path(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.path;

void main() {
  test('escape goes up one level under /rooms', () {
    expect(escapeTarget('/rooms/!abc:example.org'), '/rooms');
    expect(
      escapeTarget('/rooms/!abc:example.org/details'),
      '/rooms/!abc:example.org',
    );
    expect(escapeTarget('/rooms/settings/style'), '/rooms/settings');
    expect(escapeTarget('/rooms'), isNull);
    expect(escapeTarget('/home/login'), isNull);
  });

  test('save directory comes from the saved file uri', () {
    expect(
      saveDirectoryOf(Uri.file('/Users/me/Pictures/cat.png')),
      '/Users/me/Pictures',
    );
    expect(saveDirectoryOf(Uri.parse('content://media/1')), isNull);
    expect(saveDirectoryOf(null), isNull);
  });

  testWidgets('escape on a focused chat page closes the chat', (tester) async {
    final router = await _pump(tester);
    expect(_path(router), '/rooms/!a:example.org');
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(_path(router), '/rooms');
    expect(find.text('list'), findsOneWidget);
  });

  testWidgets('escape closes an open dialog and keeps the chat', (
    tester,
  ) async {
    final router = await _pump(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('viewer'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('viewer'), findsNothing);
    expect(_path(router), '/rooms/!a:example.org');
  });

  testWidgets('escape on the chat list is consumed and stays', (tester) async {
    final router = await _pump(tester);
    router.go('/rooms');
    await tester.pumpAndSettle();
    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(handled, isTrue);
    expect(_path(router), '/rooms');
  });
}
