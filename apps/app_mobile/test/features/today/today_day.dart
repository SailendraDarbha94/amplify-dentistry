/// Builds a clinic day for the Today page's tests: patients, bookings, work
/// done, bills and payments on Sunday 25 October 2026, with a clock the test
/// moves.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../export/feature_harness.dart';

/// [h]:[m] on the test's day.
DateTime at(int h, [int m = 0]) => DateTime(2026, 10, 25, h, m);

/// One clinic on one day.
class ClinicDay {
  ClinicDay._();

  /// The app's clock.
  DateTime now = at(9);

  /// The app under test.
  late final FeatureTestEnv env;

  /// Links the page opened.
  final List<Uri> opened = [];

  /// Whether the phone app opens.
  bool phoneWorks = true;

  int _next = 0;

  /// A day at the clinic with no patients, seen by a member with [role].
  static Future<ClinicDay> open({
    ClinicRole role = ClinicRole.ownerDentist,
    DateTime? now,
  }) async {
    final day = ClinicDay._();
    if (now != null) day.now = now;
    final owner = role == ClinicRole.ownerDentist;
    day.env = await FeatureTestEnv.open(
      clock: () => day.now,
      launcher: (uri) async {
        day.opened.add(uri);
        return day.phoneWorks;
      },
      memberId: owner ? testDentistId : 'member-acting',
    );
    if (!owner) await day.member('member-acting', 'Kavya', role);
    return day;
  }

  /// Adds a member.
  Future<void> member(String id, String name, ClinicRole role) =>
      env.repos.clinics.upsertMember(
        testCtx,
        ClinicMember(
          id: id,
          clinicId: testClinicId,
          displayName: name,
          role: role,
          phone: '+919000000009',
          createdAt: at(8),
          updatedAt: at(8),
        ),
      );

  /// Adds a patient and a booking; returns the booking's id, which is the
  /// patient's too.
  Future<String> book(
    String name,
    DateTime start, {
    AppointmentStatus status = AppointmentStatus.scheduled,
    String reason = 'Check-up',
    String? chair = 'chair-1',
    String provider = testDentistId,
    List<String> allergies = const [],
    MedicalHistory Function(MedicalHistory)? history,
    DateTime? born,
    String? guardianPhone,
    DateTime? reminded,
  }) async {
    final id = 'p${_next++}';
    final (first, last) = switch (name.split(' ')) {
      [final only] => (only, null),
      [final first, ...final rest] => (first, rest.join(' ')),
      _ => (name, null),
    };
    await env.repos.patients.upsert(
      testCtx,
      testPatient(
        id: id,
        patientNumber: await env.repos.clinics.nextPatientNumber(testCtx),
        firstName: first,
        lastName: last,
        dateOfBirth: born,
        phone: '+91987650000${_next % 10}',
      ).copyWith(guardianName: 'Ravi', guardianPhone: guardianPhone),
    );
    if (allergies.isNotEmpty || history != null) {
      final record = MedicalHistory(
        id: 'mh-$id',
        clinicId: testClinicId,
        patientId: id,
        recordedAt: at(8).toUtc(),
        recordedBy: testDentistId,
        allergies: [
          for (final a in allergies)
            AllergyEntry(
              substance: a,
              allergyGroup: a == 'Amoxicillin' ? 'penicillin' : null,
            ),
        ],
        createdAt: at(8).toUtc(),
      );
      await env.repos.clinical.recordMedicalHistory(
        testCtx,
        history == null ? record : history(record),
      );
    }
    await env.repos.appointments.upsert(
      testCtx,
      Appointment(
        id: id,
        clinicId: testClinicId,
        patientId: id,
        providerId: provider,
        chairId: chair,
        startsAt: start.toUtc(),
        endsAt: start.add(const Duration(minutes: 30)).toUtc(),
        status: status,
        reason: reason,
        reminder24hSentAt: reminded?.toUtc(),
        createdAt: at(8),
        updatedAt: at(8),
      ),
    );
    return id;
  }

  /// Work finished today for [patient]; returns its id.
  Future<String> work(String patient, int rupees) async {
    final id = 'w${_next++}';
    await env.repos.chart.createProcedure(
      testCtx,
      ProcedureRecord(
        id: id,
        clinicId: testClinicId,
        patientId: patient,
        catalogItemId: 'cat',
        code: 'FIL-COMP',
        name: 'Composite filling',
        treatmentArea: TreatmentArea.tooth,
        status: ProcedureStatus.completed,
        providerId: testDentistId,
        fee: Money.rupees(rupees),
        completedAt: now.toUtc(),
        createdAt: at(8),
        updatedAt: at(8),
      ),
    );
    return id;
  }

  /// Bills [patient] [rupees], for the work [procedureId] when given.
  Future<void> bill(String patient, int rupees, {String? procedureId}) async {
    final id = 'i${_next++}';
    await env.repos.billing.saveDraft(
      testCtx,
      computeInvoiceTotals(
        Invoice(
          id: id,
          clinicId: testClinicId,
          patientId: patient,
          number: '',
          documentType: InvoiceDocumentType.billOfSupply,
          issuedAt: now.toUtc(),
          lines: [
            InvoiceLine(
              id: '$id-line',
              procedureId: procedureId,
              description: 'Composite filling',
              unitPrice: Money.rupees(rupees),
              gstClass: GstClass.exemptHealthcare,
              sacHsnCode: '999312',
            ),
          ],
          issuedBy: testDentistId,
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
        ),
      ),
    );
    await env.repos.billing.issueInvoice(testCtx, id, at: now.toUtc());
  }

  /// Takes [rupees] from [patient] today.
  Future<void> pay(
    String patient,
    int rupees, [
    PaymentMethod method = PaymentMethod.cash,
  ]) => env.repos.billing.recordPayment(
    testCtx,
    Payment(
      id: 'm${_next++}',
      clinicId: testClinicId,
      patientId: patient,
      amount: Money.rupees(rupees),
      method: method,
      receivedAt: now.toUtc(),
      receivedBy: testDentistId,
      createdAt: now.toUtc(),
    ),
  );

  /// Shows the page.
  Future<void> show(WidgetTester tester) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
  }

  /// The stored status of booking [id].
  Future<AppointmentStatus> statusOf(String id) async =>
      (await env.repos.appointments.getById(id))!.status;
}
