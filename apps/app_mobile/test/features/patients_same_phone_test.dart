import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart' as app;
import 'appointments/appointments_test_env.dart' as appts;

/// Adding a patient whose phone number the clinic already has asks first,
/// in the patient form and in the booking's quick add.
void main() {
  Finder key(String k) => find.byKey(ValueKey(k));

  group('patient form', () {
    late app.AppTestEnv env;

    Future<int> count() => env.repos.patients.count(app.testClinicId);

    Future<void> fill(WidgetTester tester, String phone) async {
      env = await app.AppTestEnv.open(withPatient: true);
      addTearDown(env.close);
      await env.pumpApp(tester);
      await env.go(tester, '/patients/new');
      await tester.enterText(key('patient-first-name'), 'Ravi');
      await tester.enterText(key('patient-phone'), phone);
      await tester.enterText(key('patient-approx-age'), '42');
      await app.settle(tester);
      await tester.tap(key('patient-save'));
      await app.settle(tester, frames: 14);
    }

    testWidgets('opens the file that is already there', (tester) async {
      await fill(tester, '98765 43210');
      expect(key('same-phone-${app.testPatientId}'), findsOneWidget);
      expect(await count(), 1, reason: 'nothing is saved before the answer');
      await tester.tap(key('same-phone-${app.testPatientId}'));
      await app.settle(tester, frames: 12);
      expect(env.location, '/patients/${app.testPatientId}');
      expect(await count(), 1);
    });

    testWidgets('adds someone else on a shared number', (tester) async {
      await fill(tester, '9876543210');
      await tester.tap(key('same-phone-add'));
      await app.settle(tester, frames: 14);
      expect(await count(), 2);
      final ravi = await env.repos.patients.search(app.testClinicId, 'Ravi');
      expect(env.location, '/patients/${ravi.single.id}');
    });

    testWidgets('backing out keeps the form as typed', (tester) async {
      await fill(tester, '9876543210');
      await tester.tapAt(const Offset(180, 20));
      await app.settle(tester, frames: 12);
      expect(key('same-phone-add'), findsNothing);
      expect(env.location, '/patients/new');
      expect(find.text('Ravi'), findsOneWidget);
      expect(await count(), 1);
    });

    testWidgets('a new number is saved without a question', (tester) async {
      await fill(tester, '9123456789');
      expect(key('same-phone-add'), findsNothing);
      expect(await count(), 2);
    });

    testWidgets("a guardian's number finds the ward", (tester) async {
      env = await app.AppTestEnv.open();
      addTearDown(env.close);
      await env.addPatient(
        app
            .testPatient(
              id: 'kid',
              firstName: 'Kiran',
              phone: '+919000011111',
              dateOfBirth: DateTime.utc(2018),
            )
            .copyWith(guardianName: 'Lakshmi', guardianPhone: '+919123456789'),
      );
      await env.pumpApp(tester);
      await env.go(tester, '/patients/new');
      await tester.enterText(key('patient-first-name'), 'Lakshmi');
      await tester.enterText(key('patient-phone'), '9123456789');
      await tester.enterText(key('patient-approx-age'), '38');
      await app.settle(tester);
      await tester.tap(key('patient-save'));
      await app.settle(tester, frames: 14);
      expect(key('same-phone-kid'), findsOneWidget);
    });

    testWidgets('editing a patient never asks', (tester) async {
      env = await app.AppTestEnv.open(withPatient: true);
      addTearDown(env.close);
      await env.addPatient(app.testPatient(id: 'sister', firstName: 'Usha'));
      await env.pumpApp(tester);
      await env.go(tester, '/patients/${app.testPatientId}/edit');
      await app.settle(tester, frames: 8);
      await tester.enterText(key('patient-first-name'), 'Ashaa');
      await tester.tap(key('patient-save'));
      await app.settle(tester, frames: 12);
      expect(key('same-phone-add'), findsNothing);
      final saved = await env.repos.patients.getById(app.testPatientId);
      expect(saved!.firstName, 'Ashaa');
    });
  });

  testWidgets('quick add while booking books for the existing file', (
    tester,
  ) async {
    final env = await appts.ApptTestEnv.open();
    addTearDown(env.close);
    await env.pumpApp(tester);
    await env.go(tester, '/schedule/new?at=2026-10-26T10:00');
    await appts.settle(tester, frames: 8);
    await tester.tap(key('appointment-patient'));
    await appts.settle(tester, frames: 8);
    await tester.tap(key('picker-toggle-quick-add'));
    await appts.settle(tester, frames: 4);
    await tester.enterText(key('picker-quick-name'), 'Asha R');
    await tester.enterText(key('picker-quick-phone'), '9876543210');
    await tester.tap(key('picker-quick-save'));
    await appts.settle(tester, frames: 10);
    await tester.tap(key('same-phone-${appts.testPatientId}'));
    await appts.settle(tester, frames: 12);
    expect(key('picker-quick-save'), findsNothing);
    expect(find.textContaining('Asha Rao'), findsWidgets);
    expect(await env.repos.patients.count(appts.testClinicId), 1);
  });
}
