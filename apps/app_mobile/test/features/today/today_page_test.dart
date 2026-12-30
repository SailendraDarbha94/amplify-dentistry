import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/today/today_appointments.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../export/feature_harness.dart';

void main() {
  late FeatureTestEnv env;
  final now = DateTime(2026, 10, 25, 10, 50);
  final today = DateTime(now.year, now.month, now.day);
  final t = DateTime.utc(2026, 10, 1);

  Appointment appointment(
    String id,
    DateTime startsAt,
    AppointmentStatus status,
  ) => Appointment(
    id: id,
    clinicId: testClinicId,
    patientId: testPatientId,
    providerId: testDentistId,
    chairId: 'chair-1',
    startsAt: startsAt.toUtc(),
    endsAt: startsAt.add(const Duration(minutes: 30)).toUtc(),
    status: status,
    reason: 'Check-up',
    createdAt: t,
    updatedAt: t,
  );

  // The number tiles sit below the day's list and the shortcuts.
  Future<void> scrollTo(WidgetTester tester, String key) async {
    await tester.scrollUntilVisible(
      find.byKey(ValueKey(key)),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
  }

  double top(WidgetTester tester, String key) =>
      tester.getTopLeft(find.byKey(ValueKey(key))).dy;

  setUp(() async {
    env = await FeatureTestEnv.open(withPatient: true, clock: () => now);
    final r = env.repos;
    await r.chart.createProcedure(
      testCtx,
      ProcedureRecord(
        id: 'proc-done',
        clinicId: testClinicId,
        patientId: testPatientId,
        catalogItemId: 'cat',
        code: 'RCT-MOL',
        name: 'Root canal (molar)',
        treatmentArea: TreatmentArea.tooth,
        status: ProcedureStatus.completed,
        providerId: testDentistId,
        fee: Money.rupees(5000),
        completedAt: now.toUtc(),
        createdAt: t,
        updatedAt: t,
      ),
    );
    await r.billing.recordPayment(
      testCtx,
      Payment(
        id: 'pay-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        amount: Money.rupees(3000),
        method: PaymentMethod.cash,
        receivedAt: now.toUtc(),
        receivedBy: testDentistId,
        createdAt: t,
      ),
    );
    await r.recalls.upsert(
      testCtx,
      Recall(
        id: 'recall-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        type: RecallType.hygiene,
        dueAt: now.subtract(const Duration(days: 10)).toUtc(),
        estimatedValue: Money.rupees(1500),
        createdAt: t,
        updatedAt: t,
      ),
    );
    await r.treatmentPlans.savePlan(
      testCtx,
      TreatmentPlan(
        id: 'plan-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        title: 'Crown',
        createdBy: testDentistId,
        createdAt: t,
        updatedAt: t,
      ),
      [
        TreatmentPlanLine(
          id: 'line-1',
          planId: 'plan-1',
          clinicId: testClinicId,
          patientId: testPatientId,
          catalogItemId: 'cat',
          code: 'CRN-ZIR',
          name: 'Zirconia crown',
          laymanName: 'Cap',
          treatmentArea: TreatmentArea.tooth,
          unitFee: Money.rupees(8000),
        ),
      ],
    );
    await r.treatmentPlans.acceptPlan(testCtx, 'plan-1', signerName: 'Asha');
    await r.appointments.upsert(
      testCtx,
      appointment(
        'appt-done',
        today.add(const Duration(hours: 9)),
        AppointmentStatus.completed,
      ),
    );
    await r.appointments.upsert(
      testCtx,
      appointment(
        'appt-noshow',
        today.add(const Duration(hours: 10)),
        AppointmentStatus.noShow,
      ),
    );
    await r.appointments.upsert(
      testCtx,
      appointment(
        'appt-next',
        today.add(const Duration(hours: 11)),
        AppointmentStatus.scheduled,
      ),
    );
  });
  tearDown(() => env.close());

  testWidgets('KPI tiles show production, collections, recall, unscheduled '
      'and no-show rate from seeded data', (tester) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    expect(env.location, '/today');
    await scrollTo(tester, 'kpi-noshow');
    expect(find.byKey(const ValueKey('kpi-production')), findsOneWidget);
    expect(
      find.text(Money.rupees(5000).format(showPaise: false)),
      findsOneWidget,
    );
    expect(
      find.text(Money.rupees(3000).format(showPaise: false)),
      findsOneWidget,
    );
    expect(
      find.text(Money.rupees(1500).format(showPaise: false)),
      findsOneWidget,
    );
    expect(
      find.text(Money.rupees(8000).format(showPaise: false)),
      findsOneWidget,
    );
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('the no-show tile reads its rate to a screen reader', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    await scrollTo(tester, 'kpi-noshow');
    expect(
      tester.getSemantics(find.byKey(const ValueKey('kpi-noshow'))).label,
      'No-show rate this month: 50%',
    );
    handle.dispose();
  });

  testWidgets('the production tile opens the list of work completed today', (
    tester,
  ) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    await scrollTo(tester, 'kpi-production');
    await tester.tap(find.byKey(const ValueKey('kpi-production')));
    await settle(tester, frames: 12);
    expect(find.byKey(const ValueKey('completed-today-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('completed-proc-done')), findsOneWidget);
    expect(find.textContaining('Root canal (molar)'), findsOneWidget);
    expect(find.textContaining('Asha'), findsWidgets);
  });

  testWidgets('the unscheduled tile lists accepted plan lines with Book', (
    tester,
  ) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    await scrollTo(tester, 'kpi-unscheduled');
    await tester.tap(find.byKey(const ValueKey('kpi-unscheduled')));
    await settle(tester, frames: 12);
    expect(find.byKey(const ValueKey('unscheduled-sheet')), findsOneWidget);
    expect(find.text('Zirconia crown'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('book-line-1')));
    await settle(tester, frames: 12);
    expect(env.location, '/schedule/new');
    expect(find.byKey(const ValueKey('unscheduled-sheet')), findsNothing);
  });

  testWidgets('the page opens on the day\'s patients: the next one and its '
      'Start visit are on the first screen, above the shortcuts and the '
      'numbers', (tester) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    // On screen before anything is scrolled.
    expect(
      find.byKey(const ValueKey('start-visit-appt-next')).hitTestable(),
      findsOneWidget,
    );
    expect(
      top(tester, 'today-next-card'),
      lessThan(top(tester, 'qa-new-patient')),
    );
    await scrollTo(tester, 'kpi-production');
    expect(top(tester, 'qa-recall'), lessThan(top(tester, 'kpi-production')));
  });

  testWidgets('patients still to be seen are listed above the appointments '
      'that are done for today', (tester) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    // 11:00 scheduled, then the heading, then 09:00 completed and 10:00
    // no-show in time order.
    final heading = top(tester, 'today-done-heading');
    expect(top(tester, 'today-next-card'), lessThan(heading));
    expect(heading, lessThan(top(tester, 'today-appointment-appt-done')));
    expect(
      top(tester, 'today-appointment-appt-done'),
      lessThan(top(tester, 'today-appointment-appt-noshow')),
    );
    expect(find.text('Done for today (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('today-no-one-left')), findsNothing);
  });

  testWidgets('once everyone has been seen the list says so', (tester) async {
    await env.repos.appointments.upsert(
      testCtx,
      appointment(
        'appt-next',
        today.add(const Duration(hours: 11)),
        AppointmentStatus.completed,
      ),
    );
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    expect(find.byKey(const ValueKey('today-no-one-left')), findsOneWidget);
    expect(find.text('Done for today (3)'), findsOneWidget);
    expect(
      top(tester, 'today-no-one-left'),
      lessThan(top(tester, 'today-done-heading')),
    );
  });

  testWidgets('dantAI, new patient and booking stay on screen while the page '
      'scrolls', (tester) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    final dantai = find.byKey(const ValueKey('qa-dantai-home'));
    expect(dantai.hitTestable(), findsOneWidget);
    final before = tester.getTopLeft(dantai);
    await scrollTo(tester, 'kpi-noshow');
    for (final key in const [
      'qa-dantai-home',
      'qa-new-patient',
      'qa-new-appointment',
    ]) {
      expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
    }
    expect(tester.getTopLeft(dantai), before);
    // It ends above the page's last tile, not over it.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
    await settle(tester);
    expect(
      tester.getBottomLeft(find.byKey(const ValueKey('kpi-noshow'))).dy,
      lessThanOrEqualTo(tester.getTopLeft(dantai).dy),
    );
  });

  testWidgets('today list offers Start visit and opens the patient', (
    tester,
  ) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    final button = find.byKey(const ValueKey('start-visit-appt-next'));
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(button, findsOneWidget);
    expect(find.byKey(const ValueKey('start-visit-appt-done')), findsNothing);
    await tester.tap(button);
    await settle(tester, frames: 12);
    final updated = await env.repos.appointments.getById('appt-next');
    expect(updated!.status, AppointmentStatus.inChair);
    final visit = await env.repos.appointments.openVisit(testPatientId);
    expect(visit, isNotNull);
    expect(visit!.appointmentId, 'appt-next');
    expect(env.location, '/patients/$testPatientId');
  });

  test('VisitStarter reuses an open visit', () async {
    final starter = VisitStarter(
      appointments: env.repos.appointments,
      ctx: testCtx,
    );
    final appt = (await env.repos.appointments.getById('appt-next'))!;
    final first = await starter.start(appt);
    final second = await starter.start(appt);
    expect(second.id, first.id);
    expect(canStartVisit(AppointmentStatus.inChair), isFalse);
    expect(canStartVisit(AppointmentStatus.confirmed), isTrue);
  });
}
