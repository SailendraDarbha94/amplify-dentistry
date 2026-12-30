/// The demo clinic every screen is captured with: two chairs, three staff,
/// four patients and one of each record the app shows.
library;

import 'package:ampdent_core/ampdent_core.dart';

import '../../../../packages/data/test/helpers.dart' as fx;
import 'harness.dart' show attempt;

/// The moment the demo clinic is looked at: mid-afternoon of the fixtures'
/// day, so the appointment book has a past, a present and a future.
final DateTime demoNow = DateTime(2026, 10, 18, 15);

/// Adds the demo records to the fixtures [data] opens with. A record that
/// cannot be written is logged and skipped, so one stale fixture does not
/// stop the whole export.
Future<void> seedDemoClinic(fx.TestEnv data) async {
  final repos = data.repos;
  const ctx = fx.ctx;
  DateTime at(int h, [int m = 0]) => DateTime(2026, 10, 18, h, m).toUtc();

  await attempt('members and chairs', () async {
    await repos.clinics.upsertChair(
      ctx,
      const Chair(id: 'chair-1', clinicId: fx.clinicId, name: 'Chair 1'),
    );
    await repos.clinics.upsertChair(
      ctx,
      const Chair(id: 'chair-2', clinicId: fx.clinicId, name: 'Chair 2'),
    );
    await repos.clinics.upsertMember(
      ctx,
      ClinicMember(
        id: 'member-2',
        clinicId: fx.clinicId,
        displayName: 'Dr. Priya Sharma',
        role: ClinicRole.associateDentist,
        registrationNumber: 'A-67890',
        registrationCouncil: 'Telangana State Dental Council',
        qualifications: const ['BDS'],
        phone: '9000000041',
        createdAt: fx.t0,
        updatedAt: fx.t0,
      ),
    );
    await repos.clinics.upsertMember(
      ctx,
      ClinicMember(
        id: 'member-3',
        clinicId: fx.clinicId,
        displayName: 'Kavya (front desk)',
        role: ClinicRole.receptionist,
        phone: '9000000042',
        createdAt: fx.t0,
        updatedAt: fx.t0,
      ),
    );
  });
  await attempt('patients', () async {
    await repos.patients.upsert(
      ctx,
      fx.patient().copyWith(guardianRelation: 'Father'),
    );
    await repos.patients.upsert(
      ctx,
      fx.patient(
        id: 'patient-2',
        number: 'P-00002',
        firstName: 'Asha',
        lastName: 'Rao',
        phone: '9000000012',
        altPhone: '9000000013',
      ),
    );
    await repos.patients.upsert(
      ctx,
      fx.patient(
        id: 'patient-3',
        number: 'P-00003',
        firstName: 'Meera',
        lastName: 'Nair',
        phone: '9000000022',
        altPhone: '9000000023',
      ),
    );
    await repos.patients.upsert(
      ctx,
      fx.patient(
        id: 'patient-4',
        number: 'P-00004',
        firstName: 'Imran',
        lastName: 'Khan',
        phone: '9000000032',
        altPhone: '9000000033',
      ),
    );
  });
  await attempt('appointments', () async {
    await repos.appointments.upsert(
      ctx,
      fx.appointment(
        startsAt: at(10),
        endsAt: at(10, 45),
        status: AppointmentStatus.completed,
      ),
    );
    await repos.appointments.upsert(
      ctx,
      fx
          .appointment(id: 'appt-2', startsAt: at(15), endsAt: at(15, 30))
          .copyWith(patientId: 'patient-2', reason: 'Scaling and polish'),
    );
    await repos.appointments.upsert(
      ctx,
      fx
          .appointment(
            id: 'appt-3',
            chairId: 'chair-2',
            providerId: 'member-2',
            startsAt: at(15, 30),
            endsAt: at(16, 30),
          )
          .copyWith(patientId: 'patient-3', reason: 'Crown preparation'),
    );
    await repos.appointments.upsert(
      ctx,
      fx
          .appointment(id: 'appt-4', startsAt: at(17), endsAt: at(17, 30))
          .copyWith(patientId: 'patient-4', reason: 'Review'),
    );
    // Tomorrow, for the reminders page: one patient who agreed to them and
    // one who was never asked.
    for (final (id, patientId, start, reason) in [
      ('appt-5', fx.patientId, at(34), 'Crown fitting'),
      ('appt-6', 'patient-2', at(35), 'Review'),
    ]) {
      await repos.appointments.upsert(
        ctx,
        Appointment(
          id: id,
          clinicId: fx.clinicId,
          patientId: patientId,
          providerId: fx.dentistId,
          chairId: 'chair-1',
          startsAt: start,
          endsAt: start.add(const Duration(minutes: 30)),
          reason: reason,
          createdAt: fx.t0,
          updatedAt: fx.t0,
        ),
      );
    }
  });
  await attempt('catalogue item', () async {
    await repos.catalog.saveClinicItem(ctx, fx.clinicCatalogItem());
  });
  await attempt('tooth states', () async {
    final defaults = defaultToothStates(ageYears: 36.4);
    ToothStateRecord rec(
      String id,
      ToothId tooth,
      ToothState state,
      ToothStateSource source,
      DateTime when,
    ) => ToothStateRecord(
      id: id,
      clinicId: fx.clinicId,
      patientId: fx.patientId,
      tooth: tooth,
      state: state,
      effectiveFrom: when,
      source: source,
      recordedBy: fx.dentistId,
      note: source == ToothStateSource.ageDefault
          ? 'Age default (36.4 y)'
          : null,
      createdAt: when,
    );
    await repos.chart.recordToothStates(ctx, [
      for (final e in defaults.entries)
        rec(
          'ts-${e.key.storageKey}',
          e.key,
          e.value,
          ToothStateSource.ageDefault,
          fx.t0,
        ),
      for (final t in const ['18', '28'])
        rec(
          'ts-missing-$t',
          ToothId.parse(t),
          ToothState.missing,
          ToothStateSource.clinician,
          fx.t0.add(const Duration(minutes: 1)),
        ),
    ]);
  });
  await attempt('finding', () async {
    await repos.chart.addFinding(ctx, fx.finding());
  });
  await attempt('plan', () async {
    await repos.treatmentPlans.savePlan(ctx, fx.plan(), [
      fx.planLine(),
      fx.planLine(
        id: 'line-2',
        code: 'WHITENING-OFFICE',
        unitFee: const Money.rupees(10000),
        gstClass: GstClass.cosmeticTaxable,
        sequence: 1,
      ),
    ]);
  });
  await attempt('procedures', () async {
    await repos.chart.createProcedure(ctx, fx.procedure());
    await repos.chart.createProcedure(
      ctx,
      fx.procedure(
        id: 'proc-2',
        code: 'SCALING-ADULT',
        totalStages: 1,
        status: ProcedureStatus.completed,
      ),
    );
  });
  await attempt('estimate', () async {
    await repos.treatmentPlans.estimateFromPlan(ctx, 'plan-1', at: fx.t0);
  });
  await attempt('consent', () async {
    await repos.consents.recordConsent(ctx, fx.consent());
  });
  await attempt('data consent', () async {
    await repos.consents.recordDataConsent(ctx, fx.dataConsent());
  });
  await attempt('note', () async {
    await repos.clinical.saveNote(ctx, fx.note());
  });
  await attempt('medical history', () async {
    await repos.clinical.recordMedicalHistory(ctx, fx.medicalHistory());
  });
  // The next patient on the Today page: an allergy and an unpaid bill.
  await attempt('the next patient', () async {
    await repos.clinical.recordMedicalHistory(
      ctx,
      MedicalHistory(
        id: 'mh-2',
        clinicId: fx.clinicId,
        patientId: 'patient-2',
        recordedAt: fx.t0,
        recordedBy: fx.dentistId,
        allergies: const [
          AllergyEntry(substance: 'Amoxicillin', allergyGroup: 'penicillin'),
        ],
        createdAt: fx.t0,
      ),
    );
    await repos.billing.saveDraft(
      ctx,
      computeInvoiceTotals(
        Invoice(
          id: 'inv-2',
          clinicId: fx.clinicId,
          patientId: 'patient-2',
          number: '',
          documentType: InvoiceDocumentType.billOfSupply,
          issuedAt: fx.t0,
          lines: const [
            InvoiceLine(
              id: 'inv-2-line',
              description: 'Composite filling',
              unitPrice: Money.rupees(2400),
              gstClass: GstClass.exemptHealthcare,
              sacHsnCode: '999312',
            ),
          ],
          issuedBy: fx.dentistId,
          createdAt: fx.t0,
          updatedAt: fx.t0,
        ),
      ),
    );
    await repos.billing.issueInvoice(ctx, 'inv-2', at: fx.t0);
  });
  await attempt('perio exam', () async {
    await repos.perio.saveExam(ctx, fx.perioExam());
  });
  await attempt('prescription', () async {
    await repos.prescriptions.issuePrescription(ctx, fx.prescription());
  });
  await attempt('lab', () async {
    await repos.labs.upsertLab(ctx, fx.lab());
    await repos.labs.createCase(ctx, fx.labCase());
  });
  await attempt('invoice', () async {
    await repos.billing.saveDraft(ctx, fx.draftInvoice());
    await repos.billing.issueInvoice(ctx, 'inv-1', at: fx.t0);
    await repos.billing.recordPayment(
      ctx,
      fx.payment(amount: const Money.rupees(5000)),
    );
  });
  await attempt('recalls', () async {
    await repos.recalls.upsert(
      ctx,
      fx.recall(dueAt: DateTime.utc(2026, 10, 1)),
    );
    await repos.recalls.upsert(
      ctx,
      fx.recall(
        id: 'recall-2',
        dueAt: DateTime.utc(2026, 11, 5),
        type: RecallType.hygiene,
      ),
    );
  });
  await attempt('compliance', () async {
    await repos.compliance.recordCycle(ctx, fx.cycle());
    await repos.compliance.upsertLicence(
      ctx,
      fx.licence(expiresAt: DateTime.utc(2026, 11, 20)),
    );
  });
  await attempt('message', () async {
    await repos.messages.enqueue(ctx, fx.message());
  });
}
