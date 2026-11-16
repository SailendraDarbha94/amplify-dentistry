/// supabase_flutter's session and PKCE stores backed by the device vault
/// (lib/core/device_session_storage.dart).
library;

import 'package:ampdent_mobile/core/cloud_config.dart';
import 'package:ampdent_mobile/core/device_session_storage.dart';
import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthFlowType, GoTrueClient, OAuthProvider;

import '../helpers/memory_device_vault.dart';

void main() {
  const config = CloudConfig(
    url: 'https://abcdefgh.supabase.co',
    anonKey: 'anon',
  );
  const sessionJson = '{"access_token":"a","refresh_token":"r"}';

  group('keys', () {
    test('the session key is the one Supabase.initialize uses', () {
      // supabase_flutter 2.18: "sb-${Uri.parse(url).host.split(".").first}-auth-token".
      expect(
        sessionKeyFor(config),
        'sb-${Uri.parse(config.url).host.split('.').first}-auth-token',
      );
      expect(sessionKeyFor(config), 'sb-abcdefgh-auth-token');
    });

    test(
      'the verifier key is the one gotrue writes in a PKCE sign-in',
      () async {
        final vault = MemoryDeviceVault();
        final auth = GoTrueClient(
          url: '${config.url}/auth/v1',
          asyncStorage: DeviceAuthFlowStorage(vault),
          flowType: AuthFlowType.pkce,
        );

        await auth.getOAuthSignInUrl(provider: OAuthProvider.google);

        expect(vault.values.keys, [pkceVerifierKey]);
        expect(vault.values[pkceVerifierKey], isNotEmpty);
      },
    );

    test('a sign-in leaves the session and the verifier behind', () {
      expect(authKeys('sb-abcdefgh-auth-token'), [
        'sb-abcdefgh-auth-token',
        'supabase.auth.token-code-verifier',
      ]);
    });
  });

  group('DeviceSessionStorage', () {
    late MemoryDeviceVault vault;
    late DeviceSessionStorage storage;

    setUp(() {
      vault = MemoryDeviceVault();
      storage = DeviceSessionStorage(
        vault: vault,
        persistSessionKey: sessionKeyFor(config),
      );
    });

    test('starts with no session', () async {
      await storage.initialize();
      expect(await storage.hasAccessToken(), isFalse);
      expect(await storage.accessToken(), isNull);
    });

    test('persists, returns and removes the session in the vault', () async {
      await storage.persistSession(sessionJson);

      expect(vault.values, {'sb-abcdefgh-auth-token': sessionJson});
      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), sessionJson);

      await storage.removePersistedSession();
      expect(vault.values, isEmpty);
      expect(await storage.hasAccessToken(), isFalse);
    });

    test('a token refresh replaces the stored session', () async {
      await storage.persistSession(sessionJson);
      await storage.persistSession('{"refresh_token":"r2"}');
      expect(await storage.accessToken(), '{"refresh_token":"r2"}');
    });

    test('an unavailable vault fails instead of looking signed out', () async {
      await storage.persistSession(sessionJson);
      vault.unavailable = true;

      await expectLater(
        storage.hasAccessToken(),
        throwsA(isA<DeviceVaultException>()),
      );
      await expectLater(
        storage.accessToken(),
        throwsA(isA<DeviceVaultException>()),
      );
      vault.unavailable = false;
      expect(await storage.accessToken(), sessionJson);
    });
  });

  group('DeviceAuthFlowStorage', () {
    test('keeps the verifier in the vault', () async {
      final vault = MemoryDeviceVault();
      final storage = DeviceAuthFlowStorage(vault);

      await storage.setItem(key: pkceVerifierKey, value: 'v/signedIn');
      expect(vault.values, {pkceVerifierKey: 'v/signedIn'});
      expect(await storage.getItem(key: pkceVerifierKey), 'v/signedIn');

      await storage.removeItem(key: pkceVerifierKey);
      expect(await storage.getItem(key: pkceVerifierKey), isNull);
    });
  });

  test('connectCloud options keep both stores in the vault', () {
    final vault = MemoryDeviceVault();
    final options = deviceAuthOptions(config, vault);

    expect(options.authFlowType, AuthFlowType.pkce);
    expect(
      options.localStorage,
      isA<DeviceSessionStorage>()
          .having((s) => s.vault, 'vault', same(vault))
          .having((s) => s.persistSessionKey, 'key', 'sb-abcdefgh-auth-token'),
    );
    expect(
      options.pkceAsyncStorage,
      isA<DeviceAuthFlowStorage>().having((s) => s.vault, 'vault', same(vault)),
    );
  });
}
