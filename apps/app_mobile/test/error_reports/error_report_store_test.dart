/// The report model and the file reports wait in
/// (`lib/core/error_reports/error_report.dart`, `error_report_store.dart`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:flutter_test/flutter_test.dart';

const ErrorEnvironment _environment = ErrorEnvironment(
  appVersion: '0.1.0',
  platform: 'android',
  osVersion: 'Linux 6.1.0 #1 SMP',
);

const String _stack =
    'PatientFormPage._save (package:ampdent_mobile/features/patients/patient_form_page.dart:187:7)\n'
    '<asynchronous suspension>\n'
    'main (package:ampdent_mobile/main.dart:20:3)';

ErrorReport _report({
  String id = 'eeeeeeee-0000-4000-8000-000000000001',
  String errorType = 'StateError',
  String stack = _stack,
  int count = 1,
  String? code,
  String? library,
  String? tag,
}) => ErrorReport.build(
  id: id,
  kind: ErrorKind.logged,
  errorType: errorType,
  stack: stack,
  firstAt: DateTime.utc(2026, 12, 26, 9),
  lastAt: DateTime.utc(2026, 12, 26, 10),
  count: count,
  code: code,
  library: library,
  tag: tag,
  environment: _environment,
);

void main() {
  group('ErrorReport', () {
    test('build checks every text part', () {
      final report = ErrorReport.build(
        id: 'eeeeeeee-0000-4000-8000-000000000001',
        kind: ErrorKind.uncaught,
        errorType: 'StateError: no file for Asha Rao',
        stack: '$_stack\nAsha Rao was on the screen',
        firstAt: DateTime.utc(2026, 12, 26, 9),
        count: 0,
        code: 'for Asha Rao +919876543210',
        library: 'building Text("Asha Rao")',
        tag: 'patient Asha',
        environment: const ErrorEnvironment(
          appVersion: '0.1.0 Asha',
          platform: 'Asha phone',
          osVersion: 'Linux\n"Asha"',
        ),
      );
      expect(report.errorType, 'Unknown');
      expect(report.stack, _stack);
      expect(report.code, isNull);
      expect(report.library, isNull);
      expect(report.tag, isNull);
      expect(report.count, 1);
      expect(report.appVersion, 'unknown');
      expect(report.platform, 'other');
      expect(report.osVersion, 'Linux');
      expect(jsonEncode(report.toJson()), isNot(contains('Asha')));
    });

    test('goes to JSON and back unchanged', () {
      final report = _report(
        count: 4,
        code: 'SQLITE_CONSTRAINT_UNIQUE patients',
        tag: 'patients',
      );
      final back = ErrorReport.fromJson(
        jsonDecode(jsonEncode(report.toJson())),
      )!;
      expect(back.toJson(), report.toJson());
      expect(back.fingerprint, report.fingerprint);
      expect(back.lastAt, DateTime.utc(2026, 12, 26, 10));
    });

    test('a saved report is checked again when read', () {
      final json = _report().toJson()
        ..['errorType'] = 'Asha Rao: bad'
        ..['stack'] = 'Asha Rao\n$_stack'
        ..['tag'] = 'Asha Rao'
        ..['fingerprint'] = 'whatever Asha';
      final back = ErrorReport.fromJson(json)!;
      expect(jsonEncode(back.toJson()), isNot(contains('Asha')));
      expect(back.stack, _stack);
    });

    test('what is not a report reads as nothing', () {
      expect(ErrorReport.fromJson(null), isNull);
      expect(ErrorReport.fromJson('text'), isNull);
      expect(ErrorReport.fromJson(<String, Object?>{}), isNull);
      expect(
        ErrorReport.fromJson(_report().toJson()..['id'] = 'not an id'),
        isNull,
      );
      expect(
        ErrorReport.fromJson(_report().toJson()..['kind'] = 'note'),
        isNull,
      );
      expect(
        ErrorReport.fromJson(_report().toJson()..['firstAt'] = 'then'),
        isNull,
      );
    });

    test('again raises the count and moves the last time forward only', () {
      final report = _report();
      final later = report.again(DateTime.utc(2026, 12, 27));
      expect(later.count, 2);
      expect(later.lastAt, DateTime.utc(2026, 12, 27));
      expect(later.id, report.id);
      expect(later.again(DateTime.utc(2026, 1, 1)).lastAt, later.lastAt);
    });
  });

  group('FileErrorReportStore', () {
    late Directory scratch;
    late FileErrorReportStore store;

    File file() => File(
      '${scratch.path}/${FileErrorReportStore.folder}/'
      '${FileErrorReportStore.fileName}',
    );

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('ampdent-reports-');
      store = FileErrorReportStore(() async => scratch);
    });

    tearDown(() => scratch.delete(recursive: true));

    test('nothing saved reads as no reports and creates nothing', () async {
      expect(await store.read(), isEmpty);
      expect(scratch.listSync(), isEmpty);
    });

    test('reports are written to diagnostics/ and read back', () async {
      final reports = [
        _report(),
        _report(id: 'eeeeeeee-0000-4000-8000-000000000002', count: 7),
      ];
      await store.write(reports);
      expect(file().existsSync(), isTrue);
      // Only the file itself: the copy it was written through is gone.
      expect(file().parent.listSync(), hasLength(1));
      final back = await store.read();
      expect(
        [for (final r in back) r.toJson()],
        [for (final r in reports) r.toJson()],
      );
    });

    test('writing no reports removes the file', () async {
      await store.write([_report()]);
      await store.write(const []);
      expect(file().existsSync(), isFalse);
    });

    test('a damaged file reads as no reports', () async {
      await file().parent.create(recursive: true);
      await file().writeAsString('{"version": 1, "reports": [{"id": ');
      expect(await store.read(), isEmpty);
      await file().writeAsString('"just text"');
      expect(await store.read(), isEmpty);
    });

    test('entries that are not reports are skipped', () async {
      await file().parent.create(recursive: true);
      await file().writeAsString(
        jsonEncode({
          'version': 1,
          'reports': [
            'text',
            {'id': 'x'},
            _report().toJson(),
          ],
        }),
      );
      expect(await store.read(), hasLength(1));
    });

    test('a folder that cannot be resolved reads as no reports', () async {
      final broken = FileErrorReportStore(
        () => throw const FileSystemException('no store folder'),
      );
      expect(await broken.read(), isEmpty);
    });
  });
}
