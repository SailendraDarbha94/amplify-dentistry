/// Guards the phone-backup policy (README.md, "Phone backups"): Android's
/// cloud backup and device-to-device transfer copy nothing, and iOS marks the
/// app's store folder excluded from iCloud and computer backups at launch.
///
/// The tests read the platform files from disk, so they run from the package
/// root, as `flutter test` does.
library;

import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/app_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

const String _androidNs = 'http://schemas.android.com/apk/res/android';
const String _toolsNs = 'http://schemas.android.com/tools';
const String _main = 'android/app/src/main';
const List<String> _backupAttributes = [
  'allowBackup',
  'fullBackupContent',
  'dataExtractionRules',
];
const Set<String> _ruleFiles = {
  'backup_rules.xml',
  'data_extraction_rules.xml',
};

/// Every domain the two Android rule formats accept (lint's
/// FullBackupContentDetector.VALID_DOMAINS). The root domain does not cover
/// file, database or sharedpref, so excluding everything means all nine.
const Set<String> _allDomains = {
  'root',
  'file',
  'database',
  'sharedpref',
  'external',
  'device_root',
  'device_file',
  'device_database',
  'device_sharedpref',
};

XmlElement _root(String path) =>
    XmlDocument.parse(File(path).readAsStringSync()).rootElement;

/// Asserts that [rules] only excludes, and excludes every domain whole.
void _expectExcludesEverything(XmlElement rules) {
  final children = rules.childElements.toList();
  expect(children.map((e) => e.name.local).toSet(), {
    'exclude',
  }, reason: 'an <include> turns the file into an allow-list');
  for (final rule in children) {
    final domain = rule.getAttribute('domain');
    expect(rule.getAttribute('path'), '.', reason: '$domain must be whole');
    expect(rule.getAttribute('requireFlags'), isNull, reason: '$domain');
  }
  expect(children.map((e) => e.getAttribute('domain')).toSet(), _allDomains);
  expect(children, hasLength(_allDomains.length), reason: 'one rule each');
}

/// [swift] without `//` and `/* */` comments, so commented-out code never
/// satisfies a check. AppDelegate.swift has no string literal holding `//`.
String _withoutComments(String swift) => swift
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//[^\n]*'), '');

void main() {
  group('Android manifest', () {
    late XmlElement application;

    setUpAll(() {
      application = _root('$_main/AndroidManifest.xml')
          .getElement('application')!;
    });

    String? attribute(String name) =>
        application.getAttribute(name, namespaceUri: _androidNs);

    test('turns backup off and names both rule files', () {
      expect(attribute('allowBackup'), 'false');
      expect(attribute('fullBackupContent'), '@xml/backup_rules');
      expect(attribute('dataExtractionRules'), '@xml/data_extraction_rules');
    });

    test('both rule files exist where the manifest points', () {
      expect(File('$_main/res/xml/backup_rules.xml').existsSync(), isTrue);
      expect(
        File('$_main/res/xml/data_extraction_rules.xml').existsSync(),
        isTrue,
      );
    });

    test('no source set turns backup back on', () {
      final manifests = Directory('android/app/src')
          .listSync()
          .whereType<Directory>()
          .map((d) => File('${d.path}/AndroidManifest.xml'))
          .where((f) => f.existsSync())
          .toList();
      expect(manifests, hasLength(greaterThanOrEqualTo(3)));
      for (final manifest in manifests) {
        final app = _root(manifest.path).getElement('application');
        if (app == null) continue;
        for (final name in _backupAttributes) {
          final value = app.getAttribute(name, namespaceUri: _androidNs);
          expect(
            value == null || value == attribute(name),
            isTrue,
            reason: '${manifest.path} sets $name="$value"',
          );
        }
        final removed = app.getAttribute('remove', namespaceUri: _toolsNs);
        for (final name in _backupAttributes) {
          expect(
            removed?.contains('android:$name') ?? false,
            isFalse,
            reason: '${manifest.path} removes android:$name',
          );
        }
        if (manifest.path != '$_main/AndroidManifest.xml') {
          expect(
            app.getAttribute('node', namespaceUri: _toolsNs),
            isNull,
            reason: '${manifest.path} replaces or removes <application>',
          );
        }
      }
    });

    test('the rule files live only in main/res/xml', () {
      final copies = Directory('android/app/src')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => _ruleFiles.contains(f.uri.pathSegments.last))
          .map((f) => f.path)
          .toSet();
      expect(copies, {for (final name in _ruleFiles) '$_main/res/xml/$name'});
    });
  });

  group('data_extraction_rules.xml (Android 12 and later)', () {
    late XmlElement rules;

    setUpAll(() => rules = _root('$_main/res/xml/data_extraction_rules.xml'));

    test('has one cloud-backup and one device-transfer section', () {
      expect(rules.name.local, 'data-extraction-rules');
      expect(rules.childElements.map((e) => e.name.local).toList(), [
        'cloud-backup',
        'device-transfer',
      ]);
    });

    test('cloud backup copies nothing', () {
      _expectExcludesEverything(rules.getElement('cloud-backup')!);
    });

    test('device-to-device transfer copies nothing', () {
      _expectExcludesEverything(rules.getElement('device-transfer')!);
    });
  });

  test('backup_rules.xml (Android 11 and earlier) copies nothing', () {
    final rules = _root('$_main/res/xml/backup_rules.xml');
    expect(rules.name.local, 'full-backup-content');
    _expectExcludesEverything(rules);
  });

  group('iOS', () {
    late String delegate;

    setUpAll(() {
      delegate = _withoutComments(
        File('ios/Runner/AppDelegate.swift').readAsStringSync(),
      );
    });

    test('launch marks the store folder before the engine starts', () {
      final launch = delegate.indexOf(
        'didFinishLaunchingWithOptions launchOptions',
      );
      final call = RegExp(
        r'^\s*BackupExclusion\.applyAtLaunch\(\)',
        multiLine: true,
      ).firstMatch(delegate);
      final engine = delegate.indexOf(
        'super.application(application, didFinishLaunchingWithOptions',
      );
      expect(launch, isNonNegative);
      expect(call, isNotNull, reason: 'the call is missing or commented out');
      expect(call!.start, greaterThan(launch));
      expect(engine, greaterThan(call.start));
    });

    test('Swift flags the same store folder Dart writes to', () {
      final folder = RegExp(r'static let storeFolder = "([^"]+)"')
          .firstMatch(delegate)
          ?.group(1);
      expect(folder, appStoreFolder);
      expect(delegate, contains('.applicationSupportDirectory'));
      expect(
        RegExp(
          r'^\s*values\.isExcludedFromBackup = true',
          multiLine: true,
        ).hasMatch(delegate),
        isTrue,
      );
    });

    test('Swift flags the same older-build items Dart moves', () {
      final list = RegExp(r'static let legacyItems = \[([^\]]*)\]')
          .firstMatch(delegate)
          ?.group(1);
      expect(list, isNotNull);
      final items = RegExp(r'"([^"]+)"')
          .allMatches(list!)
          .map((m) => m.group(1))
          .toList();
      expect(items, [
        AppDatabase.fileName(databaseName),
        ...appStoreFileFolders,
      ]);
    });

    test('Documents is not shared through Finder or the Files app', () {
      final dict = _root('ios/Runner/Info.plist').getElement('dict')!;
      final entries = dict.childElements.toList();
      for (var i = 0; i < entries.length - 1; i++) {
        if (entries[i].name.local != 'key') continue;
        if (const {
          'UIFileSharingEnabled',
          'LSSupportsOpeningDocumentsInPlace',
        }.contains(entries[i].innerText)) {
          expect(
            entries[i + 1].name.local,
            isNot('true'),
            reason: '${entries[i].innerText} would expose the database',
          );
        }
      }
    });
  });
}
