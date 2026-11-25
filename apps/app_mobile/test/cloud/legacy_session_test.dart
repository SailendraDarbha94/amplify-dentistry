/// Moving a session an earlier build left in shared preferences into the
/// device vault (lib/core/device_session_storage.dart, moveLegacySession).
library;

import 'package:ampdent_mobile/core/device_session_storage.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/memory_device_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sessionKey = 'sb-abcdefgh-auth-token';
  const sessionJson = '{"access_token":"a","refresh_token":"r"}';

  group('from the real shared preferences', () {
    setUp(() {
      // The names on disk: FlutterSharedPreferences.xml on Android,
      // NSUserDefaults on iOS, both with the plugin's "flutter." prefix.
      SharedPreferences.setMockInitialValues({
        'flutter.$sessionKey': sessionJson,
        'flutter.supabase.auth.token-code-verifier': 'verifier/signedIn',
        'flutter.unrelated': 'kept',
      });
    });

    test('moves the session and the verifier, then deletes them', () async {
      final vault = MemoryDeviceVault();

      final moved = await moveLegacySession(
        legacy: SharedPreferencesAuthStore(),
        vault: vault,
        sessionKey: sessionKey,
      );

      expect(moved, 2);
      expect(vault.values, {
        sessionKey: sessionJson,
        pkceVerifierKey: 'verifier/signedIn',
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getKeys(), {'unrelated'});
    });

    test('happens once: a later launch finds nothing to move', () async {
      final vault = MemoryDeviceVault();
      await moveLegacySession(
        legacy: SharedPreferencesAuthStore(),
        vault: vault,
        sessionKey: sessionKey,
      );
      vault.calls.clear();

      final moved = await moveLegacySession(
        legacy: SharedPreferencesAuthStore(),
        vault: vault,
        sessionKey: sessionKey,
      );

      expect(moved, 0);
      expect(vault.calls, isEmpty, reason: 'nothing written or deleted');
      expect(vault.values[sessionKey], sessionJson);
    });

    test('a vault that cannot write keeps the session where it was', () async {
      final vault = MemoryDeviceVault()..failWrites = true;

      await expectLater(
        moveLegacySession(
          legacy: SharedPreferencesAuthStore(),
          vault: vault,
          sessionKey: sessionKey,
        ),
        throwsA(isA<DeviceVaultException>()),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(sessionKey), sessionJson);
      expect(vault.values, isEmpty);
    });
  });

  test('an interrupted move finishes on the next launch', () async {
    final legacy = MemoryLegacyAuthStore({sessionKey: sessionJson})
      ..failRemoves = true;
    final vault = MemoryDeviceVault();

    await expectLater(
      moveLegacySession(legacy: legacy, vault: vault, sessionKey: sessionKey),
      throwsStateError,
    );
    expect(vault.values[sessionKey], sessionJson);
    expect(legacy.values[sessionKey], sessionJson);

    legacy.failRemoves = false;
    expect(
      await moveLegacySession(
        legacy: legacy,
        vault: vault,
        sessionKey: sessionKey,
      ),
      1,
    );
    expect(legacy.values, isEmpty);
    expect(vault.values, {sessionKey: sessionJson});
  });

  test(
    'the shared-preferences session replaces one already in the vault',
    () async {
      // An older build reinstalled and signed in again: its session is newer.
      final legacy = MemoryLegacyAuthStore({
        sessionKey: '{"refresh_token":"new"}',
      });
      final vault = MemoryDeviceVault({sessionKey: '{"refresh_token":"old"}'});

      await moveLegacySession(
        legacy: legacy,
        vault: vault,
        sessionKey: sessionKey,
      );

      expect(vault.values[sessionKey], '{"refresh_token":"new"}');
      expect(legacy.values, isEmpty);
    },
  );

  test('a verifier alone moves too', () async {
    final legacy = MemoryLegacyAuthStore({pkceVerifierKey: 'v'});
    final vault = MemoryDeviceVault();

    expect(
      await moveLegacySession(
        legacy: legacy,
        vault: vault,
        sessionKey: sessionKey,
      ),
      1,
    );
    expect(vault.values, {pkceVerifierKey: 'v'});
  });
}
