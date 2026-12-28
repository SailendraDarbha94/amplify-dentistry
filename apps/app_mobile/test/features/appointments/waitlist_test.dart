import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/appointments/waitlist.dart';
import 'package:flutter_test/flutter_test.dart';

import 'appointments_test_env.dart';

void main() {
  final now = DateTime(2026, 10, 21, 10);
  late ApptTestEnv env;

  setUp(() async => env = await ApptTestEnv.open(withPatient: false, now: now));
  tearDown(() => env.close());

  Future<void> patientWith(
    String id, {
    int daysOld = 1,
    bool active = true,
    ProcedureStatus? procedure,
  }) async {
    final at = now.toUtc().subtract(Duration(days: daysOld));
    await env.repos.patients.upsert(
      testCtx,
      Patient(
        id: id,
        clinicId: testClinicId,
        patientNumber: 'P-$id',
        firstName: 'Asha',
        phone: '+919876543210',
        isActive: active,
        createdAt: at,
        updatedAt: at,
      ),
    );
    if (procedure == null) return;
    await env.repos.chart.createProcedure(
      testCtx,
      ProcedureRecord(
        id: 'proc-$id',
        clinicId: testClinicId,
        patientId: id,
        catalogItemId: 'crown',
        code: 'CROWN',
        name: 'Crown',
        treatmentArea: TreatmentArea.tooth,
        providerId: testDentistId,
        fee: const Money.rupees(5000),
        status: procedure,
        plannedAt: at,
        acceptedAt: at,
        createdAt: at,
        updatedAt: at,
      ),
    );
  }

  Future<List<String>> listed() async => [
    for (final e in await loadWaitlist(
      clinicId: testClinicId,
      now: now,
      patients: env.repos.patients,
      recalls: env.repos.recalls,
      chart: env.repos.chart,
      appointments: env.repos.appointments,
    ))
      e.patient.id,
  ];

  test('accepted treatment is listed however old the patient is', () async {
    await patientWith('old', daysOld: 900, procedure: ProcedureStatus.accepted);
    await env.db.transaction(() async {
      for (var i = 0; i < 401; i++) {
        await patientWith('p$i');
      }
    });
    await patientWith('new', procedure: ProcedureStatus.accepted);
    expect(await listed(), ['old', 'new']);
  });

  test('only accepted, unbooked treatment of active patients', () async {
    await patientWith('waiting', procedure: ProcedureStatus.accepted);
    await patientWith('planned', procedure: ProcedureStatus.planned);
    await patientWith('done', procedure: ProcedureStatus.completed);
    await patientWith('booked', procedure: ProcedureStatus.accepted);
    await patientWith(
      'left',
      active: false,
      procedure: ProcedureStatus.accepted,
    );
    await env.repos.appointments.upsert(
      testCtx,
      testAppointment(
        now.add(const Duration(days: 2)),
        patientId: 'booked',
      ).copyWith(plannedProcedureIds: ['proc-booked']),
    );
    expect(await listed(), ['waiting']);
  });
}
