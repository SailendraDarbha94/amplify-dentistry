// The tooth chart section of the review page on the smallest phone
// (360 x 800), drawn in the phone's own font, in each tooth notation: no
// word is broken over two lines, nothing is cut short, nothing overflows.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/dantai/chart_proposal.dart';
import 'package:ampdent_mobile/features/dantai/dantai_chart_section.dart';
import 'package:ampdent_mobile/features/dantai/dantai_widgets.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../../packages/ui/test/text_fit.dart';
import '../feature_test_env.dart';

ToothId _t(String fdi) => ToothId.parse(fdi);

/// Every kind of row: each finding, surfaces, a grade, long words said, and
/// each thing the chart can say against a row.
final List<DictatedFinding> _dictated = [
  DictatedFinding(
    tooth: _t('36'),
    kind: DictatedFindingKind.caries,
    said: 'deep caries close to the pulp, mesial and occlusal',
    surfaces: SurfaceSet.parse('MODFL'),
  ),
  DictatedFinding(
    tooth: _t('11'),
    kind: DictatedFindingKind.fracture,
    said: 'fractured incisal edge',
    surfaces: SurfaceSet.parse('O'),
  ),
  DictatedFinding(
    tooth: _t('31'),
    kind: DictatedFindingKind.mobility,
    said: 'grade 2 mobile',
    mobilityGrade: 2,
  ),
  DictatedFinding(tooth: _t('46'), kind: DictatedFindingKind.missing),
  DictatedFinding(tooth: _t('18'), kind: DictatedFindingKind.missing),
  DictatedFinding(tooth: _t('26'), kind: DictatedFindingKind.caries),
  DictatedFinding(tooth: _t('75'), kind: DictatedFindingKind.caries),
  DictatedFinding(tooth: _t('16'), kind: DictatedFindingKind.mobility),
  DictatedFinding(tooth: _t('37'), kind: DictatedFindingKind.caries),
];

ChartReview _review() => ChartReview(
  dictated: _dictated,
  states: {
    ...chartStatesFor(ageYears: 36, current: const {}),
    _t('18'): ToothState.extracted,
    _t('26'): ToothState.missing,
    _t('75'): ToothState.exfoliated,
    _t('16'): ToothState.implant,
    _t('46'): ToothState.unerupted,
  },
  onChart: [
    Finding(
      id: 'f-37',
      clinicId: testClinicId,
      patientId: testPatientId,
      tooth: _t('37'),
      description: 'Caries',
      icd10Code: 'K02.9',
      recordedAt: testNow,
      recordedBy: testDentistId,
      createdAt: testNow,
      updatedAt: testNow,
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  ToothNotation notation,
  Widget child,
) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [notationProvider.overrideWithValue(notation)],
      child: AppStringsScope(
        strings: AppStrings.en,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            // The review page's own padding.
            body: ListView(
              padding: AppSpacing.screenPadding,
              children: [child],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _faults(WidgetTester tester) => [
  if (tester.takeException() case final Object error)
    'threw ${'$error'.split('\n').first}',
  for (final fault in smallPhoneFaults(tester)) '$fault',
];

void main() {
  setUpAll(loadRoboto);

  for (final notation in ToothNotation.values) {
    testWidgets('the tooth chart section fits at 360 wide, ${notation.name}', (
      tester,
    ) async {
      final review = _review();
      await _pump(
        tester,
        notation,
        ChartFindingsCard(review: review, onChanged: () {}),
      );
      // Every caution is on the page.
      expect(
        {for (var i = 0; i < review.length; i++) review.proposal(i).caution},
        {null, ...ChartCaution.values},
      );
      final problems = _faults(tester);
      // The rows lower down, then the prompt for a corrected tooth.
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      problems.addAll(_faults(tester));
      await tester.tap(find.byKey(const ValueKey('dantai-finding-tooth-8')));
      await tester.pumpAndSettle();
      problems.addAll(_faults(tester));
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  }

  testWidgets('a corrected tooth the note still names fits at 360 wide', (
    tester,
  ) async {
    final review = _review()..setTooth(0, _t('47'));
    await _pump(
      tester,
      ToothNotation.palmer,
      ChartFindingsCard(
        review: review,
        onChanged: () {},
        note: () => const {
          'intraoralExamination': '36 deep caries',
          'provisionalDiagnosis': 'Irreversible pulpitis 36',
        },
      ),
    );
    expect(find.textContaining('The note still says 36'), findsOneWidget);
    final problems = _faults(tester);
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  testWidgets('the draft summary with every badge fits at 360 wide', (
    tester,
  ) async {
    await _pump(
      tester,
      ToothNotation.fdi,
      DraftSummaryCard(
        draft: CaseDraft(
          note: const {
            'chiefComplaint': 'Pain in the lower left back tooth',
            'intraoralExamination': '36 deep caries',
          },
          history: const HistoryPatch(medications: ['Amlodipine 5 mg']),
          prescription: const [DictatedRxLine(drug: 'Ibuprofen')],
          findings: _dictated,
        ),
      ),
    );
    expect(find.text('Chart: 9 findings'), findsOneWidget);
    final problems = _faults(tester);
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
