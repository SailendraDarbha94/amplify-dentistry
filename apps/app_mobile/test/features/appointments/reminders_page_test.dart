import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/appointments/appointment_messaging.dart';
import 'package:ampdent_mobile/features/appointments/messaging_blocked.dart';
import 'package:ampdent_mobile/features/appointments/reminders_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'appointments_test_env.dart';

/// The reminders page: tomorrow's (or today's) live bookings in time order,
/// one tap per message, with the text that fits the day.
void main() {
  final now = DateTime(2026, 10, 31, 11);
  final tomorrow = DateTime(2026, 11, 1);
  late ApptTestEnv env;

  Future<void> open(WidgetTester tester) async {
    env = await ApptTestEnv.open(now: now);
    addTearDown(env.close);
  }

  Future<void> book(
    String id,
    DateTime at, {
    String patientId = testPatientId,
    AppointmentStatus status = AppointmentStatus.scheduled,
  }) => env.repos.appointments.upsert(
    testCtx,
    testAppointment(at, id: id, patientId: patientId).copyWith(status: status),
  );

  Future<void> show(WidgetTester tester) async {
    await env.pumpApp(tester);
    await env.go(tester, '/schedule/reminders');
    await settle(tester, frames: 8);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tapKey(tester, key);
    await settle(tester, frames: 12);
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  test('only live bookings still ahead, in time order', () {
    Appointment at(String id, int hour, AppointmentStatus status) =>
        testAppointment(
          DateTime(2026, 10, 31, hour),
          id: id,
        ).copyWith(status: status);
    final list = remindable([
      at('late', 16, AppointmentStatus.scheduled),
      at('gone', 10, AppointmentStatus.scheduled),
      at('off', 15, AppointmentStatus.cancelled),
      at('here', 12, AppointmentStatus.arrived),
      at('sure', 13, AppointmentStatus.confirmed),
    ], now);
    expect(list.map((a) => a.id), ['sure', 'late']);
  });

  test('tomorrow is the next calendar day, over a month end too', () {
    expect(ReminderDay.tomorrow.dayFrom(now), tomorrow);
    expect(ReminderDay.today.dayFrom(now), DateTime(2026, 10, 31));
  });

  testWidgets('one tap sends, stamps and counts down', (tester) async {
    await open(tester);
    await env.addPatient(testPatient(id: 'patient-2', firstName: 'Vikram'));
    for (final id in [testPatientId, 'patient-2']) {
      await env.repos.consents.recordDataConsent(testCtx, reminderConsent(id));
    }
    await book('b', tomorrow.add(const Duration(hours: 15)));
    await book(
      'a',
      tomorrow.add(const Duration(hours: 10)),
      patientId: 'patient-2',
    );
    await book('later', tomorrow.add(const Duration(days: 1, hours: 9)));
    await show(tester);

    expect(find.text('2 of 2 still to remind'), findsOneWidget);
    expect(key('reminder-later'), findsNothing);
    expect(
      tester.getTopLeft(key('reminder-a')).dy,
      lessThan(tester.getTopLeft(key('reminder-b')).dy),
    );

    await tap(tester, 'reminder-send-b');
    expect(env.launched.single.host, 'wa.me');
    expect(
      env.launched.single.queryParameters['text'],
      allOf(contains('tomorrow'), contains('3:00')),
    );
    final sent = (await env.repos.appointments.getById('b'))!;
    expect(sent.reminder24hSentAt, now.toUtc());
    expect(sent.reminderMorningSentAt, isNull);
    final log = (await env.repos.messages.forPatient(testPatientId)).single;
    expect(log.templateCode, 'APPT_REMINDER_24H');
    expect(log.status, MessageStatus.sent);
    expect(find.text('1 of 2 still to remind'), findsOneWidget);
    expect(key('reminder-resend-b'), findsOneWidget);

    await tap(tester, 'reminder-confirm-b');
    expect(
      (await env.repos.appointments.getById('b'))!.status,
      AppointmentStatus.confirmed,
    );
    expect(key('reminder-confirm-b'), findsNothing);
    expect(env.launched, hasLength(1), reason: 'confirming sends nothing');
  });

  testWidgets('today uses the text for the day itself', (tester) async {
    await open(tester);
    await env.repos.consents.recordDataConsent(
      testCtx,
      reminderConsent(testPatientId),
    );
    await book('noon', DateTime(2026, 10, 31, 12));
    await book('past', DateTime(2026, 10, 31, 9));
    await show(tester);
    expect(key('reminders-empty'), findsOneWidget);

    await tester.tap(find.text('Today'));
    await settle(tester, frames: 10);
    expect(key('reminder-past'), findsNothing);
    await tap(tester, 'reminder-send-noon');
    final text = env.launched.single.queryParameters['text']!;
    expect(text, contains('today'));
    expect(text, isNot(contains('tomorrow')));
    final sent = (await env.repos.appointments.getById('noon'))!;
    expect(sent.reminderMorningSentAt, now.toUtc());
    expect(sent.reminder24hSentAt, isNull);
  });

  Future<List<DataConsent>> consents([String id = testPatientId]) =>
      env.repos.consents.dataConsentsForPatient(id);

  testWidgets('no consent: the row says why, asks, and only a yes opens the '
      'reminder', (tester) async {
    await open(tester);
    await book('a', tomorrow.add(const Duration(hours: 10)));
    await show(tester);
    expect(key('reminder-send-a'), findsNothing);
    expect(
      find.text(sendDenialMessage('transactional_consent_missing')),
      findsOneWidget,
    );

    // "Not now" is not a no: nothing is recorded, the question stays.
    await tap(tester, 'reminder-consent-ask-$testPatientId');
    expect(
      find.text(ReminderConsentStrings.question('Asha Rao', minor: false)),
      findsOneWidget,
    );
    await tester.tap(find.text(ReminderConsentStrings.notNow));
    await settle(tester, frames: 12);
    expect(await consents(), isEmpty);
    expect(key('reminder-send-a'), findsNothing);

    await tap(tester, 'reminder-consent-ask-$testPatientId');
    await tester.tap(find.text(ReminderConsentStrings.yes));
    await settle(tester, frames: 12);
    final row = (await consents()).single;
    expect(row.purpose, DataPurpose.appointmentReminders);
    expect(row.isActive, isTrue);
    expect(row.grantedAt, now.toUtc());
    expect(env.launched, isEmpty, reason: 'a yes sends nothing by itself');

    expect(key('reminder-blocked-a'), findsNothing);
    await tap(tester, 'reminder-send-a');
    expect(env.launched.single.host, 'wa.me');
  });

  testWidgets('someone who said no is not asked again from the list', (
    tester,
  ) async {
    await open(tester);
    await env.repos.consents.recordDataConsent(
      testCtx,
      reminderConsent(testPatientId, granted: false),
    );
    await book('a', tomorrow.add(const Duration(hours: 10)));
    await show(tester);
    expect(key('reminder-consent-ask-$testPatientId'), findsNothing);
    expect(key('reminder-fix-patient-$testPatientId'), findsOneWidget);
    expect(key('reminder-send-a'), findsNothing);
  });

  testWidgets('a child\'s guardian is asked, not the child', (tester) async {
    await open(tester);
    await env.addPatient(
      testPatient(
        id: 'child',
        firstName: 'Kiran',
        dateOfBirth: DateTime.utc(2018, 5, 20),
      ).copyWith(
        guardianName: 'Lakshmi',
        guardianRelation: 'Mother',
        guardianPhone: '+919123456789',
      ),
    );
    await book(
      'a',
      tomorrow.add(const Duration(hours: 10)),
      patientId: 'child',
    );
    await show(tester);
    await tap(tester, 'reminder-consent-ask-child');
    expect(find.textContaining("Kiran Rao's guardian"), findsOneWidget);
    await tester.tap(find.text(ReminderConsentStrings.yes));
    await settle(tester, frames: 12);
    await tap(tester, 'reminder-send-a');
    expect(env.launched.single.path, '/919123456789');
  });

  testWidgets('the schedule shows how many are left and opens the page', (
    tester,
  ) async {
    await open(tester);
    await book('a', tomorrow.add(const Duration(hours: 10)));
    await book(
      'off',
      tomorrow.add(const Duration(hours: 11)),
      status: AppointmentStatus.cancelled,
    );
    await env.pumpApp(tester);
    await settle(tester, frames: 8);
    final button = key('schedule-reminders');
    expect(
      find.descendant(of: button, matching: find.text('1')),
      findsOneWidget,
    );
    await tester.tap(button);
    await settle(tester, frames: 8);
    expect(env.location, '/schedule/reminders');
  });
}
