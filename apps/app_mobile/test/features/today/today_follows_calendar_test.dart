// The Today page's data stays in memory for as long as the app does, which
// on a phone is days. Whatever on it depends on the date has to move on when
// the calendar does, not stay on the day the app was opened.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/local_day.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:ampdent_mobile/features/today/today_providers.dart';
import 'package:ampdent_mobile/features/today/today_sheets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

void main() {
  final t = DateTime.utc(2026, 10, 1);

  ProcedureRecord done(String id, DateTime at, int rupees) => ProcedureRecord(
    id: id,
    clinicId: testClinicId,
    patientId: testPatientId,
    catalogItemId: 'cat',
    code: 'FIL-COMP',
    name: 'Filling',
    treatmentArea: TreatmentArea.tooth,
    status: ProcedureStatus.completed,
    providerId: testDentistId,
    fee: Money.rupees(rupees),
    completedAt: at.toUtc(),
    createdAt: t,
    updatedAt: t,
  );

  Appointment booked(String id, DateTime at) => Appointment(
    id: id,
    clinicId: testClinicId,
    patientId: testPatientId,
    providerId: testDentistId,
    chairId: 'chair-1',
    startsAt: at.toUtc(),
    endsAt: at.add(const Duration(minutes: 30)).toUtc(),
    status: AppointmentStatus.scheduled,
    reason: 'Check-up',
    createdAt: t,
    updatedAt: t,
  );

  Payment paid(String id, DateTime at, int rupees) => Payment(
    id: id,
    clinicId: testClinicId,
    patientId: testPatientId,
    amount: Money.rupees(rupees),
    method: PaymentMethod.cash,
    receivedAt: at.toUtc(),
    receivedBy: testDentistId,
    createdAt: t,
  );

  group('with the app left open', () {
    late FeatureTestEnv env;
    late ProviderContainer container;
    late DateTime now;

    /// Lets the database's streams deliver and the providers recompute.
    Future<void> settled() async {
      for (var i = 0; i < 5; i++) {
        await pumpEventQueue();
      }
    }

    /// What the watcher does at midnight and when the app comes back to the
    /// front.
    Future<void> clockMovesTo(DateTime to) async {
      now = to;
      container.read(localDayProvider.notifier).check();
      await settled();
    }

    setUp(() async {
      env = await FeatureTestEnv.open(withPatient: true);
      now = DateTime(2026, 10, 25, 17);
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(env.db),
          initialSessionProvider.overrideWithValue(
            const AppSession(
              deviceId: testDeviceId,
              clinicId: testClinicId,
              memberId: testDentistId,
            ),
          ),
          clockProvider.overrideWithValue(() => now),
        ],
      );
      // The page is on screen: its data is being watched.
      container
        ..listen(todayKpisProvider, (_, _) {})
        ..listen(completedTodayProvider, (_, _) {})
        ..listen(todaysAppointmentsProvider, (_, _) {});
    });

    tearDown(() async {
      container.dispose();
      await env.close();
    });

    List<String> listed() => [
      ...?container.read(todaysAppointmentsProvider).value?.map((a) => a.id),
    ];

    test('the appointment list shows the new day\'s patients', () async {
      final r = env.repos.appointments;
      await r.upsert(testCtx, booked('sunday', DateTime(2026, 10, 25, 18)));
      await r.upsert(testCtx, booked('monday', DateTime(2026, 10, 26, 11)));
      await settled();
      expect(listed(), ['sunday']);

      await clockMovesTo(DateTime(2026, 10, 26, 9));
      expect(listed(), ['monday']);
    });

    test('today\'s production counts the new day\'s work', () async {
      final chart = env.repos.chart;
      await chart.createProcedure(testCtx, done('sunday', now, 5000));
      await settled();
      expect(
        container.read(todayKpisProvider)!.productionToday,
        const Money.rupees(5000),
      );
      expect(container.read(completedTodayProvider).single.id, 'sunday');

      await clockMovesTo(DateTime(2026, 10, 26, 10));
      expect(
        container.read(todayKpisProvider)!.productionToday,
        const Money.zero(),
      );
      await chart.createProcedure(testCtx, done('monday', now, 700));
      await settled();
      expect(
        container.read(todayKpisProvider)!.productionToday,
        const Money.rupees(700),
      );
      expect(container.read(completedTodayProvider).single.id, 'monday');
    });

    test('this month\'s collections start again with the month', () async {
      final billing = env.repos.billing;
      await billing.recordPayment(testCtx, paid('october', now, 3000));
      await settled();
      expect(
        container.read(todayKpisProvider)!.collectionsThisMonth,
        const Money.rupees(3000),
      );

      await clockMovesTo(DateTime(2026, 11, 1, 10));
      expect(
        container.read(todayKpisProvider)!.collectionsThisMonth,
        const Money.zero(),
      );
      await billing.recordPayment(testCtx, paid('november', now, 900));
      await settled();
      expect(
        container.read(todayKpisProvider)!.collectionsThisMonth,
        const Money.rupees(900),
      );
    });

    test(
      'a recall that falls due overnight is counted in the morning',
      () async {
        await env.repos.recalls.upsert(
          testCtx,
          Recall(
            id: 'due-monday',
            clinicId: testClinicId,
            patientId: testPatientId,
            type: RecallType.hygiene,
            dueAt: DateTime(2026, 10, 26).toUtc(),
            estimatedValue: const Money.rupees(1500),
            createdAt: t,
            updatedAt: t,
          ),
        );
        await settled();
        expect(
          container.read(todayKpisProvider)!.overdueRecallValue,
          const Money.zero(),
        );

        await clockMovesTo(DateTime(2026, 10, 26, 9));
        expect(
          container.read(todayKpisProvider)!.overdueRecallValue,
          const Money.rupees(1500),
        );
      },
    );

    test('the same day is not read again', () async {
      await settled();
      var reads = 0;
      container.listen(todaysAppointmentsProvider, (_, _) => reads++);
      await clockMovesTo(DateTime(2026, 10, 25, 23, 59));
      expect(reads, 0);
      expect(container.read(localDayProvider), DateTime(2026, 10, 25));
    });
  });

  testWidgets('the watcher looks at the clock every minute and when the app '
      'comes back to the front', (tester) async {
    var now = DateTime(2026, 10, 25, 23, 59, 30);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clockProvider.overrideWithValue(() => now)],
        child: LocalDayWatcher(
          child: Consumer(
            builder: (context, ref, _) => Text(
              '${ref.watch(localDayProvider).day}',
              textDirection: TextDirection.ltr,
            ),
          ),
        ),
      ),
    );
    expect(find.text('25'), findsOneWidget);

    // Midnight passes with the app in front.
    now = DateTime(2026, 10, 26, 0, 0, 30);
    await tester.pump(localDayCheckInterval);
    await tester.pump();
    expect(find.text('26'), findsOneWidget);

    // The phone sleeps over the next midnight, where no timer runs, and is
    // picked up in the morning.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    now = DateTime(2026, 10, 27, 9);
    await tester.pump();
    expect(find.text('26'), findsOneWidget);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(find.text('27'), findsOneWidget);
  });
}
