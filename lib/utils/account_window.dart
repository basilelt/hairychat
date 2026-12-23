import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Desktop accounts that live in their own window run in their own process.
/// A per-account file lock decides which process owns an account, so two
/// processes never sync the same client or open the same database.
abstract class AccountWindow {
  static const accountArg = '--account=';
  static const titleArg = '--title=';
  static const detachedKey = 'hairychat.detached_clients';
  static const _macosChannel = MethodChannel('hairychat/macos');

  /// The client this process is limited to, when started as an account window.
  static String? clientName;

  static bool get isAccountWindow => clientName != null;

  static bool get isSupported => PlatformInfos.isDesktop;

  static void parseArgs(List<String> args) {
    final arg = args.firstWhere(
      (a) => a.startsWith(accountArg),
      orElse: () => '',
    );
    if (arg.length > accountArg.length) {
      clientName = arg.substring(accountArg.length);
    }
  }

  static final _locks = <String, RandomAccessFile>{};

  @visibleForTesting
  static Directory? lockDirectory;

  static Future<Directory> _lockDir() async {
    final dir =
        lockDirectory ??
        Directory(
          join((await getApplicationSupportDirectory()).path, 'account_locks'),
        );
    await dir.create(recursive: true);
    return dir;
  }

  /// Whether this process owns [name] (now or after this call). Always true
  /// where accounts cannot be split across windows.
  static Future<bool> tryLock(String name) async {
    if (!isSupported) return true;
    if (_locks.containsKey(name)) return true;
    RandomAccessFile? file;
    try {
      file = await (await lockFile(name)).open(mode: FileMode.append);
      await file.lock(FileLock.exclusive);
      _locks[name] = file;
      return true;
    } on FileSystemException {
      await file?.close();
      return false;
    }
  }

  static Future<File> lockFile(String name) async => File(
    join(
      (await _lockDir()).path,
      '${base64Url.encode(utf8.encode(name))}.lock',
    ),
  );

  static Future<void> unlock(String name) async {
    final file = _locks.remove(name);
    if (file == null) return;
    await file.unlock();
    await file.close();
  }

  /// Accounts the user moved to their own window: client name to Matrix ID.
  static Map<String, String> detached(SharedPreferences store) {
    final raw = store.getString(detachedKey);
    if (raw == null) return {};
    try {
      return Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (e, s) {
      Logs().w('Detached account list is corrupted', e, s);
      return {};
    }
  }

  static Future<void> setDetached(
    SharedPreferences store,
    String name,
    String? userId,
  ) async {
    await store.reload();
    final map = detached(store);
    if (userId == null) {
      if (map.remove(name) == null) return;
    } else {
      map[name] = userId;
    }
    if (map.isEmpty) {
      await store.remove(detachedKey);
    } else {
      await store.setString(detachedKey, jsonEncode(map));
    }
  }

  /// Starts a new process that shows only [name]. The caller must have
  /// released the lock, which the new process takes.
  @visibleForTesting
  static Future<void> Function(List<String> args)? launcher;

  static Future<void> open(String name, String title) async {
    final args = ['$accountArg$name', '$titleArg$title'];
    final launcher = AccountWindow.launcher;
    if (launcher != null) return launcher(args);
    if (PlatformInfos.isMacOS) {
      await _macosChannel.invokeMethod('openAccountWindow', args);
      return;
    }
    await Process.start(
      Platform.resolvedExecutable,
      args,
      mode: ProcessStartMode.detached,
    );
  }
}
