/// Guards the error-report rule (README.md, "Error reports"): a report is
/// made of names from the code and of numbers, never of text written at run
/// time, because an error's text can quote a patient. The behaviour is
/// tested in `test/error_reports/`; this file keeps the code in the shape
/// that makes the rule hold: one place builds reports, and nothing in the
/// reporting code reads an error's text.
///
/// The sources are read from disk (`test/helpers/dart_sources.dart`).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../helpers/dart_sources.dart';

void main() {
  final app = dartSources(['lib']);
  final reporting = {
    for (final MapEntry(:key, :value) in app.entries)
      if (key.startsWith('lib/core/error_reports/')) key: value,
  };
  const using = sourcesUsing;

  test('the sources are where the test expects them', () {
    expect(reporting.keys, contains('lib/core/error_reports/error_scrub.dart'));
    expect(
      reporting.keys,
      contains('lib/core/error_reports/error_reporter.dart'),
    );
  });

  test('reports are built in one place, through the checks', () {
    expect(
      using(app, 'ErrorReport.build('),
      unorderedEquals([
        'lib/core/error_reports/error_report.dart',
        'lib/core/error_reports/error_reporter.dart',
      ]),
    );
    // The unchecked constructor is private to the model.
    expect(using(app, 'ErrorReport._('), [
      'lib/core/error_reports/error_report.dart',
    ]);
  });

  test('the reporting code never reads the text of an error', () {
    for (final api in [
      // An exception's own text and what libraries hang on it.
      RegExp(r'\.message\b'),
      RegExp(r'\.details\b'),
      RegExp(r'\.hint\b'),
      RegExp(r'\.explanation\b'),
      // Flutter's description of a framework error.
      'exceptionAsString',
      'informationCollector',
      RegExp(r'\.context\b'),
      RegExp(r'\.summary\b'),
      'toStringDeep',
      'toDiagnosticsNode',
    ]) {
      expect(using(reporting, api), isEmpty, reason: '$api');
    }
  });

  test('an error is turned into text only to read its stack frames', () {
    // `'$stack'` in safeStack is the one interpolation of something caught.
    final interpolations = RegExp(r"'\$(error|exception|e|details)\b");
    expect(using(reporting, interpolations), isEmpty);
    expect(
      using(reporting, RegExp(r'\b(error|exception)\.toString\(')),
      isEmpty,
    );
  });

  test('the server keeps the same line', () {
    final migration = File(
      '../../supabase/migrations/0019_app_error_reports.sql',
    ).readAsStringSync();
    // Every text column of a report has a shape or a list of values.
    for (final column in [
      'kind',
      'error_type',
      'code',
      'library',
      'tag',
      'stack',
      'fingerprint',
      'app_version',
      'platform',
      'os_version',
    ]) {
      expect(
        migration,
        matches(RegExp('\\n  $column +text[^\\n]* check \\(')),
        reason: column,
      );
    }
    // Nobody reads or writes the table through the API.
    expect(
      migration,
      contains(
        'revoke all on table public.app_error_reports from anon, authenticated',
      ),
    );
    expect(migration, isNot(contains('create policy')));
  });
}
