/// Where `supabase_flutter` keeps the sign-in session: the [DeviceVault]
/// (iOS Keychain, this device only; Android Keystore-sealed no-backup files)
/// instead of its default shared preferences, which iOS iCloud and computer
/// backups carry (NSUserDefaults). `connectCloud` in main.dart passes
/// [deviceAuthOptions] to `Supabase.initialize`. Policy: README.md, "Phone
/// backups".
library;

import 'package:supabase_flutter/supabase_flutter.dart'
    show
        AuthFlowType,
        FlutterAuthClientOptions,
        GotrueAsyncStorage,
        LocalStorage,
        SharedPreferencesGotrueAsyncStorage;

import 'cloud_config.dart';
import 'device_vault.dart';

/// The key of [config]'s session, `sb-<project ref>-auth-token`: the name
/// `Supabase.initialize` gives its default store, kept so a session moved
/// out of shared preferences sits under the same name.
String sessionKeyFor(CloudConfig config) =>
    'sb-${config.projectRef}-auth-token';

/// gotrue's key for the PKCE code verifier of a sign-in in progress
/// (`Constants.defaultStorageKey` + `-code-verifier`; gotrue does not export
/// the constant, so `device_session_storage_test.dart` pins it).
const String pkceVerifierKey = 'supabase.auth.token-code-verifier';

/// The session store `supabase_flutter` reads at start and writes on every
/// sign-in and token refresh, kept in [vault] under [persistSessionKey].
/// A vault failure is thrown, never reported as "no session": at start it
/// fails `Supabase.initialize` (the app then runs offline for that launch)
/// rather than looking signed out.
class DeviceSessionStorage extends LocalStorage {
  /// Creates the store.
  const DeviceSessionStorage({
    required this.vault,
    required this.persistSessionKey,
  });

  /// Where the session lives.
  final DeviceVault vault;

  /// The vault key ([sessionKeyFor]).
  final String persistSessionKey;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async =>
      await vault.read(persistSessionKey) != null;

  @override
  Future<String?> accessToken() => vault.read(persistSessionKey);

  @override
  Future<void> removePersistedSession() => vault.delete(persistSessionKey);

  @override
  Future<void> persistSession(String persistSessionString) =>
      vault.write(persistSessionKey, persistSessionString);
}

/// gotrue's store for the PKCE verifier, kept in [vault].
class DeviceAuthFlowStorage extends GotrueAsyncStorage {
  /// Creates the store.
  const DeviceAuthFlowStorage(this.vault);

  /// Where the verifier lives.
  final DeviceVault vault;

  @override
  Future<String?> getItem({required String key}) => vault.read(key);

  @override
  Future<void> setItem({required String key, required String value}) =>
      vault.write(key, value);

  @override
  Future<void> removeItem({required String key}) => vault.delete(key);
}

/// The auth options `connectCloud` uses: the PKCE flow, with the session and
/// the verifier both in [vault], so `supabase_flutter` never writes them to
/// shared preferences.
FlutterAuthClientOptions deviceAuthOptions(
  CloudConfig config,
  DeviceVault vault,
) => FlutterAuthClientOptions(
  authFlowType: AuthFlowType.pkce,
  localStorage: DeviceSessionStorage(
    vault: vault,
    persistSessionKey: sessionKeyFor(config),
  ),
  pkceAsyncStorage: DeviceAuthFlowStorage(vault),
);

/// Where builds before the vault kept the session and the verifier:
/// `supabase_flutter`'s default stores, which both read and write
/// `SharedPreferences` under the key they are given
/// (`flutter.sb-<ref>-auth-token` and `flutter.supabase.auth.token-code-verifier`
/// on disk: `FlutterSharedPreferences.xml` on Android, NSUserDefaults on
/// iOS).
abstract class LegacyAuthStore {
  /// The value under [key], or null.
  Future<String?> read(String key);

  /// Deletes [key].
  Future<void> remove(String key);
}

/// [LegacyAuthStore] over `supabase_flutter`'s own shared-preferences store,
/// so it reads exactly what the default stores wrote.
class SharedPreferencesAuthStore implements LegacyAuthStore {
  /// Creates the store; shared preferences load on first use.
  SharedPreferencesAuthStore();

  late final SharedPreferencesGotrueAsyncStorage _prefs =
      SharedPreferencesGotrueAsyncStorage();

  @override
  Future<String?> read(String key) => _prefs.getItem(key: key);

  @override
  Future<void> remove(String key) => _prefs.removeItem(key: key);
}

/// The keys of every value a sign-in leaves behind for [sessionKey]: the
/// session and the PKCE verifier.
List<String> authKeys(String sessionKey) => [sessionKey, pkceVerifierKey];

/// Moves the session and verifier an earlier build left in [legacy] into
/// [vault] and deletes them from [legacy]; returns how many it moved.
///
/// A value is deleted only once the vault holds it, so a failure leaves it
/// where it was for the next launch (the caller keeps the cloud off until a
/// launch completes the move). A value already in the vault is replaced:
/// the shared-preferences copy can only be the newer one (an older build
/// reinstalled and signed in) or the same one (an earlier move that stopped
/// before deleting). Runs on every launch, which costs one read once the
/// keys are gone and also clears a key an older build writes again.
Future<int> moveLegacySession({
  required LegacyAuthStore legacy,
  required DeviceVault vault,
  required String sessionKey,
}) async {
  var moved = 0;
  for (final key in authKeys(sessionKey)) {
    final value = await legacy.read(key);
    if (value == null) continue;
    await vault.write(key, value);
    await legacy.remove(key);
    moved++;
  }
  return moved;
}
