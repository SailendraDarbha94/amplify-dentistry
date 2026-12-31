import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/chart/chart_providers.dart';
import 'package:ampdent_mobile/features/dantai/dantai_review_model.dart';
import 'package:ampdent_mobile/features/dantai/history_changes.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

void main() {
  late DantaiTestEnv env;
  late List<Drug> drugs;

  setUp(() async {
    env = await DantaiTestEnv.open();
    await env.repos.prescriptions.seedDrugMasterIfEmpty();
    drugs = await env.repos.prescriptions.drugs();
  });

  tearDown(() => env.close());

  MedicalHistory history({List<AllergyEntry> allergies = const []}) =>
      MedicalHistory(
        id: 'mh-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        recordedAt: testNow,
        recordedBy: testDentistId,
        allergies: allergies,
        createdAt: testNow,
      );

  RxProposal propose(DictatedRxLine line, {MedicalHistory? onFile}) =>
      RxProposal.of(line, drugs: drugs, history: onFile, now: testNow);

  DantaiApprover approver() => DantaiApprover(
    clinical: env.repos.clinical,
    appointments: env.repos.appointments,
    patients: env.repos.patients,
    chart: env.container.read(chartServiceProvider),
    audit: env.repos.audit,
    ctx: testCtx,
  );

  const usage = (
    sessionId: 'session-1',
    speech: Duration(seconds: 42),
    drafts: 2,
  );

  group('RxProposal', () {
    test('a fully dictated line of a listed drug is carried as dictated', () {
      final p = propose(
        const DictatedRxLine(
          drug: 'Ibuprofen',
          strength: '400 mg',
          dose: '1 tablet',
          frequency: '1-0-1',
          durationDays: 3,
          instructions: 'after food',
        ),
      );
      expect(p.carried, isTrue);
      expect(p.blocked, isNull);
      expect(p.fromDrugList, isEmpty);
      final line = p.line!;
      expect(line.genericName, 'Ibuprofen');
      expect(line.strength, '400 mg');
      expect(line.dose, '1 tablet');
      expect(line.frequency, '1-0-1');
      expect(line.durationDays, 3);
      expect(line.instructions, 'after food');
      expect(line.drugId, isNotNull);
      // 1 tablet twice a day for 3 days.
      expect(line.effectiveQuantity, 6);
    });

    test('parts that were not dictated come from the drug list, marked', () {
      final p = propose(const DictatedRxLine(drug: 'Amoxicillin'));
      final seed = drugs.firstWhere((d) => d.genericName == 'Amoxicillin');
      expect(p.carried, isTrue);
      expect(p.fromDrugList, ['dose', 'frequency', 'days']);
      expect(p.line!.dose, seed.defaultDose);
      expect(p.line!.frequency, seed.defaultFrequency);
      expect(p.line!.durationDays, seed.defaultDurationDays);
    });

    test('a drug outside the list is not carried', () {
      final p = propose(const DictatedRxLine(drug: 'Gabapentin'));
      expect(p.carried, isFalse);
      expect(p.blocked, contains('Not in the drug list'));
    });

    test('a strength the list does not have is not carried', () {
      final p = propose(
        const DictatedRxLine(drug: 'Amoxicillin', strength: '250 mg'),
      );
      expect(p.carried, isFalse);
      expect(p.blocked, contains('250 mg'));
      expect(p.blocked, contains('500 mg'));
    });

    test('a drug the patient is allergic to is never carried', () {
      final allergic = history(
        allergies: const [
          AllergyEntry(substance: 'Penicillin', allergyGroup: 'penicillin'),
        ],
      );
      final p = propose(
        const DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg'),
        onFile: allergic,
      );
      expect(p.carried, isFalse);
      expect(p.blocked, contains('Allergy on file: Penicillin'));
      // An unrelated drug still goes through.
      expect(
        propose(
          const DictatedRxLine(drug: 'Metronidazole'),
          onFile: allergic,
        ).carried,
        isTrue,
      );
    });
  });

  group('DantaiApprover', () {
    test(
      'saves the note unsigned, appends the history and audits both',
      () async {
        final changes = historyChanges(
          const HistoryPatch(
            answers: [
              HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 7.2'),
            ],
            allergies: [DictatedAllergy(substance: 'Sulfa', reaction: 'rash')],
          ),
          null,
        );
        final approval = await approver().approve(
          patientId: testPatientId,
          review: DantaiReview(
            note: const {
              'chiefComplaint': 'Pain in 36 for 3 days',
              'provisionalDiagnosis': 'Irreversible pulpitis 36',
              'treatmentPlan': 'RCT 36',
            },
            historyChanges: changes,
            prescription: const [
              DictatedRxLine(
                drug: 'Ibuprofen',
                dose: '1 tablet',
                frequency: '1-0-1',
                durationDays: 3,
              ),
            ],
            editedSections: const {'chiefComplaint'},
          ),
          drugs: drugs,
          usage: usage,
          now: testNow,
        );

        final note = (await env.repos.clinical.getNote(approval.note!.id))!;
        expect(note.chiefComplaint, 'Pain in 36 for 3 days');
        expect(note.provisionalDiagnosis, 'Irreversible pulpitis 36');
        expect(note.freeText, 'RCT 36');
        expect(note.authorId, testDentistId);
        // Approval is not a signature: the dentist signs the note as usual.
        expect(note.signedAt, isNull);
        expect(note.version, 1);

        final saved = (await env.repos.clinical.latestMedicalHistory(
          testPatientId,
        ))!;
        expect(saved.id, approval.history!.id);
        expect(saved.diabetes, isTrue);
        expect(saved.hba1c, 7.2);
        expect(saved.allergies.single.substance, 'Sulfa');
        expect(saved.allergies.single.allergyGroup, 'sulfa');
        expect(saved.recordedBy, testDentistId);

        // The prescription is handed on, not saved.
        expect(
          await env.repos.prescriptions.prescriptionsForPatient(testPatientId),
          isEmpty,
        );
        final rx = approval.rxDraft!;
        expect(rx.lines.single.genericName, 'Ibuprofen');
        expect(rx.diagnosis, 'Irreversible pulpitis 36');
        expect(approval.notCarried, isEmpty);

        final events = await env.repos.audit.forEntity(
          testClinicId,
          'ClinicalNote',
          note.id,
        );
        final mine = events.where((e) => e.after?['dantai'] != null).single;
        expect(mine.actorId, testDentistId);
        expect(mine.reason, contains('dantAI'));
        final meta = mine.after!['dantai']! as Map;
        expect(meta['sessionId'], 'session-1');
        expect(meta['noteSections'], [
          'chiefComplaint',
          'provisionalDiagnosis',
          'treatmentPlan',
        ]);
        expect(meta['editedSections'], ['chiefComplaint']);
        expect(meta['historyChanges'], ['answer:diabetes', 'allergy:sulfa']);
        expect(meta['medicalHistoryId'], saved.id);
        expect(meta['prescriptionLinesCarried'], 1);
        expect(meta['speechSeconds'], 42);
        expect(meta['drafts'], 2);
        // The audit entry carries no clinical text.
        expect(mine.after.toString(), isNot(contains('Pain in 36')));
      },
    );

    test('a newly dictated allergy blocks the drug dictated with it', () async {
      final approval = await approver().approve(
        patientId: testPatientId,
        review: DantaiReview(
          historyChanges: historyChanges(
            const HistoryPatch(
              allergies: [DictatedAllergy(substance: 'Penicillin')],
            ),
            null,
          ),
          prescription: const [
            DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg'),
            DictatedRxLine(drug: 'Metronidazole'),
          ],
        ),
        drugs: drugs,
        usage: usage,
        now: testNow,
      );
      expect(approval.note, isNull);
      expect(approval.history!.allergies.single.allergyGroup, 'penicillin');
      expect(
        [for (final l in approval.rxDraft!.lines) l.genericName],
        ['Metronidazole'],
      );
      expect(approval.notCarried.single.dictated.drug, 'Amoxicillin');
      expect(approval.notCarried.single.blocked, contains('Allergy on file'));
    });

    test('nothing ticked for the history leaves the history alone', () async {
      await env.repos.clinical.recordMedicalHistory(testCtx, history());
      final approval = await approver().approve(
        patientId: testPatientId,
        review: const DantaiReview(note: {'advice': 'Soft diet'}),
        drugs: drugs,
        usage: usage,
        now: testNow,
      );
      expect(approval.history, isNull);
      expect(approval.rxDraft, isNull);
      expect(
        await env.repos.clinical.medicalHistories(testPatientId),
        hasLength(1),
      );
      expect(approval.note!.advice, 'Soft diet');
    });

    test('a prescription alone saves nothing', () async {
      final approval = await approver().approve(
        patientId: testPatientId,
        review: const DantaiReview(
          prescription: [DictatedRxLine(drug: 'Paracetamol')],
        ),
        drugs: drugs,
        usage: usage,
        now: testNow,
      );
      expect(approval.note, isNull);
      expect(approval.history, isNull);
      expect(approval.rxDraft!.lines.single.genericName, 'Paracetamol');
      expect(await env.repos.clinical.medicalHistories(testPatientId), isEmpty);
    });

    test('an empty review is refused', () async {
      expect(
        () => approver().approve(
          patientId: testPatientId,
          review: const DantaiReview(),
          drugs: drugs,
          usage: usage,
          now: testNow,
        ),
        throwsArgumentError,
      );
    });
  });
}
