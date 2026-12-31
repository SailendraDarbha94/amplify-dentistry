// A next visit the dentist dictated, in the whole app: the review page
// shows the day, approval opens the booking form with it, and nothing is
// booked until the dentist books there.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/dantai/dantai_providers.dart';
import 'package:ampdent_mobile/features/dantai/dantai_review_next_visit.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../helpers/test_env.dart';
import 'dantai_test_env.dart' show FakeBackend, FakeMicrophone, sentence;

/// 11:17 in the morning of Thursday 31 December 2026, on the phone's clock.
final DateTime _now = DateTime(2026, 12, 31, 11, 17);

/// A week on, at the same time of day, on the booking form's 10-minute grid.
final DateTime _aWeekOn = DateTime(2027, 1, 7, 11, 10);

const _visit = DictatedNextVisit(
  count: 1,
  unit: NextVisitUnit.weeks,
  said: 'review after one week',
  reason: 'suture removal',
);

const _note = {
  'treatmentDone': 'Extraction of 38 under LA, sutures placed',
  'followUp': 'Review after 1 week for suture removal',
};

const _rx = [
  DictatedRxLine(
    drug: 'Ibuprofen',
    strength: '400 mg',
    dose: '1 tablet',
    frequency: '1-0-1',
    durationDays: 3,
  ),
];

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

class _Env {
  _Env(this.app, this.backend, this.microphone);

  final AppTestEnv app;
  final FakeBackend backend;
  final FakeMicrophone microphone;

  /// The pages open in the app, bottom to top, through the app shell.
  List<String> get pages => [
    for (final match in app.router.routerDelegate.currentConfiguration.matches)
      ..._pages(match),
  ];

  static List<String> _pages(RouteMatchBase match) => switch (match) {
    ImperativeRouteMatch() => [match.matches.last.matchedLocation],
    ShellRouteMatch() => [for (final m in match.matches) ..._pages(m)],
    _ => [match.matchedLocation],
  };

  Future<List<Appointment>> booked() => app.repos.appointments.range(
    testClinicId,
    DateTime(2026, 12),
    DateTime(2028),
  );
}

/// The full app with a patient on file, a fake microphone and a backend
/// that answers [draft].
Future<_Env> _open(WidgetTester tester, CaseDraft draft) async {
  final backend = FakeBackend()
    ..heard.add('extraction done review after one week')
    ..drafts.add(DraftResult(draft: draft));
  final microphone = FakeMicrophone();
  final app = await AppTestEnv.open(
    withPatient: true,
    overrides: [
      clockProvider.overrideWithValue(() => _now),
      dantaiBackendProvider.overrideWithValue(backend),
      microphoneProvider.overrideWithValue(microphone),
      dantaiStatusProvider.overrideWith((ref) async => null),
    ],
  );
  addTearDown(app.close);
  await app.pumpApp(tester);
  await app.go(tester, '/patients/$testPatientId');
  return _Env(app, backend, microphone);
}

/// Dictates one sentence from the patient page and opens the review.
Future<void> _dictateAndReview(WidgetTester tester, _Env env) async {
  await _tap(tester, 'qa-dantai');
  await _tap(tester, 'dantai-mic');
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
  await _tap(tester, 'dantai-review');
  expect(env.app.location, '/patients/$testPatientId/dantai/review');
}

Future<void> _see(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

/// Sees the "saved" message out: for its four seconds it lies over the
/// button at the foot of the page that approval opened.
Future<void> _saidSaved(WidgetTester tester) async {
  expect(find.text(DantaiStrings.saved), findsOneWidget);
  await tester.pump(const Duration(seconds: 5));
  await settle(tester);
  expect(find.text(DantaiStrings.saved), findsNothing);
}

/// The reason the booking form opened with (the field is below the fold).
Future<String?> _reasonOnForm(WidgetTester tester) async {
  final field = find.byKey(
    const ValueKey('appointment-reason'),
    skipOffstage: false,
  );
  await tester.ensureVisible(field);
  await tester.pump();
  return tester.widget<TextFormField>(field).initialValue;
}

void main() {
  test('the day is counted from the phone\'s date, at the time it is now', () {
    final offer = NextVisitOffer.of(_visit, now: _now)!;
    expect(offer.startsAt, DateTime(2027, 1, 7, 11, 17));
    final uri = Uri.parse(offer.location('p 1'));
    expect(uri.path, '/schedule/new');
    expect(uri.queryParameters, {
      'patientId': 'p 1',
      'at': '2027-01-07T11:17:00.000',
      'reason': 'suture removal',
    });
    // Late at night the day is still counted from today's date.
    expect(
      NextVisitOffer.of(
        const DictatedNextVisit(count: 1, unit: NextVisitUnit.days),
        now: DateTime(2026, 12, 31, 23, 50),
      )!.startsAt,
      DateTime(2027, 1, 1, 23, 50),
    );
    // No reason said: the form's reason is left for the dentist.
    expect(
      Uri.parse(
        NextVisitOffer.of(
          const DictatedNextVisit(weekday: DateTime.monday),
          now: _now,
        )!.location('p1'),
      ).queryParameters.keys,
      ['patientId', 'at'],
    );
    // Nothing said, or a day that does not exist: no offer.
    expect(NextVisitOffer.of(null, now: _now), isNull);
    // Kept from Monday and approved on Thursday: Monday's week, at the
    // present time of day.
    expect(
      NextVisitOffer.of(
        _visit,
        now: _now,
        dictatedAt: DateTime(2026, 12, 28, 18, 40).toUtc(),
      )!.startsAt,
      DateTime(2027, 1, 4, 11, 17),
    );
    // "Tomorrow" said on Monday has gone by.
    expect(
      NextVisitOffer.of(
        const DictatedNextVisit(count: 1, unit: NextVisitUnit.days),
        now: _now,
        dictatedAt: DateTime(2026, 12, 28, 18, 40).toUtc(),
      ),
      isNull,
    );
    expect(
      NextVisitOffer.of(const DictatedNextVisit(day: 30, month: 2), now: _now),
      isNull,
    );
  });

  testWidgets('approval opens the booking form with the day and the reason; '
      'the dentist books', (tester) async {
    final env = await _open(
      tester,
      const CaseDraft(note: _note, nextVisit: _visit),
    );
    await _dictateAndReview(tester, env);

    await _see(tester, _key('dantai-next-visit'));
    expect(find.text(DantaiStrings.nextVisitSection), findsOneWidget);
    expect(find.text(DantaiStrings.nextVisitHint), findsOneWidget);
    expect(find.text('Thu 7 Jan 2027'), findsOneWidget);
    expect(find.text('You said "review after one week".'), findsOneWidget);
    expect(find.text('For: suture removal'), findsOneWidget);
    expect(find.text(DantaiStrings.approveThenBook), findsOneWidget);
    await _tap(tester, 'dantai-approve');

    // The note is saved; the booking form is open in the review's place,
    // filled in, and nothing is booked.
    expect(env.pages.last, '/schedule/new');
    expect(env.pages, isNot(contains(endsWith('/dantai/review'))));
    expect(await env.booked(), isEmpty);
    expect(find.text('Asha Rao'), findsWidgets);
    expect(find.text(AppFormat.weekdayDate(_aWeekOn)), findsOneWidget);
    expect(find.text(AppFormat.time(_aWeekOn)), findsOneWidget);
    expect(await _reasonOnForm(tester), 'suture removal');

    await _saidSaved(tester);
    await _tap(tester, 'appointment-save');
    await settle(tester, frames: 12);
    final booked = (await env.booked()).single;
    expect(booked.patientId, testPatientId);
    expect(booked.startsAt.toLocal(), _aWeekOn);
    expect(booked.reason, 'suture removal');
    expect(env.pages.last, '/schedule/${booked.id}');
  });

  testWidgets('unticked, approval saves the note and opens no booking form', (
    tester,
  ) async {
    final env = await _open(
      tester,
      const CaseDraft(note: _note, nextVisit: _visit),
    );
    await _dictateAndReview(tester, env);

    await _tap(tester, 'dantai-next-visit');
    expect(find.text(DantaiStrings.approve), findsOneWidget);
    await _tap(tester, 'dantai-approve');

    expect(env.pages, isNot(contains('/schedule/new')));
    expect(find.text(DantaiStrings.saved), findsOneWidget);
    expect(await env.booked(), isEmpty);
  });

  testWidgets('with a prescription, the prescription opens first and the '
      'booking form waits under it', (tester) async {
    final env = await _open(
      tester,
      const CaseDraft(note: _note, prescription: _rx, nextVisit: _visit),
    );
    await _dictateAndReview(tester, env);

    await _see(tester, _key('dantai-next-visit'));
    expect(find.text(DantaiStrings.nextVisitHintAfterRx), findsOneWidget);
    expect(find.text(DantaiStrings.approveThenRx), findsOneWidget);
    await _tap(tester, 'dantai-approve');
    await settle(tester, frames: 12);

    final prescribe = '/patients/$testPatientId/prescriptions/new';
    printOnFailure('pages: ${env.pages}');
    expect(env.pages.last, prescribe);
    expect(env.pages[env.pages.length - 2], '/schedule/new');
    expect(find.textContaining('IBUPROFEN'), findsOneWidget);

    // Issued: the prescription is shown in the form's place.
    await _saidSaved(tester);
    await _tap(tester, 'rx-save');
    await settle(tester, frames: 12);
    final issued = await env.app.repos.prescriptions.prescriptionsForPatient(
      testPatientId,
    );
    expect(issued.single.lines.single.genericName, 'IBUPROFEN');
    expect(
      env.pages.last,
      '/patients/$testPatientId/prescriptions/${issued.single.id}',
    );

    // Back from it, the booking form is there with the day and the reason.
    env.app.router.pop();
    await settle(tester, frames: 12);
    expect(env.pages.last, '/schedule/new');
    expect(find.text(AppFormat.weekdayDate(_aWeekOn)), findsOneWidget);
    expect(await _reasonOnForm(tester), 'suture removal');
    expect(await env.booked(), isEmpty);
  });

  testWidgets('a dictation with no next visit shows no booking section', (
    tester,
  ) async {
    final env = await _open(tester, const CaseDraft(note: _note));
    await _dictateAndReview(tester, env);

    expect(find.text(DantaiStrings.nextVisitSection), findsNothing);
    expect(find.text(DantaiStrings.approve), findsOneWidget);
    await _tap(tester, 'dantai-approve');
    expect(env.pages, isNot(contains('/schedule/new')));
  });
}
