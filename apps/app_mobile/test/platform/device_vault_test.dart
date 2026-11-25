/// The Dart side of the device vault channel (lib/core/device_vault.dart):
/// what it sends to the native vault and how it reports failures.
library;

import 'package:ampdent_mobile/core/device_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const vault = PlatformDeviceVault();
  late List<MethodCall> calls;
  late Map<String, String> stored;

  setUp(() {
    calls = [];
    stored = {};
    messenger.setMockMethodCallHandler(deviceVaultChannel, (call) async {
      calls.add(call);
      final arguments = (call.arguments as Map).cast<String, Object?>();
      final key = arguments['key']! as String;
      switch (call.method) {
        case 'read':
          return stored[key];
        case 'write':
          stored[key] = arguments['value']! as String;
          return null;
        case 'delete':
          stored.remove(key);
          return null;
      }
      throw MissingPluginException();
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(deviceVaultChannel, null));

  test('the channel name matches the native vaults', () {
    expect(deviceVaultChannel.name, 'ampdent/device_vault');
    expect(vault.channel, same(deviceVaultChannel));
  });

  test('writes, reads and deletes through the channel', () async {
    await vault.write('install-nonce', 'n-1');
    expect(await vault.read('install-nonce'), 'n-1');
    await vault.delete('install-nonce');
    expect(await vault.read('install-nonce'), isNull);

    expect(calls.map((c) => c.method), ['write', 'read', 'delete', 'read']);
    expect(calls.first.arguments, {'key': 'install-nonce', 'value': 'n-1'});
    expect(calls[2].arguments, {'key': 'install-nonce'});
  });

  test('a native error becomes a DeviceVaultException with its code', () async {
    messenger.setMockMethodCallHandler(deviceVaultChannel, (call) async {
      throw PlatformException(
        code: 'unavailable',
        message: 'Keychain status -25308',
      );
    });

    await expectLater(
      vault.read('install-nonce'),
      throwsA(
        isA<DeviceVaultException>()
            .having((e) => e.code, 'code', DeviceVaultException.unavailable)
            .having((e) => e.message, 'message', contains('-25308')),
      ),
    );
    await expectLater(
      vault.write('install-nonce', 'n'),
      throwsA(isA<DeviceVaultException>()),
    );
  });

  test('no native vault is reported as missing, not as an empty one', () async {
    messenger.setMockMethodCallHandler(deviceVaultChannel, null);

    await expectLater(
      vault.read('install-nonce'),
      throwsA(
        isA<DeviceVaultException>().having(
          (e) => e.code,
          'code',
          DeviceVaultException.missing,
        ),
      ),
    );
  });
}
