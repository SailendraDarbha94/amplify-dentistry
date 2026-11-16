/// Guards where the sign-in session lives (README.md, "Phone backups"): the
/// device vault, whose iOS items stay on this iPhone and stay readable while
/// it is locked after the first unlock, and whose Android files are sealed
/// by a Keystore key in the no-backup folder; never shared preferences.
///
/// The tests read the platform files from disk, so they run from the package
/// root, as `flutter test` does.
library;

import 'dart:io';

import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:flutter_test/flutter_test.dart';

const String _kotlin =
    'android/app/src/main/kotlin/com/amplifydentistry/ampdent_mobile';

/// [source] without `//` and `/* */` comments, so commented-out code never
/// satisfies a check. None of the files read here has `//` in a string.
String _code(String path) =>
    File(path)
        .readAsStringSync()
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
        .replaceAll(RegExp(r'//[^\n]*'), '');

void main() {
  group('iOS Keychain', () {
    late String vault;

    setUpAll(() => vault = _code('ios/Runner/DeviceVault.swift'));

    test(
      'every item is this-device-only and readable after the first unlock',
      () {
        expect(
          vault,
          contains(
            'static let accessibility = '
            'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly',
          ),
        );
        expect(
          RegExp(r'kSecAttrAccessible as String: accessibility')
              .allMatches(vault),
          hasLength(1),
          reason: 'the attributes shared by add and update',
        );
        final classes = RegExp(r'kSecAttrAccessible[A-Za-z]+')
            .allMatches(vault)
            .map((m) => m.group(0))
            .toSet();
        expect(
          classes,
          {'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly'},
          reason:
              'WhenPasscodeSetThisDeviceOnly items vanish when the passcode is '
              'turned off; the others can move to another phone',
        );
      },
    );

    test('items are never synchronizable', () {
      expect(vault, contains('kSecAttrSynchronizable as String: false'));
      expect(vault, isNot(contains('kSecAttrSynchronizableAny')));
      expect(vault, isNot(contains('kCFBooleanTrue')));
      expect(
        RegExp(r'kSecAttrSynchronizable as String: true').hasMatch(vault),
        isFalse,
      );
    });

    test('Swift answers the channel Dart calls', () {
      expect(
        RegExp(r'static let channelName = "([^"]+)"')
            .firstMatch(vault)
            ?.group(1),
        deviceVaultChannel.name,
      );
      final delegate = _code('ios/Runner/AppDelegate.swift');
      final engine = delegate.indexOf(
        'func didInitializeImplicitFlutterEngine',
      );
      final register = delegate.indexOf('DeviceVault.register(with:');
      expect(engine, isNonNegative);
      expect(register, greaterThan(engine));
    });

    test('the Xcode project compiles the vault and its tests', () {
      final project = File('ios/Runner.xcodeproj/project.pbxproj')
          .readAsStringSync();
      String sources(String phase) =>
          RegExp('$phase /\\* Sources \\*/ = \\{[^}]*files = \\(([^)]*)\\)')
              .firstMatch(project)!
              .group(1)!;
      // 97C146EA...: the Runner target's Sources phase; 331C807D...: RunnerTests'.
      expect(
        sources('97C146EA1CF9000F007C117D'),
        contains('DeviceVault.swift in Sources'),
      );
      expect(
        sources('331C807D294A63A400263BE5'),
        contains('DeviceVaultTests.swift in Sources'),
      );
    });
  });

  group('Android Keystore', () {
    late String channel;
    late String vault;

    setUpAll(() {
      channel = _code('$_kotlin/DeviceVaultChannel.kt');
      vault = _code('$_kotlin/DeviceVault.kt');
    });

    test('entries live in the no-backup folder, sealed by a Keystore key', () {
      expect(channel, contains('noBackupFilesDir'));
      expect(channel, contains('"AndroidKeyStore"'));
      expect(vault, contains('"AES/GCM/NoPadding"'));
      for (final source in [channel, vault]) {
        expect(source, isNot(contains('SharedPreferences')));
        expect(
          RegExp(r'\.(filesDir|dataDir|cacheDir)\b').hasMatch(source),
          isFalse,
          reason: 'only the no-backup folder is never copied',
        );
      }
    });

    test('the key works while the phone is locked', () {
      for (final bound in [
        'setUserAuthenticationRequired',
        'setUnlockedDeviceRequired',
        'setUserPresenceRequired',
      ]) {
        expect(channel, isNot(contains(bound)), reason: 'sync runs locked');
      }
    });

    test('Kotlin answers the channel Dart calls', () {
      expect(
        RegExp(r'const val NAME = "([^"]+)"').firstMatch(channel)?.group(1),
        deviceVaultChannel.name,
      );
      expect(
        _code('$_kotlin/MainActivity.kt'),
        contains('DeviceVaultChannel.register('),
      );
    });
  });

  group('Dart', () {
    final library = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

    test('Supabase starts with the vault stores', () {
      final main = _code('lib/main.dart');
      expect(main, contains('authOptions: deviceAuthOptions(config, vault)'));
      for (final file in library) {
        final code = _code(file.path);
        if (file.path != 'lib/main.dart') {
          expect(
            code,
            isNot(contains('Supabase.initialize(')),
            reason: file.path,
          );
        }
        if (file.path != 'lib/core/device_session_storage.dart') {
          expect(
            code,
            isNot(contains('FlutterAuthClientOptions(')),
            reason: '${file.path} would build auth options without the vault',
          );
        }
      }
    });

    test('nothing in the app writes the session to shared preferences', () {
      for (final file in library) {
        final code = _code(file.path);
        expect(
          code,
          isNot(contains('package:shared_preferences/')),
          reason: '${file.path}: secrets belong in the device vault',
        );
        expect(
          code,
          isNot(contains('SharedPreferencesLocalStorage')),
          reason: file.path,
        );
        if (file.path != 'lib/core/device_session_storage.dart') {
          expect(
            code,
            isNot(contains('SharedPreferencesGotrueAsyncStorage')),
            reason: '${file.path}: only the legacy store reads it',
          );
        }
      }
    });
  });
}
