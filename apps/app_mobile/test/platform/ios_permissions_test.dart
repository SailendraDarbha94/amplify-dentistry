/// Guards the permission texts iOS shows before the camera, the photo
/// library, the microphone or Face ID is used. iOS ends the app on the spot when a
/// plugin asks for one of these and Info.plist has no text for it, so each
/// plugin in pubspec.yaml that needs one is checked against the file.
///
/// The tests read the platform files from disk, so they run from the package
/// root, as `flutter test` does.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Info.plist keys each plugin needs before it may be used.
const Map<String, List<String>> _needs = {
  // Clinical photos and licence pictures: a camera shot or a library pick.
  'image_picker': [
    'NSCameraUsageDescription',
    'NSPhotoLibraryUsageDescription',
  ],
  // dantAI dictation.
  'record': ['NSMicrophoneUsageDescription'],
  // App lock: unlocking with Face ID.
  'local_auth': ['NSFaceIDUsageDescription'],
};

void main() {
  late String plist;
  late String pubspec;

  setUpAll(() {
    plist = File('ios/Runner/Info.plist').readAsStringSync();
    pubspec = File('pubspec.yaml').readAsStringSync();
  });

  /// The text for [key], or null when the file has none.
  String? text(String key) =>
      RegExp('<key>$key</key>\\s*<string>([^<]*)</string>')
          .firstMatch(plist)
          ?.group(1)
          ?.trim();

  for (final MapEntry(key: plugin, value: keys) in _needs.entries) {
    test('$plugin is still a dependency and has its iOS permission text', () {
      // A plugin that left the app should leave this table too.
      expect(pubspec, contains(RegExp('^  $plugin:', multiLine: true)));
      for (final key in keys) {
        final said = text(key);
        expect(said, isNotNull, reason: 'Info.plist has no $key');
        // A sentence a person can judge, not a placeholder.
        expect(said!.split(' ').length, greaterThan(5), reason: key);
        expect(said, endsWith('.'), reason: key);
      }
    });
  }

  test('Android asks for the microphone, the fingerprint prompt and the '
      'vibration, and for nothing it does not use', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final asked = RegExp(
      'uses-permission android:name="android.permission.([A-Z_]+)"',
    ).allMatches(manifest).map((m) => m.group(1)).toSet();
    // Photos go through the system camera and picker, which need none.
    // USE_BIOMETRIC is the app lock's fingerprint prompt (local_auth).
    // VIBRATE is dantAI's signal that the microphone turned itself off
    // (features/dantai/listening_signal.dart); Android asks nobody for it.
    expect(asked, {'INTERNET', 'RECORD_AUDIO', 'USE_BIOMETRIC', 'VIBRATE'});
  });
}
