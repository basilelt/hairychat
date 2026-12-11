// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The data protection keychain needs the restricted keychain-access-groups
/// entitlement and so a provisioning profile, which the macOS builds do not
/// have. The file based keychain works with any signature.
const macOsStorageOptions = MacOsOptions(usesDataProtectionKeychain: false);

/// Reads [key] from the keychain macOS builds use now and, when it is missing
/// there, moves a value an earlier build left in the data protection keychain.
Future<String?> readWithMacKeychainMigration(
  FlutterSecureStorage storage,
  String key, {
  FlutterSecureStorage? legacyStorage,
  bool? isMacOS,
}) => migrateMacKeychainValue(
  isMacOS: isMacOS ?? PlatformInfos.isMacOS,
  readCurrent: () => storage.read(key: key),
  readLegacy: () => (legacyStorage ?? const FlutterSecureStorage()).read(
    key: key,
    mOptions: const MacOsOptions(),
  ),
  writeCurrent: (value) => storage.write(key: key, value: value),
);

Future<String?> migrateMacKeychainValue({
  required bool isMacOS,
  required Future<String?> Function() readCurrent,
  required Future<String?> Function() readLegacy,
  required Future<void> Function(String value) writeCurrent,
}) async {
  final current = await readCurrent();
  if (current != null || !isMacOS) return current;
  String? legacy;
  try {
    legacy = await readLegacy();
  } catch (_) {
    return null;
  }
  if (legacy != null) await writeCurrent(legacy);
  return legacy;
}
