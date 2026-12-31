import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/chart/chart_providers.dart';
import 'package:ampdent_mobile/features/chart/chart_service.dart';
import 'package:ampdent_mobile/features/dantai/dantai_review_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

ToothId _t(String fdi) => ToothId.parse(fdi);

void main() {
  late DantaiTestEnv env;
  late ChartService chart;

  setUp(() async {
    env = await DantaiTestEnv.open();
    chart = env.container.read(chartServiceProvider);
  });

  tearDown(() => env.close());

  const usage = (
    sessionId: 'session-1',
    speech: Duration(seconds: 42),
    drafts: 2,
  );

  Future<DantaiApproval> approve(DantaiReview review) =>
      DantaiApprover(
        clinical: env.repos.clinical,
        appointments: env.repos.appointments,
        patients: env.repos.patients,
        chart: chart,
        audit: env.repos.audit,
        ctx: testCtx,
      ).approve(
        patientId: testPatientId,
        review: review,
        drugs: const [],
        usage: usage,
        now: testNow,
      );

  Future<Map<String, Finding>> findingsByTooth() async => {
    for (final f in await env.repos.chart.findings(testPatientId))
      f.tooth!.fdi: f,
  };

  test('ticked findings are written as the chart\'s finding tab writes them, '
      'in the note\'s visit, and listed in the audit entry', () async {
    final approval = await approve(
      DantaiReview(
        note: const {'intraoralExamination': '36 deep caries, 46 missing'},
        findings: [
          DictatedFinding(
            tooth: _t('36'),
            kind: DictatedFindingKind.caries,
            said: 'deep caries',
            surfaces: SurfaceSet.parse('MO'),
          ),
          DictatedFinding(
            tooth: _t('46'),
            kind: DictatedFindingKind.missing,
            said: 'missing',
          ),
          DictatedFinding(
            tooth: _t('31'),
            kind: DictatedFindingKind.mobility,
            said: 'grade 2 mobile',
            mobilityGrade: 2,
          ),
        ],
        correctedTeeth: 1,
      ),
    );
    expect(approval.savedAnything, isTrue);
    expect(approval.findings, hasLength(3));

    final saved = await findingsByTooth();
    final caries = saved['36']!;
    expect(caries.description, 'Caries');
    expect(caries.icd10Code, 'K02.9');
    // Nothing is read into "deep": no ICDAS code, the words kept as said.
    expect(caries.icdas, isNull);
    expect(caries.note, 'deep caries');
    expect(caries.surfaces, SurfaceSet.parse('MO'));
    expect(caries.status, FindingStatus.active);
    expect(caries.recordedBy, testDentistId);
    expect(caries.visitId, approval.note!.visitId);
    expect(caries.visitId, isNotNull);

    expect(saved['46']!.description, 'Missing tooth');
    expect(saved['46']!.icd10Code, 'K08.1');
    expect(saved['46']!.note, isNull);
    expect(saved['31']!.description, 'Mobility grade 2');
    expect(saved['31']!.note, 'grade 2 mobile');

    final states = await env.repos.chart.currentStates(testPatientId);
    expect(states[_t('46')], ToothState.missing);
    expect(states[_t('36')], ToothState.present);

    final events = await env.repos.audit.forEntity(
      testClinicId,
      'ClinicalNote',
      approval.note!.id,
    );
    final mine = events.where((e) => e.after?['dantai'] != null).single;
    final meta = mine.after!['dantai']! as Map;
    expect(meta['findingIds'], [for (final f in approval.findings) f.id]);
    expect(meta['findingTeethCorrected'], 1);
    // The audit entry carries no clinical text.
    expect(mine.after.toString(), isNot(contains('caries')));
    expect(mine.after.toString(), isNot(contains('mobile')));
  });

  test(
    'findings alone are saved, and audited under the first of them',
    () async {
      final approval = await approve(
        DantaiReview(
          findings: [
            DictatedFinding(
              tooth: _t('11'),
              kind: DictatedFindingKind.fracture,
            ),
          ],
        ),
      );
      expect(approval.note, isNull);
      expect(approval.history, isNull);
      expect(approval.savedAnything, isTrue);
      final finding = approval.findings.single;
      expect(finding.description, 'Fractured tooth');
      expect(finding.visitId, isNull);

      final events = await env.repos.audit.forEntity(
        testClinicId,
        'Finding',
        finding.id,
      );
      final mine = events.where((e) => e.after?['dantai'] != null).single;
      expect(mine.actorId, testDentistId);
      expect(mine.reason, contains('dantAI'));
      expect((mine.after!['dantai']! as Map)['findingIds'], [finding.id]);
    },
  );

  test('a chart that was never opened gets its age defaults before a tooth '
      'is marked missing', () async {
    expect(await env.repos.chart.toothStateHistory(testPatientId), isEmpty);

    await approve(
      DantaiReview(
        findings: [
          DictatedFinding(tooth: _t('46'), kind: DictatedFindingKind.missing),
        ],
      ),
    );

    final history = await env.repos.chart.toothStateHistory(testPatientId);
    final defaults = history.where(
      (r) => r.source == ToothStateSource.ageDefault,
    );
    // Every tooth, primary and permanent, has its default.
    expect(defaults, hasLength(52));
    final marked = history.where((r) => r.source == ToothStateSource.clinician);
    expect(marked.single.tooth, _t('46'));
    expect(marked.single.state, ToothState.missing);
    final states = await env.repos.chart.currentStates(testPatientId);
    expect(states[_t('46')], ToothState.missing);
    expect(states[_t('45')], ToothState.present);
    // Opening the chart afterwards has nothing left to seed.
    final patient = (await env.repos.patients.getById(testPatientId))!;
    expect(await chart.seedAgeDefaults(patient), 0);
  });

  test('a tooth the chart has as extracted keeps that state when "missing" '
      'is ticked anyway', () async {
    final patient = (await env.repos.patients.getById(testPatientId))!;
    await chart.seedAgeDefaults(patient);
    await chart.setToothState(
      patientId: testPatientId,
      tooth: _t('36'),
      state: ToothState.extracted,
    );
    final before = await env.repos.chart.toothStateHistory(testPatientId);

    final approval = await approve(
      DantaiReview(
        findings: [
          DictatedFinding(tooth: _t('36'), kind: DictatedFindingKind.missing),
        ],
      ),
    );

    expect(approval.findings.single.description, 'Missing tooth');
    final after = await env.repos.chart.toothStateHistory(testPatientId);
    expect(after, hasLength(before.length));
    final states = await env.repos.chart.currentStates(testPatientId);
    expect(states[_t('36')], ToothState.extracted);
  });

  test('a finding on a primary tooth is stored on that tooth', () async {
    await approve(
      DantaiReview(
        findings: [
          DictatedFinding(tooth: _t('75'), kind: DictatedFindingKind.caries),
        ],
      ),
    );
    final saved = (await env.repos.chart.findings(testPatientId)).single;
    expect(saved.tooth, _t('75'));
    expect(saved.tooth!.isPrimary, isTrue);
    expect(saved.note, isNull);
  });

  test('a review without findings leaves the chart alone', () async {
    await approve(
      const DantaiReview(note: {'chiefComplaint': 'Routine check'}),
    );
    expect(await env.repos.chart.findings(testPatientId), isEmpty);
    expect(await env.repos.chart.toothStateHistory(testPatientId), isEmpty);
  });
}
