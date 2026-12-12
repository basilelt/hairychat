import 'package:fluffychat/utils/save_file_remembering.dart';
import 'package:fluffychat/widgets/escape_action.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
