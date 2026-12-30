// The card of the next patient and the lists around it, on days a clinic
// really has: someone late, someone early, two chairs at work, a child, a
// patient with several allergies.

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/patients/patient_providers.dart'
    show latestMedicalHistoryProvider;
import 'package:ampdent_mobile/features/today/today_appointments.dart'
    show TodayPatients;
import 'package:ampdent_ui/ampdent_ui.dart' show AppTheme;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../export/feature_harness.dart';
import 'today_day.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

String _name(WidgetTester tester) =>
    tester.widget<Text>(_key('today-next-name')).data!;

String _due(WidgetTester tester) =>
    tester.widget<Text>(_key('today-next-due')).data!;

void main() {
  Future<ClinicDay> open({
    ClinicRole role = ClinicRole.ownerDentist,
    DateTime? now,
  }) async {
    final day = await ClinicDay.open(role: role, now: now);
    addTearDown(day.env.close);
    return day;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(_key(key));
    await settle(tester, frames: 12);
  }

  testWidgets(
    'shows who is next, when, why, their warnings and what they owe',
    (tester) async {
      final day = await open(now: at(14, 55));
      final asha = await day.book(
        'Asha Rao',
        at(15),
        reason: 'Scaling and polish',
        allergies: ['Amoxicillin'],
      );
      await day.bill(asha, 2400);
      await day.book('Meera Nair', at(15, 30));
      await day.show(tester);

      expect(_name(tester), 'Asha Rao');
      expect(_due(tester), 'in 5 min');
      expect(find.text('36 y  ·  Scaling and polish'), findsOneWidget);
      expect(find.text('Penicillin allergy'), findsOneWidget);
      expect(find.text('Owes ₹2,400'), findsOneWidget);
      expect(_key('today-no-history'), findsNothing);
      // One chair and one dentist: naming them would say nothing.
      expect(find.textContaining('Chair'), findsNothing);
      expect(_key('today-appointment-p1'), findsNothing);
      expect(find.text('Meera Nair'), findsOneWidget);
    },
  );

  testWidgets('the time to go moves on by itself', (tester) async {
    final day = await open(now: at(14, 55));
    await day.book('Asha Rao', at(15));
    await day.show(tester);
    expect(_due(tester), 'in 5 min');
    day.now = at(14, 56);
    await tester.pump(const Duration(minutes: 1));
    await settle(tester);
    expect(_due(tester), 'in 4 min');
  });

  testWidgets('every allergy on record is shown, not only the two that are '
      'red flags', (tester) async {
    final day = await open();
    await day.book(
      'Asha Rao',
      at(10),
      allergies: ['Amoxicillin', 'Latex', 'Ibuprofen', 'Sulfa allergy'],
      history: (h) => h.copyWith(anticoagulant: 'Warfarin', pregnant: true),
    );
    await day.show(tester);
    for (final warning in const [
      'Anticoagulant',
      'Pregnant',
      'Penicillin allergy',
      'Latex allergy',
      'Ibuprofen allergy',
      'Sulfa allergy',
    ]) {
      expect(find.text(warning), findsOneWidget, reason: warning);
    }
    expect(find.textContaining('Amoxicillin'), findsNothing);
  });

  testWidgets('no history taken is said, so no warning is not read as none', (
    tester,
  ) async {
    final day = await open();
    await day.book('Asha Rao', at(10));
    await day.book('Meera Nair', at(11), history: (h) => h);
    await day.show(tester);
    expect(_key('today-no-history'), findsOneWidget);
    await day.env.repos.appointments.changeStatus(
      testCtx,
      'p0',
      AppointmentStatus.completed,
    );
    await settle(tester, frames: 12);
    expect(_name(tester), 'Meera Nair');
    expect(_key('today-no-history'), findsNothing);
  });

  testWidgets('a history that cannot be read is said, and does not look like '
      'a patient without warnings; the warnings are back once it can', (
    tester,
  ) async {
    final day = await open();
    await day.book('Asha Rao', at(10), allergies: ['Latex']);
    final db = day.env.db;
    final row = await db
        .customSelect('SELECT allergies AS a FROM medical_histories')
        .getSingle();
    await db.customStatement("UPDATE medical_histories SET allergies = 'x'");
    await day.show(tester);
    expect(_key('today-history-unread'), findsOneWidget);
    expect(_key('today-history-loading'), findsNothing);
    expect(_key('today-no-history'), findsNothing);
    // The visit can still be started.
    expect(_key('start-visit-p0').hitTestable(), findsOneWidget);

    // It is read again by itself.
    await db.customStatement('UPDATE medical_histories SET allergies = ?', [
      row.read<String>('a'),
    ]);
    await settle(tester, frames: 80);
    expect(_key('today-history-unread'), findsNothing);
    expect(find.text('Latex allergy'), findsOneWidget);
  });

  testWidgets('while the history is being read the card says that', (
    tester,
  ) async {
    final day = await open();
    await day.book('Asha Rao', at(10), allergies: ['Latex']);
    final reading = StreamController<MedicalHistory?>();
    addTearDown(() => unawaited(reading.close()));
    final container = ProviderContainer(
      parent: day.env.container,
      overrides: [
        latestMedicalHistoryProvider('p0').overrideWith((_) => reading.stream),
      ],
    );
    addTearDown(container.dispose);
    await day.show(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: ListView(children: [TodayPatients(now: day.now)]),
          ),
        ),
      ),
    );
    await settle(tester, frames: 12);
    expect(_key('today-history-loading'), findsOneWidget);
    expect(_key('today-no-history'), findsNothing);
    reading.add(null);
    await settle(tester);
    expect(_key('today-history-loading'), findsNothing);
    expect(_key('today-no-history'), findsOneWidget);
  });

  testWidgets('Arrived marks the patient and starts counting the wait', (
    tester,
  ) async {
    final day = await open(now: at(9, 50));
    final id = await day.book('Asha Rao', at(10));
    await day.show(tester);
    await tap(tester, 'today-arrived-$id');
    expect(await day.statusOf(id), AppointmentStatus.arrived);
    expect(_key('today-arrived-$id'), findsNothing);
    expect(find.text('Arrived'), findsOneWidget);
    expect(_due(tester), 'here now');
    day.now = at(9, 58);
    await tester.pump(const Duration(minutes: 1));
    await settle(tester);
    expect(_due(tester), 'waiting 8 min');
    expect(_key('start-visit-$id'), findsOneWidget);
  });

  testWidgets('two quick taps on Start visit open one visit and one file', (
    tester,
  ) async {
    final day = await open();
    final id = await day.book('Asha Rao', at(10));
    await day.show(tester);
    await tester.tap(_key('start-visit-$id'));
    await tester.tap(_key('start-visit-$id'));
    await settle(tester, frames: 12);
    expect(day.env.location, '/patients/$id');
    final visits = await day.env.db.select(day.env.db.visits).get();
    expect(visits, hasLength(1));
    day.env.router.pop();
    await settle(tester, frames: 12);
    expect(day.env.location, '/today');
    // Back on the page the patient is in the chair, the file a tap away.
    expect(find.text('In the chair'), findsOneWidget);
    await tap(tester, 'today-open-$id');
    expect(day.env.location, '/patients/$id');
  });

  testWidgets('Call opens the phone app on the patient\'s number', (
    tester,
  ) async {
    final day = await open();
    final id = await day.book('Asha Rao', at(10));
    await day.show(tester);
    await tap(tester, 'today-call-$id');
    expect('${day.opened.single}', 'tel:+919876500001');
    day.phoneWorks = false;
    await tap(tester, 'today-call-$id');
    expect(find.text('Could not open the phone app'), findsOneWidget);
  });

  testWidgets('for a child the guardian is called', (tester) async {
    final day = await open();
    final id = await day.book(
      'Anita Rao',
      at(10),
      born: DateTime(2019, 3),
      guardianPhone: '+919876599999',
    );
    await day.show(tester);
    expect(find.text('Minor'), findsOneWidget);
    expect(find.text('Call guardian'), findsOneWidget);
    await tap(tester, 'today-call-$id');
    expect('${day.opened.single}', 'tel:+919876599999');
  });

  testWidgets('a patient who is late gives way to one who is waiting', (
    tester,
  ) async {
    final day = await open(now: at(10, 15));
    await day.book('Asha Rao', at(10));
    await day.book('Meera Nair', at(10, 30), status: AppointmentStatus.arrived);
    await day.show(tester);
    expect(_name(tester), 'Meera Nair');
    expect(
      find.descendant(
        of: _key('today-appointment-p0'),
        matching: find.text('due 15 min ago'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a patient nobody marked is asked about, and opens where '
      'No-show is', (tester) async {
    final day = await open(now: at(15));
    await day.book('Asha Rao', at(10));
    await day.book('Meera Nair', at(15, 30));
    await day.show(tester);
    expect(_name(tester), 'Meera Nair');
    expect(find.text('Did they come?'), findsOneWidget);
    await tap(tester, 'today-appointment-p0');
    expect(day.env.location, '/schedule/p0');
  });

  testWidgets('two chairs at work: both patients are listed with chair and '
      'dentist, and the next is on the card', (tester) async {
    final day = await open(now: at(10, 5));
    await day.member('priya', 'Dr. Priya Sharma', ClinicRole.associateDentist);
    await day.env.repos.clinics.upsertChair(
      testCtx,
      const Chair(id: 'chair-2', clinicId: testClinicId, name: 'Chair 2'),
    );
    await day.book('Asha Rao', at(10), status: AppointmentStatus.inChair);
    await day.book(
      'Meera Nair',
      at(10),
      status: AppointmentStatus.inChair,
      chair: 'chair-2',
      provider: 'priya',
      reason: 'Crown',
    );
    await day.book('Imran Khan', at(10, 30), chair: 'chair-2');
    await day.show(tester);
    expect(_key('today-open-p0'), findsOneWidget);
    expect(_key('today-open-p1'), findsOneWidget);
    expect(find.text('Crown, Chair\u00A02, Dr. Priya Sharma'), findsOneWidget);
    expect(_name(tester), 'Imran Khan');
    expect(
      find.descendant(
        of: _key('today-next-card'),
        matching: find.text('36 y  ·  Check-up  ·  Chair\u00A02'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a long day shows four after the next, the rest on a tap, and '
      'anyone in the waiting room at once', (tester) async {
    final day = await open();
    for (var i = 0; i < 10; i++) {
      await day.book(
        'Patient $i',
        at(10 + i),
        status: i == 8
            ? AppointmentStatus.arrived
            : AppointmentStatus.scheduled,
      );
    }
    await day.show(tester);
    expect(_name(tester), 'Patient 0');
    expect(_key('today-appointment-p4'), findsOneWidget);
    expect(_key('today-appointment-p5'), findsNothing);
    expect(_key('today-appointment-p8'), findsOneWidget);
    await tester.ensureVisible(find.text('Show 4 more'));
    await tester.tap(find.text('Show 4 more'));
    await settle(tester);
    expect(_key('today-appointment-p5'), findsOneWidget);
    expect(_key('today-appointment-p9'), findsOneWidget);
    expect(find.textContaining('more'), findsNothing);
  });

  testWidgets('a day with no bookings offers one', (tester) async {
    final day = await open();
    await day.show(tester);
    expect(_key('today-no-appointments'), findsOneWidget);
    expect(_key('today-next-card'), findsNothing);
    await tester.tap(
      find.descendant(
        of: _key('today-no-appointments'),
        matching: find.byType(FilledButton),
      ),
    );
    await settle(tester, frames: 12);
    expect(day.env.location, '/schedule/new');
  });

  testWidgets('the front desk sees warnings and money, an associate dentist '
      'warnings, the accountant money', (tester) async {
    for (final (role, medical, money) in const [
      (ClinicRole.receptionist, true, true),
      (ClinicRole.associateDentist, true, false),
      (ClinicRole.assistant, true, false),
      (ClinicRole.accountant, false, true),
      (ClinicRole.lab, false, false),
    ]) {
      final day = await open(role: role);
      final id = await day.book('Asha Rao', at(10), allergies: ['Latex']);
      await day.bill(id, 2400);
      await day.show(tester);
      expect(
        find.text('Latex allergy'),
        medical ? findsOneWidget : findsNothing,
        reason: '$role',
      );
      expect(
        _key('today-owes'),
        money ? findsOneWidget : findsNothing,
        reason: '$role',
      );
      await tester.pumpWidget(const SizedBox());
    }
  });
}
