import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/account_window.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/notifications/push_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('account_window_test');
    AccountWindow.lockDirectory = tmp;
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  tearDown(() async {
    await AccountWindow.unlock('work');
    await tmp.delete(recursive: true);
  });

  test('parses the account of an account window', () {
    AccountWindow.parseArgs(['--title=@me:work.org', '--account=HairyChat-1']);
    expect(AccountWindow.clientName, 'HairyChat-1');
    AccountWindow.clientName = null;
    AccountWindow.parseArgs(['integration_test']);
    expect(AccountWindow.isAccountWindow, isFalse);
  });

  test('remembers and forgets accounts in their own window', () async {
    final store = AppSettings.store;
    await AccountWindow.setDetached(store, 'work', '@me:work.org');
    await AccountWindow.setDetached(store, 'home', '@me:home.org');
    expect(AccountWindow.detached(store), {
      'work': '@me:work.org',
      'home': '@me:home.org',
    });
    await AccountWindow.setDetached(store, 'work', null);
    await AccountWindow.setDetached(store, 'home', null);
    expect(AccountWindow.detached(store), isEmpty);
    expect(store.containsKey(AccountWindow.detachedKey), isFalse);
  });

  test(
    'another process cannot take an account this one holds',
    () async {
      Future<String> otherProcessLocks() async {
        final path = (await AccountWindow.lockFile('work')).path;
        final script = File('${tmp.path}/lock.dart')
          ..writeAsStringSync('''
import 'dart:io';
void main() {
  final file = File(r'$path').openSync(mode: FileMode.append);
  try {
    file.lockSync(FileLock.exclusive);
    stdout.write('locked');
  } on FileSystemException {
    stdout.write('busy');
  }
}
''');
        final result = await Process.run('dart', [script.path]);
        return result.stdout as String;
      }

      expect(await AccountWindow.tryLock('work'), isTrue);
      expect(await otherProcessLocks(), 'busy');
      await AccountWindow.unlock('work');
      expect(await otherProcessLocks(), 'locked');
    },
    skip: Platform.isLinux || Platform.isMacOS || Platform.isWindows
        ? false
        : 'desktop only',
  );

  test('the badge sums the unread counts of all accounts', () async {
    await AppSettings.store.setStringList(ClientManager.clientNamespace, [
      'home',
      'work',
    ]);
    expect(await updateAppBadgeForClient('home', 3), 3);
    expect(await updateAppBadgeForClient('work', 2), 5);
    expect(await updateAppBadgeForClient('home', 0), 2);
    await clearUnreadBadge('work');
  });
}
