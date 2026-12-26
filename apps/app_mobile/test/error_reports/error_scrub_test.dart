/// What an error report may carry (`lib/core/error_reports/error_scrub.dart`):
/// class names, result codes and stack frames, never text written at run
/// time. Each function is given text that quotes a patient and must not let
/// it through.
library;

import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/error_reports/error_scrub.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;

const String _patient = 'Asha Rao';
const String _phone = '+919876543210';

void main() {
  group('safeErrorType', () {
    test('is the class name, never the text', () {
      expect(safeErrorType(StateError('no file for $_patient')), 'StateError');
      expect(
        safeErrorType(const FormatException('bad phone $_phone')),
        'FormatException',
      );
      expect(safeErrorType('thrown text about $_patient'), 'String');
      expect(safeErrorType(null), unknownErrorType);
    });

    test('a name that is not in the shape of a class name is replaced', () {
      expect(safeTypeName('StateError'), 'StateError');
      expect(safeTypeName('_Future<void>'), '_Future<void>');
      expect(safeTypeName('Map<String, Object?>'), 'Map<String, Object?>');
      expect(
        safeTypeName('_Map<String, List<int?>>'),
        '_Map<String, List<int?>>',
      );
      expect(safeTypeName('StateError: $_patient'), unknownErrorType);
      expect(safeTypeName('$_patient "x"'), unknownErrorType);
      // A space only after a comma: two words are a phrase, not a class.
      expect(safeTypeName(_patient), unknownErrorType);
      expect(safeTypeName('no such file'), unknownErrorType);
      expect(safeTypeName(''), unknownErrorType);
      expect(safeTypeName('A' * 81), unknownErrorType);
    });
  });

  group('errorTypeNamedIn', () {
    test('finds the class a log line names', () {
      expect(
        errorTypeNamedIn('sign-in failed: AuthApiException'),
        'AuthApiException',
      );
      expect(
        errorTypeNamedIn('push failed: _ClientSocketException'),
        '_ClientSocketException',
      );
      expect(errorTypeNamedIn('pull failed: StateError'), 'StateError');
      expect(errorTypeNamedIn('link failed: SyncFailure'), 'SyncFailure');
    });

    test('takes nothing else from the line', () {
      expect(errorTypeNamedIn('save failed for $_patient'), isNull);
      expect(errorTypeNamedIn('could not move clinics/x/y.jpg'), isNull);
      expect(errorTypeNamedIn('an error happened'), isNull);
      expect(errorTypeNamedIn('Payment failed'), isNull);
      expect(errorTypeNamedIn(''), isNull);
    });
  });

  group('safeToken and safeLibrary', () {
    test('one short word passes, anything else does not', () {
      expect(safeToken('billing'), 'billing');
      expect(safeToken('recall.launch'), 'recall.launch');
      expect(safeToken('app-store'), 'app-store');
      expect(safeToken('42501'), '42501');
      expect(safeToken('patient $_patient'), isNull);
      expect(safeToken(_phone), isNull);
      expect(safeToken(''), isNull);
      expect(safeToken('a' * 41), isNull);
      expect(safeToken(null), isNull);
    });

    test('a Flutter library name passes, a sentence with data does not', () {
      expect(safeLibrary('widgets library'), 'widgets library');
      expect(safeLibrary('gesture'), 'gesture');
      expect(safeLibrary('building Text("$_patient")'), isNull);
      // Only the names Flutter's own libraries use: a package can write
      // anything there.
      expect(safeLibrary(_patient), isNull);
      expect(safeLibrary('some package'), isNull);
      expect(safeLibrary(null), isNull);
      for (final name in flutterLibraries) {
        expect(safeLibrary(name), name);
      }
    });
  });

  group('safeErrorCode', () {
    test('a storage failure gives the SQLite code and the table', () {
      expect(
        safeErrorCode(
          const RepositoryException(
            kind: RepositoryErrorKind.constraint,
            extendedResultCode: 2067,
            table: 'patients',
            constraint: 'patients.clinic_id, patients.patient_number',
          ),
        ),
        'SQLITE_CONSTRAINT_UNIQUE patients',
      );
      expect(
        safeErrorCode(
          const RepositoryException(
            kind: RepositoryErrorKind.storage,
            extendedResultCode: 13,
          ),
        ),
        'SQLITE_13',
      );
    });

    test('a refused server call gives its code, not its message', () {
      expect(
        safeErrorCode(
          const PostgrestException(
            message: 'new row for $_patient violates row-level security',
            code: '42501',
            details: 'Key (phone)=($_phone)',
          ),
        ),
        '42501',
      );
      expect(
        safeErrorCode(
          const PostgrestException(message: 'x', code: 'has spaces $_phone'),
        ),
        isNull,
      );
      expect(
        safeErrorCode(
          const AuthException(
            'Invalid login for dr@example.com',
            statusCode: '400',
          ),
        ),
        '400',
      );
      expect(
        safeErrorCode(
          const AuthException(
            'x',
            statusCode: '400',
            code: 'invalid_credentials',
          ),
        ),
        'invalid_credentials',
      );
    });

    test('a platform error gives its code, a file error its errno', () {
      expect(
        safeErrorCode(
          PlatformException(code: 'channel-error', message: 'about $_patient'),
        ),
        'channel-error',
      );
      expect(
        safeErrorCode(PlatformException(code: 'could not open $_patient.jpg')),
        isNull,
      );
      expect(
        safeErrorCode(
          const FileSystemException(
            'write failed',
            '/data/clinics/c1/patients/p1/images/a.jpg',
            OSError('No space left on device', 28),
          ),
        ),
        'errno 28',
      );
      expect(safeErrorCode(const FileSystemException('x', '/a/b')), isNull);
    });

    test('any other error has no code', () {
      expect(safeErrorCode(StateError('about $_patient')), isNull);
      expect(safeErrorCode('text'), isNull);
      expect(safeErrorCode(null), isNull);
    });
  });

  group('safeStack', () {
    const runtime =
        '#0      PatientFormPage._save (package:ampdent_mobile/features/patients/patient_form_page.dart:187:7)\n'
        '<asynchronous suspension>\n'
        '#1      _InkResponseState.handleTap (package:flutter/src/material/ink_well.dart:1203:21)\n'
        '#2      new Foo.<anonymous closure> (dart:async/zone.dart:1399:13)\n'
        '#3      List.[]= (dart:core-patch/growable_array.dart:10:3)\n';

    test('keeps runtime frames and gaps, without their numbers', () {
      expect(
        safeStack(StackTrace.fromString(runtime)),
        'PatientFormPage._save (package:ampdent_mobile/features/patients/patient_form_page.dart:187:7)\n'
        '<asynchronous suspension>\n'
        '_InkResponseState.handleTap (package:flutter/src/material/ink_well.dart:1203:21)\n'
        'new Foo.<anonymous closure> (dart:async/zone.dart:1399:13)\n'
        'List.[]= (dart:core-patch/growable_array.dart:10:3)',
      );
    });

    test('drops every line that is not a frame', () {
      final stack = StackTrace.fromString(
        'FormatException: no patient called $_patient ($_phone)\n'
        'When the exception was thrown, this was the stack:\n'
        '$runtime'
        '#4      $_patient (package:x/y.dart:1:1) and more\n'
        '#5      Foo.bar (see $_patient)\n'
        '#6      Foo.bar ("$_patient")\n'
        'package:x/y.dart 12:3  Foo.bar\n'
        '(elided 3 frames from dart:async)\n',
      );
      final safe = safeStack(stack);
      expect(safe, isNot(contains('Asha')));
      expect(safe, isNot(contains('9876543210')));
      expect(safe, isNot(contains('elided')));
      expect(safe.split('\n'), hasLength(5));
    });

    test('a real stack trace of this run survives', () {
      final safe = safeStack(StackTrace.current);
      expect(safe, isNotEmpty);
      expect(safe, contains('error_scrub_test.dart'));
      // The checkout's place on the machine is not reported.
      expect(safe, isNot(contains(Directory.current.parent.parent.path)));
    });

    test('is capped in frames and in length', () {
      final long = StackTrace.fromString(
        [
          for (var i = 0; i < 500; i++)
            '#$i      Foo.bar$i (package:x/${'y' * 100}.dart:$i:1)',
        ].join('\n'),
      );
      final safe = safeStack(long);
      expect(safe.split('\n').length, lessThanOrEqualTo(maxStackFrames));
      expect(safe.length, lessThanOrEqualTo(maxStackLength));
      expect(safe, startsWith('Foo.bar0 ('));
    });

    test('leaves out the reporter and logger frames on top when asked', () {
      final stack = StackTrace.fromString(
        '#0      ErrorReporter.recordLogged (package:ampdent_mobile/core/error_reports/error_reporter.dart:120:5)\n'
        '#1      installLogging.<anonymous closure> (package:ampdent_mobile/core/logging.dart:25:7)\n'
        '#2      Logger._log (package:ampdent_core/src/util/logger.dart:46:5)\n'
        '#3      Logger.error (package:ampdent_core/src/util/logger.dart:37:7)\n'
        '#4      PaymentSheet._save (package:ampdent_mobile/features/billing/payment_sheet.dart:212:9)\n'
        '#5      Logger.error (package:ampdent_core/src/util/logger.dart:37:7)\n',
      );
      final frames = safeStack(stack, dropOwnFrames: true).split('\n');
      expect(frames.first, startsWith('PaymentSheet._save ('));
      // Only the frames on top go; one further down is part of the story.
      expect(frames, hasLength(2));
      expect(safeStack(stack).split('\n'), hasLength(6));
    });

    test('null, empty and unprintable stacks give an empty stack', () {
      expect(safeStack(null), '');
      expect(safeStack(StackTrace.empty), '');
      expect(safeStack(_ThrowingStack()), '');
    });

    test('checkedStack keeps what safeStack wrote and nothing else', () {
      final safe = safeStack(StackTrace.fromString(runtime));
      expect(checkedStack(safe), safe);
      expect(
        checkedStack('$safe\nnote: $_patient\n$_patient (package:x/y.dart:1:1'),
        safe,
      );
      expect(checkedStack('just text about $_patient'), '');
    });
  });

  group('errorFingerprint', () {
    const stack =
        'A.b (package:x/a.dart:10:5)\n'
        '<asynchronous suspension>\n'
        'C.d (package:x/c.dart:20:7)';

    test('is the same for the same error in the same place', () {
      final one = errorFingerprint(
        kind: 'uncaught',
        errorType: 'StateError',
        stack: stack,
      );
      expect(isFingerprint(one), isTrue);
      // A column number is where on the line, not where in the code.
      expect(
        errorFingerprint(
          kind: 'uncaught',
          errorType: 'StateError',
          stack: stack.replaceFirst(':10:5)', ':10:9)'),
        ),
        one,
      );
    });

    test('differs by class, place, kind and tag', () {
      String of({
        String kind = 'uncaught',
        String type = 'StateError',
        String frames = stack,
        String? tag,
      }) => errorFingerprint(
        kind: kind,
        errorType: type,
        stack: frames,
        tag: tag,
      );
      final all = {
        of(),
        of(type: 'ArgumentError'),
        of(frames: stack.replaceFirst(':10:5)', ':11:5)')),
        of(kind: 'logged'),
        of(kind: 'logged', tag: 'billing'),
      };
      expect(all, hasLength(5));
    });
  });

  test('the system and app versions keep their shape', () {
    expect(
      safeOsVersion('Version 18.1 (Build 22B83)'),
      'Version 18.1 (Build 22B83)',
    );
    expect(
      safeOsVersion('Linux 6.1.0-android14 #1 SMP PREEMPT Mon Jan 1 2026'),
      'Linux 6.1.0-android14 #1 SMP PREEMPT Mon Jan 1 2026',
    );
    // Words that are not a system's are dropped, whatever put them there.
    expect(safeOsVersion('Linux 6.1 "quoted"\n$_patient at home'), 'Linux 6.1');
    expect(safeOsVersion('${'9' * 200} 1'), hasLength(120));
    expect(safeOsVersion(''), '');
    expect(safeAppVersion('0.1.0'), '0.1.0');
    expect(safeAppVersion('1.2.0+14'), '1.2.0+14');
    expect(safeAppVersion('0.1.0 for $_patient'), 'unknown');
    expect(isReportId('eeeeeeee-0000-4000-8000-000000000001'), isTrue);
    expect(isReportId('not-an-id'), isFalse);
    expect(isReportId(null), isFalse);
  });
}

class _ThrowingStack implements StackTrace {
  @override
  String toString() => throw StateError('no text');
}
