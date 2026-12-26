/// Sending reports to the Supabase project
/// (`lib/core/error_reports/error_report_transport.dart`), and the handlers
/// that feed the reporter (`error_reporting.dart`, `core/logging.dart`).
library;

import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:ampdent_mobile/core/logging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../cloud/fake_supabase.dart';

const ErrorEnvironment _environment = ErrorEnvironment(
  appVersion: '0.1.0',
  platform: 'android',
  osVersion: 'Linux 6.1.0 #1 SMP',
);

ErrorReport _report() => ErrorReport.build(
  id: 'eeeeeeee-0000-4000-8000-000000000001',
  kind: ErrorKind.uncaught,
  errorType: 'StateError',
  stack: 'A.b (package:ampdent_mobile/features/x.dart:10:5)',
  firstAt: DateTime.utc(2026, 12, 26, 9),
  environment: _environment,
);

class _Transport implements ErrorReportTransport {
  final List<List<ErrorReport>> batches = [];

  @override
  bool get isReady => true;

  @override
  Future<bool> send(List<ErrorReport> reports) async {
    batches.add(List.of(reports));
    return true;
  }
}

Future<void> _signIn(SupabaseClient client, FakeSupabase server) => client.auth
    .signInWithPassword(email: server.email, password: server.password);

void main() {
  group('SupabaseErrorReportTransport', () {
    late FakeSupabase server;

    setUp(() => server = FakeSupabase());

    test('sends nothing while nobody is signed in', () async {
      final client = server.client();
      addTearDown(client.dispose);
      final transport = SupabaseErrorReportTransport(client);
      expect(transport.isReady, isFalse);
      expect(await transport.send([_report()]), isFalse);
      expect(server.calls, isEmpty);
    });

    test('signed in, it calls report_app_errors with the reports', () async {
      final client = server.client();
      addTearDown(client.dispose);
      await _signIn(client, server);
      final transport = SupabaseErrorReportTransport(client);
      expect(transport.isReady, isTrue);
      expect(await transport.send([_report()]), isTrue);

      final call = server.callsTo('rpc/report_app_errors').single;
      expect(call.method, 'POST');
      expect(call.userId, server.userId);
      final body = call.body! as Map;
      expect(body.keys, ['p_reports']);
      expect(body['p_reports'], [_report().toJson()]);
      expect(server.rows('app_error_reports').single['user_id'], server.userId);

      // The same batch again is stored once.
      expect(await transport.send([_report()]), isTrue);
      expect(server.rows('app_error_reports'), hasLength(1));
    });

    test(
      'a server that refuses or lacks the function is a failed send',
      () async {
        final client = server.client();
        addTearDown(client.dispose);
        await _signIn(client, server);
        final transport = SupabaseErrorReportTransport(client);
        for (final status in [404, 401, 500]) {
          server.failAllWith = status;
          expect(await transport.send([_report()]), isFalse, reason: '$status');
        }
      },
    );
  });

  group('the handlers', () {
    late FlutterExceptionHandler? flutterBefore;
    late bool Function(Object, StackTrace)? platformBefore;

    setUp(() {
      flutterBefore = FlutterError.onError;
      platformBefore = PlatformDispatcher.instance.onError;
    });

    tearDown(() {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
      Logger.install((level, tag, message, {error, stackTrace}) {});
      Logger.minimumLevel = LogLevel.debug;
    });

    testWidgets('framework and uncaught errors reach the reporter, and the '
        'handlers that were there still run', (tester) async {
      final seenBefore = <Object>[];
      FlutterError.onError = (details) => seenBefore.add(details.exception);
      PlatformDispatcher.instance.onError = (error, stack) {
        seenBefore.add(error);
        return true;
      };
      final reporter = ErrorReporter(environment: _environment);
      addTearDown(reporter.dispose);
      expect(installErrorReporting(reporter: reporter), same(reporter));

      final stack = StackTrace.fromString(
        '#0      A.b (package:ampdent_mobile/features/x.dart:10:5)\n',
      );
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: StateError('Asha Rao'),
          stack: stack,
          library: 'widgets library',
        ),
      );
      final handled = PlatformDispatcher.instance.onError!(
        ArgumentError('Asha Rao'),
        stack,
      );

      expect(handled, isTrue);
      expect(seenBefore, hasLength(2));
      final reports = reporter.pending.value;
      expect(
        [for (final r in reports) r.kind],
        [ErrorKind.flutter, ErrorKind.uncaught],
      );
      expect(
        [for (final r in reports) r.errorType],
        ['StateError', 'ArgumentError'],
      );
      expect(
        jsonEncode([for (final r in reports) r.toJson()]),
        isNot(contains('Asha')),
      );
    });

    test('with no handler before, an uncaught error is left to the engine', () {
      PlatformDispatcher.instance.onError = null;
      final reporter = ErrorReporter(environment: _environment);
      addTearDown(reporter.dispose);
      installErrorReporting(reporter: reporter);
      expect(
        PlatformDispatcher.instance.onError!(StateError('x'), StackTrace.empty),
        isFalse,
      );
      expect(reporter.pending.value, hasLength(1));
    });

    test('only error lines of the log reach the reporter', () {
      final reporter = ErrorReporter(environment: _environment);
      addTearDown(reporter.dispose);
      final printed = <String>[];
      final printBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add('$message');
      addTearDown(() => debugPrint = printBefore);

      installLogging(onError: reporter.recordLogged);
      const Logger('billing')
        ..debug('opened')
        ..info('saved')
        ..warning('slow', error: StateError('x'))
        ..error('Payment failed: StateError');

      final report = reporter.pending.value.single;
      expect(report.kind, ErrorKind.logged);
      expect(report.tag, 'billing');
      expect(report.errorType, 'StateError');
      // The log call itself, not the logger, is where it happened.
      expect(
        report.stack.split('\n').first,
        contains('error_report_transport_test'),
      );
      // The console still gets every line.
      expect(printed.where((line) => line.contains('billing')), hasLength(4));
    });

    test('a transport connected through the client sends on sign-in', () async {
      final server = FakeSupabase();
      final client = server.client();
      addTearDown(client.dispose);
      final reporter = ErrorReporter(environment: _environment)
        ..recordUncaught(StateError('x'), StackTrace.current);
      addTearDown(reporter.dispose);

      final subscription = sendErrorReportsThrough(reporter, client);
      addTearDown(subscription.cancel);
      await reporter.settle();
      expect(server.callsTo('rpc/report_app_errors'), isEmpty);
      expect(reporter.pending.value, hasLength(1));

      await _signIn(client, server);
      await pumpEventQueue();
      await reporter.settle();
      expect(server.callsTo('rpc/report_app_errors'), hasLength(1));
      expect(reporter.pending.value, isEmpty);
    });

    test('a reporter can be swapped to another transport', () async {
      final reporter = ErrorReporter(environment: _environment);
      addTearDown(reporter.dispose);
      final transport = _Transport();
      reporter
        ..connect(transport)
        ..recordUncaught(StateError('x'), StackTrace.current);
      await reporter.settle();
      expect(transport.batches, hasLength(1));
    });
  });
}
