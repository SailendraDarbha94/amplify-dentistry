/// Live data behind the Today dashboard.
///
/// Whatever depends on the date watches [localDayProvider] (or
/// [localMonthProvider]) and never reads the clock for it: the app stays in
/// memory overnight, and a day read once would stay yesterday's.
///
/// Repositories are patient-scoped by design, so the clinic-wide aggregates
/// (production, collections, accepted plans) come from [ClinicOverview];
/// these are read-only streams and every write still goes through a
/// repository.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/local_day.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'today_kpis.dart';

/// Appointments whose start falls on the local calendar day the app is on.
final StreamProvider<List<Appointment>> todaysAppointmentsProvider =
    StreamProvider<List<Appointment>>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(const []);
      final start = ref.watch(localDayProvider);
      final end = DateTime(start.year, start.month, start.day + 1);
      return ref
          .watch(appointmentRepositoryProvider)
          .watchRange(clinicId, start.toUtc(), end.toUtc())
          .map((list) {
            final sorted = list.toList()
              ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
            return sorted;
          });
    });

/// Patients of today's appointments, keyed by id.
final StreamProvider<Map<String, Patient>> todaysPatientsProvider =
    StreamProvider<Map<String, Patient>>((ref) {
      final appointments = ref.watch(todaysAppointmentsProvider).value;
      if (appointments == null || appointments.isEmpty) {
        return Stream.value(const {});
      }
      final ids = appointments.map((a) => a.patientId).toSet();
      return ref
          .watch(patientRepositoryProvider)
          .watchByIds(ids)
          .map((list) => {for (final p in list) p.id: p});
    });

/// Recalls that are due or overdue right now (due / notified, not yet
/// scheduled). Read again each day, so one that falls due tomorrow shows
/// tomorrow.
final StreamProvider<List<Recall>> dueRecallsProvider =
    StreamProvider<List<Recall>>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(const []);
      ref.watch(localDayProvider);
      final now = ref.watch(clockProvider)();
      return ref
          .watch(recallRepositoryProvider)
          .watchDue(clinicId, until: now.toUtc());
    });

/// Rupee value of recalls that are due or overdue right now.
final StreamProvider<Money> overdueRecallValueProvider = StreamProvider<Money>((
  ref,
) {
  final clinicId = ref.watch(currentClinicIdProvider);
  if (clinicId == null) return Stream.value(const Money.zero());
  ref.watch(localDayProvider);
  final now = ref.watch(clockProvider)();
  return ref
      .watch(recallRepositoryProvider)
      .watchDue(clinicId, until: now.toUtc())
      .map((list) => list.map((r) => r.estimatedValue).total);
});

/// Appointments from the start of this month to a year ahead: enough for the
/// no-show rate and for the "already scheduled" check on accepted plans.
final StreamProvider<List<Appointment>> horizonAppointmentsProvider =
    StreamProvider<List<Appointment>>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(const []);
      final from = ref.watch(localMonthProvider);
      final to = from.add(const Duration(days: 400));
      return ref
          .watch(appointmentRepositoryProvider)
          .watchRange(clinicId, from.toUtc(), to.toUtc());
    });

/// Procedures completed on the local calendar day the app is on (live,
/// read-only).
final StreamProvider<List<ProcedureRecord>> todaysProceduresProvider =
    StreamProvider<List<ProcedureRecord>>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(const []);
      final start = ref.watch(localDayProvider);
      return ClinicOverview(ref.watch(databaseProvider))
          .watchCompletedProcedures(
            clinicId,
            from: start,
            to: DateTime(start.year, start.month, start.day + 1),
          );
    });

/// Payments received by the clinic this month (live, read-only).
final StreamProvider<List<Payment>> monthPaymentsProvider =
    StreamProvider<List<Payment>>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(const []);
      final month = ref.watch(localMonthProvider);
      return ClinicOverview(ref.watch(databaseProvider)).watchPayments(
        clinicId,
        from: month,
        to: DateTime(month.year, month.month + 1),
      );
    });

/// Accepted plans, the lines still open on them and the procedures of those
/// lines (live, read-only).
final StreamProvider<AcceptedWork> acceptedWorkProvider =
    StreamProvider<AcceptedWork>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) {
        return Stream.value((plans: [], lines: [], procedures: []));
      }
      return ClinicOverview(ref.watch(databaseProvider))
          .watchAcceptedWork(clinicId);
    });

/// The five dashboard numbers; null until every input has loaded once.
final Provider<TodayKpis?> todayKpisProvider = Provider<TodayKpis?>((ref) {
  final procedures = ref.watch(todaysProceduresProvider).value;
  final payments = ref.watch(monthPaymentsProvider).value;
  final recalls = ref.watch(dueRecallsProvider).value;
  final accepted = ref.watch(acceptedWorkProvider).value;
  final appointments = ref.watch(horizonAppointmentsProvider).value;
  if (procedures == null ||
      payments == null ||
      recalls == null ||
      accepted == null ||
      appointments == null) {
    return null;
  }
  return TodayKpis.compute(
    now: ref.watch(clockProvider)(),
    procedures: [...procedures, ...accepted.procedures],
    payments: payments,
    dueRecalls: recalls,
    plans: accepted.plans,
    lines: accepted.lines,
    appointments: appointments,
  );
});

/// Number of local writes waiting for the (future) sync backend.
final StreamProvider<int> pendingOutboxCountProvider = StreamProvider<int>((
  ref,
) {
  final clinicId = ref.watch(currentClinicIdProvider);
  if (clinicId == null) return Stream.value(0);
  return ref.watch(outboxRepositoryProvider).watchPendingCount(clinicId);
});
