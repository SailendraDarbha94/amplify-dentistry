import 'package:ampdent_mobile/core/cloud_config.dart';
import 'package:ampdent_mobile/core/orphaned_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show LocalStorage;

/// An in-memory stand-in for supabase_flutter's session store.
class _MemoryStorage extends LocalStorage {
  _MemoryStorage([this.session]);

  String? session;
  int initialized = 0;

  @override
  Future<void> initialize() async => initialized++;

  @override
  Future<bool> hasAccessToken() async => session != null;

  @override
  Future<String?> accessToken() async => session;

  @override
  Future<void> removePersistedSession() async => session = null;

  @override
  Future<void> persistSession(String persistSessionString) async =>
      session = persistSessionString;
}

class _BrokenStorage extends _MemoryStorage {
  _BrokenStorage() : super('session');

  @override
  Future<void> initialize() async => throw StateError('no preferences');
}

/// A session restored from an iOS backup without its clinic database
/// (README.md, "Phone backups").
void main() {
  const configured = CloudConfig(
    url: 'https://abcdefgh.supabase.co',
    anonKey: 'anon',
  );

  test('looks under the key Supabase.initialize stores the session at', () {
    expect(
      sessionStorageFor(configured).persistSessionKey,
      'sb-abcdefgh-auth-token',
    );
  });

  test('removes a session that arrived without a database', () async {
    final storage = _MemoryStorage('{"refresh_token":"r"}');

    await guardRestoredSession(
      configured,
      databaseExisted: false,
      storage: storage,
    );

    expect(storage.session, isNull);
  });

  test('keeps a session next to its database untouched', () async {
    final storage = _MemoryStorage('{"refresh_token":"r"}');

    await guardRestoredSession(
      configured,
      databaseExisted: true,
      storage: storage,
    );

    expect(storage.session, isNotNull);
    expect(storage.initialized, 0);
  });

  test('an offline-only build never reads the session store', () async {
    final storage = _MemoryStorage('{"refresh_token":"r"}');

    await guardRestoredSession(
      const CloudConfig(),
      databaseExisted: false,
      storage: storage,
    );

    expect(storage.session, isNotNull);
    expect(storage.initialized, 0);
  });

  test('reports whether there was anything to remove', () async {
    expect(await dropOrphanedSession(_MemoryStorage()), isFalse);
    expect(await dropOrphanedSession(_MemoryStorage('s')), isTrue);
  });

  test('a storage failure never blocks launch', () async {
    await expectLater(
      guardRestoredSession(
        configured,
        databaseExisted: false,
        storage: _BrokenStorage(),
      ),
      completes,
    );
  });
}
