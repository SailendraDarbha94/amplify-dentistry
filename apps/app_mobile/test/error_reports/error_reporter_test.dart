/// The error reporter (`lib/core/error_reports/error_reporter.dart`): what
/// becomes a report, how many there are, where they wait and when they go.
library;

import 'dart:async';
import 'dart:convert';

import 'package:ampdent_mobile/core/error_reports/error_reporter.dart'
    show expectedOfflineErrors;
import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

const ErrorEnvironment _environment = ErrorEnvironment(
  appVersion: '0.1.0',
  platform: 'android',
  osVersion: 'Linux 6.1.0 #1 SMP',
);

/// What a patient's data looks like in an error's text. No report, stored
/// or sent, may contain any of it.
const String _name = 'Asha Rao';
const String _phone = '+919876543210';
const String _note = 'pain in lower left molar';
const List<String> _secrets = ['Asha', 'Rao', '9876543210', 'molar'];

class _Transport implements ErrorReportTransport {
  bool ready = true;
  bool succeed = true;
  bool throwing = false;
  final List<List<ErrorReport>> batches = [];

  @override
  bool get isReady => ready;

  @override
  Future<bool> send(List<ErrorReport> reports) async {
    batches.add(List.of(reports));
    if (throwing) throw StateError('transport broke');
    return succeed;
  }
}

StackTrace _stackAt(String function, [int line = 10]) => StackTrace.fromString(
  '#0      $function (package:ampdent_mobile/features/x.dart:$line:5)\n'
  '#1      main (package:ampdent_mobile/main.dart:20:3)\n',
);

void main() {
  late DateTime now;
  late int ids;
  late MemoryErrorReportStore store;
  late _Transport transport;

  ErrorReporter reporter({
    bool enabled = true,
    int maxPending = 30,
    int maxNewPerRun = 60,
  }) => ErrorReporter(
    environment: _environment,
    enabled: enabled,
    clock: () => now,
    newId: () =>
        'eeeeeeee-0000-4000-8000-${(ids++).toString().padLeft(12, '0')}',
    maxPending: maxPending,
    maxNewPerRun: maxNewPerRun,
    saveDelay: Duration.zero,
  );

  setUp(() {
    now = DateTime.utc(2026, 12, 26, 9);
    ids = 1;
    store = MemoryErrorReportStore();
    transport = _Transport();
  });

  group('what a report holds', () {
    test('an uncaught error: class, code and frames', () {
      final r = reporter()
        ..recordUncaught(
          const PostgrestException(
            message: 'row of $_name refused',
            code: '42501',
          ),
          _stackAt('PatientRepository.save'),
        );
      final report = r.pending.value.single;
      expect(report.kind, ErrorKind.uncaught);
      expect(report.errorType, 'PostgrestException');
      expect(report.code, '42501');
      expect(report.stack, startsWith('PatientRepository.save ('));
      expect(report.count, 1);
      expect(report.firstAt, now);
      expect(report.appVersion, '0.1.0');
      expect(report.platform, 'android');
      expect(report.osVersion, 'Linux 6.1.0 #1 SMP');
      expect(report.topFrame, contains('features/x.dart:10)'));
    });

    test('a framework error: its library, not its description', () {
      final r = reporter()
        ..recordFlutter(
          FlutterErrorDetails(
            exception: FlutterError('RenderFlex overflowed in Text("$_name")'),
            stack: _stackAt('PatientCard.build'),
            library: 'widgets library',
            context: ErrorDescription('while building Text("$_name")'),
            informationCollector: () => [ErrorDescription('patient $_phone')],
          ),
        );
      final report = r.pending.value.single;
      expect(report.kind, ErrorKind.flutter);
      expect(report.errorType, 'FlutterError');
      expect(report.library, 'widgets library');
      expect(report.stack, startsWith('PatientCard.build ('));
    });

    test('a silent framework error is not reported', () {
      final r = reporter()
        ..recordFlutter(
          FlutterErrorDetails(exception: StateError('x'), silent: true),
        );
      expect(r.pending.value, isEmpty);
    });

    test('a logged error: tag, the class its line names, the given stack', () {
      final r = reporter()
        ..recordLogged(
          tag: 'auth',
          message: 'sign-in failed: AuthApiException',
          stackTrace: _stackAt('SignInForm._submit'),
        );
      final report = r.pending.value.single;
      expect(report.kind, ErrorKind.logged);
      expect(report.tag, 'auth');
      expect(report.errorType, 'AuthApiException');
      expect(report.stack, startsWith('SignInForm._submit ('));
    });

    test('a logged error without a stack shows where it was logged', () {
      final r = reporter()
        ..recordLogged(tag: 'billing', message: 'Payment failed for $_name');
      final report = r.pending.value.single;
      expect(report.errorType, 'LoggedError');
      expect(report.stack, isNotEmpty);
      expect(report.stack.split('\n').first, contains('error_reporter_test'));
    });

    test('a logged error with the error object uses its class', () {
      final r = reporter()
        ..recordLogged(
          tag: 'patients',
          message: 'save failed',
          error: FormatException('bad phone $_phone'),
          stackTrace: _stackAt('PatientFormPage._save'),
        );
      expect(r.pending.value.single.errorType, 'FormatException');
    });

    test('the app saying "no connection" in its log is not an error', () {
      final r = reporter();
      for (final type in expectedOfflineErrors) {
        r.recordLogged(tag: 'cloud', message: 'push failed: $type');
      }
      expect(r.pending.value, isEmpty);
      // The same error caught by nobody is a bug and is reported.
      r.recordUncaught(const _SocketException(), _stackAt('Sync.push'));
      expect(r.pending.value, hasLength(1));
    });

    test('no report holds any text of the error, stored or sent', () async {
      final r = reporter();
      await r.attachStore(store);
      r.connect(transport);
      transport.succeed = false;
      r
        ..recordUncaught(
          FormatException('$_name $_phone: $_note', '$_name,$_phone'),
          StackTrace.fromString(
            'FormatException: $_name $_phone\n'
            '#0      PatientFormPage._save (package:ampdent_mobile/features/patients/patient_form_page.dart:187:7)\n'
            '$_note\n',
          ),
        )
        ..recordUncaught('$_name: $_note', _stackAt('A.b'))
        ..recordUncaught(_NamedForPatient(), _stackAt('A.c'))
        ..recordFlutter(
          FlutterErrorDetails(
            exception: FlutterError.fromParts([
              ErrorSummary('No Material widget found for Text("$_name").'),
              ErrorDescription('The note was: $_note'),
            ]),
            stack: _stackAt('NotePage.build'),
            library: 'building Text("$_name")',
            context: ErrorDescription('while showing $_phone'),
            informationCollector: () => [ErrorHint('patient $_name')],
          ),
        )
        ..recordLogged(
          tag: 'patient $_name',
          message: 'could not save $_name ($_phone): $_note',
          error: StateError('$_name has no guardian'),
        )
        ..recordLogged(
          tag: 'notes',
          message: 'note "$_note" of $_name failed: StateError',
          stackTrace: _stackAt('NoteEditor._save'),
        )
        ..recordUncaught(
          PostgrestException(
            message: 'duplicate key for $_name',
            code: 'for $_name',
            details: _phone,
            hint: _note,
          ),
          _stackAt('Sync.push'),
        );
      await r.settle();

      expect(r.pending.value, hasLength(7));
      expect(store.saved, hasLength(7));
      expect(transport.batches, isNotEmpty);
      final everything = jsonEncode([
        for (final report in [
          ...r.pending.value,
          ...store.saved,
          for (final batch in transport.batches) ...batch,
        ])
          report.toJson(),
      ]);
      for (final secret in _secrets) {
        expect(everything, isNot(contains(secret)), reason: secret);
      }
      // What is left still says what went wrong and where.
      expect(everything, contains('FormatException'));
      expect(everything, contains('patient_form_page.dart:187'));
      expect(everything, contains('NoteEditor._save'));
    });
  });

  group('how many reports', () {
    test('the same error in the same place is one report with a count', () {
      final r = reporter();
      for (var i = 0; i < 500; i++) {
        now = now.add(const Duration(milliseconds: 16));
        r.recordFlutter(
          FlutterErrorDetails(
            exception: StateError('frame $i'),
            stack: _stackAt('Chart.paint'),
          ),
        );
      }
      final report = r.pending.value.single;
      expect(report.count, 500);
      expect(report.firstAt, DateTime.utc(2026, 12, 26, 9, 0, 0, 16));
      expect(report.lastAt, now);
    });

    test('another place or another class is another report', () {
      final r = reporter()
        ..recordUncaught(StateError('x'), _stackAt('A.b', 10))
        ..recordUncaught(StateError('x'), _stackAt('A.b', 11))
        ..recordUncaught(ArgumentError('x'), _stackAt('A.b', 10));
      expect(r.pending.value, hasLength(3));
    });

    test('at most maxPending wait: the one seen longest ago goes', () {
      final r = reporter(maxPending: 3);
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(minutes: 1));
        r.recordUncaught(StateError('x'), _stackAt('A.b', i));
      }
      // The first one happens again, so the second is now the stalest.
      now = now.add(const Duration(minutes: 1));
      r.recordUncaught(StateError('x'), _stackAt('A.b', 0));
      now = now.add(const Duration(minutes: 1));
      r.recordUncaught(StateError('x'), _stackAt('A.b', 9));
      final lines = [for (final report in r.pending.value) report.topFrame];
      expect(lines, hasLength(3));
      expect(lines, isNot(contains(contains('x.dart:1)'))));
      expect(lines, contains(contains('x.dart:0)')));
      expect(lines, contains(contains('x.dart:9)')));
    });

    test('at most maxNewPerRun new reports a launch; repeats still count', () {
      final r = reporter(maxNewPerRun: 2)
        ..recordUncaught(StateError('x'), _stackAt('A.b', 1))
        ..recordUncaught(StateError('x'), _stackAt('A.b', 2))
        ..recordUncaught(StateError('x'), _stackAt('A.b', 3))
        ..recordUncaught(StateError('x'), _stackAt('A.b', 1));
      expect(r.pending.value, hasLength(2));
      expect(r.pending.value.first.count, 2);
    });

    test('a disabled reporter records, stores and sends nothing', () async {
      final r = reporter(enabled: false);
      await r.attachStore(store);
      r
        ..connect(transport)
        ..recordUncaught(StateError('x'), _stackAt('A.b'))
        ..recordLogged(tag: 'x', message: 'failed')
        ..recordFlutter(FlutterErrorDetails(exception: StateError('x')));
      expect(await r.flush(force: true), isFalse);
      await r.settle();
      expect(r.pending.value, isEmpty);
      expect(store.writes, 0);
      expect(transport.batches, isEmpty);
    });
  });

  group('where reports wait', () {
    test('a report is saved at once and survives the launch', () async {
      final first = reporter();
      await first.attachStore(store);
      first.recordUncaught(StateError('x'), _stackAt('A.b'));
      await first.settle();
      expect(store.saved, hasLength(1));

      final second = reporter();
      await second.attachStore(store);
      expect(second.pending.value.single.id, store.saved.single.id);
    });

    test(
      'an error before the store folder is known is kept and saved',
      () async {
        final r = reporter()..recordUncaught(StateError('x'), _stackAt('A.b'));
        expect(store.saved, isEmpty);
        await r.attachStore(store);
        expect(store.saved, hasLength(1));
      },
    );

    test('the same error from an earlier launch is not doubled', () async {
      final first = reporter();
      await first.attachStore(store);
      first.recordUncaught(StateError('x'), _stackAt('A.b'));
      await first.settle();

      final second = reporter()
        ..recordUncaught(StateError('x'), _stackAt('A.b'));
      await second.attachStore(store);
      expect(second.pending.value, hasLength(1));
      second.recordUncaught(StateError('x'), _stackAt('A.b'));
      await second.settle();
      expect(store.saved.single.count, 2);
    });

    test('a report not sent for 30 days is dropped', () async {
      final first = reporter();
      await first.attachStore(store);
      first.recordUncaught(StateError('x'), _stackAt('A.b', 1));
      now = now.add(const Duration(days: 20));
      first.recordUncaught(StateError('x'), _stackAt('A.b', 2));
      await first.settle();

      now = now.add(const Duration(days: 11));
      final second = reporter();
      await second.attachStore(store);
      expect(second.pending.value.single.topFrame, contains('x.dart:2)'));
      expect(store.saved, hasLength(1));
    });

    test('a store that cannot be read or written never throws', () async {
      final r = reporter();
      await r.attachStore(_BrokenStore());
      r.recordUncaught(StateError('x'), _stackAt('A.b'));
      await r.settle();
      expect(r.pending.value, hasLength(1));
    });
  });

  group('when reports go', () {
    test('a new report is sent at once and then forgotten', () async {
      final r = reporter();
      await r.attachStore(store);
      r
        ..connect(transport)
        ..recordUncaught(StateError('x'), _stackAt('A.b'));
      await r.settle();
      expect(transport.batches.single.single.errorType, 'StateError');
      expect(r.pending.value, isEmpty);
      expect(store.saved, isEmpty);
    });

    test('nothing is sent while nobody is signed in; it goes later', () async {
      final r = reporter();
      await r.attachStore(store);
      transport.ready = false;
      r
        ..connect(transport)
        ..recordUncaught(StateError('x'), _stackAt('A.b'));
      await r.settle();
      expect(transport.batches, isEmpty);
      expect(store.saved, hasLength(1));

      transport.ready = true;
      expect(await r.flush(force: true), isTrue);
      expect(transport.batches, hasLength(1));
      await r.settle();
      expect(store.saved, isEmpty);
    });

    test('a failed send keeps the reports and waits before the next', () async {
      final r = reporter();
      await r.attachStore(store);
      await r.settle();
      transport.succeed = false;
      r
        ..connect(transport)
        ..recordUncaught(StateError('x'), _stackAt('A.b', 1));
      await r.settle();
      expect(transport.batches, hasLength(1));
      expect(r.pending.value, hasLength(1));

      // Another error a minute later does not hammer a server that is down.
      now = now.add(const Duration(minutes: 1));
      r.recordUncaught(StateError('x'), _stackAt('A.b', 2));
      await r.settle();
      expect(transport.batches, hasLength(1));
      expect(await r.flush(), isFalse);

      // Coming back to the app tries regardless; so does waiting it out.
      transport.succeed = true;
      expect(await r.flush(force: true), isTrue);
      expect(transport.batches.last, hasLength(2));
      expect(r.pending.value, isEmpty);

      transport.succeed = false;
      r.recordUncaught(StateError('x'), _stackAt('A.b', 3));
      await r.settle();
      transport.succeed = true;
      now = now.add(const Duration(minutes: 11));
      expect(await r.flush(), isTrue);
    });

    test('a transport that throws counts as a failed send', () async {
      final r = reporter();
      transport.throwing = true;
      r
        ..connect(transport)
        ..recordUncaught(StateError('x'), _stackAt('A.b'));
      await r.settle();
      expect(r.pending.value, hasLength(1));
    });

    test('an error during a send goes in a send of its own', () async {
      final r = reporter();
      await r.attachStore(store);
      final slow = _SlowTransport();
      r
        ..connect(slow)
        ..recordUncaught(StateError('x'), _stackAt('A.b', 1));
      await slow.started.future;
      r.recordUncaught(StateError('x'), _stackAt('A.b', 2));
      expect(r.pending.value, hasLength(2));
      slow.finish.complete(true);
      await r.settle();
      expect(slow.batches, hasLength(2));
      expect(slow.batches[0].single.topFrame, contains('x.dart:1)'));
      expect(slow.batches[1].single.topFrame, contains('x.dart:2)'));
      expect(r.pending.value, isEmpty);
      expect(store.saved, isEmpty);
    });

    test('with nothing waiting a flush is done without a request', () async {
      final r = reporter()..connect(transport);
      expect(await r.flush(force: true), isTrue);
      expect(transport.batches, isEmpty);
    });
  });
}

class _SocketException implements Exception {
  const _SocketException();
}

/// A class whose text names a patient: only its class name may be reported.
class _NamedForPatient implements Exception {
  @override
  String toString() => 'no file for $_name';
}

class _BrokenStore implements ErrorReportStore {
  @override
  Future<List<ErrorReport>> read() => throw StateError('unreadable');

  @override
  Future<void> write(List<ErrorReport> reports) =>
      throw StateError('read-only');
}

class _SlowTransport implements ErrorReportTransport {
  final started = Completer<void>();
  final finish = Completer<bool>();
  final List<List<ErrorReport>> batches = [];

  @override
  bool get isReady => true;

  /// The first send waits for [finish]; later ones succeed at once.
  @override
  Future<bool> send(List<ErrorReport> reports) async {
    batches.add(List.of(reports));
    if (batches.length > 1) return true;
    started.complete();
    return finish.future;
  }
}
