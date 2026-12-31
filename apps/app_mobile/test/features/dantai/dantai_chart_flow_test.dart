import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/chart/chart_providers.dart';
import 'package:ampdent_mobile/features/dantai/chart_proposal.dart';
import 'package:ampdent_mobile/features/dantai/dantai_chart_section.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

ToothId _t(String fdi) => ToothId.parse(fdi);

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

bool _ticked(WidgetTester tester, int row) =>
    tester.widget<CheckboxListTile>(_key('dantai-finding-$row')).value!;

/// Dictates one sentence and opens the review page.
Future<void> _dictateAndReview(WidgetTester tester, DantaiTestEnv env) async {
  await env.pumpApp(tester);
  await _tap(tester, 'qa-dantai');
  await _tap(tester, 'dantai-mic');
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
}

/// Types [number] into the prompt that corrects the tooth of [row].
Future<void> _changeTooth(WidgetTester tester, int row, String number) async {
  await _tap(tester, 'dantai-finding-tooth-$row');
  await tester.enterText(_key('dantai-finding-tooth-field'), number);
  await _tap(tester, 'dantai-finding-tooth-ok');
}

final _examDraft = DraftResult(
  draft: CaseDraft(
    note: const {'intraoralExamination': '36 deep caries, 18 missing'},
    findings: [
      DictatedFinding(
        tooth: _t('36'),
        kind: DictatedFindingKind.caries,
        said: 'deep caries',
        surfaces: SurfaceSet.parse('MO'),
      ),
      DictatedFinding(
        tooth: _t('18'),
        kind: DictatedFindingKind.missing,
        said: 'missing',
      ),
    ],
  ),
);

/// The chart as the dentist left it at an earlier visit: 18 is missing.
Future<void> _chartWith18Missing(DantaiTestEnv env) async {
  final chart = env.container.read(chartServiceProvider);
  final patient = (await env.repos.patients.getById(testPatientId))!;
  await chart.seedAgeDefaults(patient);
  await chart.setToothState(
    patientId: testPatientId,
    tooth: _t('18'),
    state: ToothState.missing,
  );
}

void main() {
  testWidgets('dictated findings are reviewed, the tooth corrected, and only '
      'the ticked one is marked on the chart', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    await _chartWith18Missing(env);
    final statesBefore = await env.repos.chart.toothStateHistory(testPatientId);
    env.backend.heard.add('deep caries on 36 mesial and occlusal 18 missing');
    env.backend.drafts.add(_examDraft);

    await _dictateAndReview(tester, env);
    expect(find.text('Chart: 2 findings'), findsOneWidget);
    // Nothing is on the chart until the review is approved.
    expect(await env.repos.chart.findings(testPatientId), isEmpty);

    await _tap(tester, 'dantai-review');
    expect(find.text(DantaiStrings.chartSection), findsOneWidget);
    expect(find.text('Tooth 36: Caries (MO)'), findsOneWidget);
    expect(find.text('You said "deep caries".'), findsOneWidget);
    expect(_ticked(tester, 0), isTrue);
    // The chart already has 18 as missing: that row waits for a tick.
    expect(find.text('Tooth 18: Missing tooth'), findsOneWidget);
    expect(
      find.text(
        'The chart already has this tooth as missing. Tick to add it anyway.',
      ),
      findsOneWidget,
    );
    expect(_ticked(tester, 1), isFalse);

    // The dentist meant 37.
    await _changeTooth(tester, 0, '37');
    expect(find.text('Tooth 37: Caries (MO)'), findsOneWidget);
    expect(find.text('Tooth 36: Caries (MO)'), findsNothing);
    expect(_ticked(tester, 0), isTrue);

    await _tap(tester, 'dantai-approve');
    await tester.tap(find.text(DantaiStrings.noteTeethSave));
    await settle(tester);
    expect(env.location, '/patients/$testPatientId');
    expect(find.text(DantaiStrings.saved), findsOneWidget);

    final saved = (await env.repos.chart.findings(testPatientId)).single;
    expect(saved.tooth, _t('37'));
    expect(saved.description, 'Caries');
    expect(saved.note, 'deep caries');
    expect(saved.surfaces, SurfaceSet.parse('MO'));
    // The unticked row wrote nothing.
    expect(
      await env.repos.chart.toothStateHistory(testPatientId),
      hasLength(statesBefore.length),
    );
    final visit = (await env.repos.appointments.openVisit(testPatientId))!;
    final note = (await env.repos.clinical.notesForVisit(visit.id)).single;
    expect(saved.visitId, visit.id);
    final events = await env.repos.audit.forEntity(
      testClinicId,
      'ClinicalNote',
      note.id,
    );
    final meta =
        events.where((e) => e.after?['dantai'] != null).single.after!['dantai']!
            as Map;
    expect(meta['findingIds'], [saved.id]);
    expect(meta['findingTeethCorrected'], 1);
  });

  testWidgets('a corrected tooth: the note that still says the old one is '
      'pointed out, never rewritten, and asked about on approval', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('deep caries on 36 mesial and occlusal 18 missing');
    env.backend.drafts.add(_examDraft);
    await _dictateAndReview(tester, env);
    await _tap(tester, 'dantai-review');
    final corrected = _key('dantai-finding-corrected-0');
    final field = _key('dantai-note-intraoralExamination');
    expect(corrected, findsNothing);

    await _changeTooth(tester, 0, '37');
    expect(corrected, findsOneWidget);
    expect(find.textContaining('The note still says 36'), findsOneWidget);
    // The dentist's text is left alone.
    expect(
      tester.widget<TextField>(field).controller!.text,
      '36 deep caries, 18 missing',
    );

    // Approving asks first; going back saves nothing.
    await _tap(tester, 'dantai-approve');
    expect(find.text(DantaiStrings.noteTeethTitle(['36'])), findsOneWidget);
    await tester.tap(find.text(DantaiStrings.noteTeethCheck));
    await settle(tester);
    expect(await env.repos.chart.findings(testPatientId), isEmpty);
    expect(await env.repos.appointments.openVisit(testPatientId), isNull);

    // Corrected in the note as well: nothing left to point out or ask.
    await tester.ensureVisible(field);
    await tester.enterText(field, '37 deep caries, 18 missing');
    await settle(tester);
    expect(find.textContaining('The note still says'), findsNothing);
    expect(find.text(DantaiStrings.toothCorrected('36')), findsOneWidget);
    await _tap(tester, 'dantai-approve');

    expect(env.location, '/patients/$testPatientId');
    final saved = await env.repos.chart.findings(testPatientId);
    expect(saved.map((f) => f.tooth), contains(_t('37')));
    final visit = (await env.repos.appointments.openVisit(testPatientId))!;
    final note = (await env.repos.clinical.notesForVisit(visit.id)).single;
    expect(note.toJson().toString(), contains('37 deep caries, 18 missing'));
  });

  testWidgets('a note section that is not saved, or that never named the '
      'tooth, asks nothing', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('deep caries on 36 mesial and occlusal 18 missing');
    env.backend.drafts.add(_examDraft);
    await _dictateAndReview(tester, env);
    await _tap(tester, 'dantai-review');
    await _changeTooth(tester, 0, '37');
    await _tap(tester, 'dantai-note-tick-intraoralExamination');
    expect(find.textContaining('The note still says'), findsNothing);
    await _tap(tester, 'dantai-approve');
    expect(env.location, '/patients/$testPatientId');
  });

  testWidgets('a row the chart speaks against is saved when the dentist ticks '
      'it, and a tooth moved onto such a tooth loses its tick', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    await _chartWith18Missing(env);
    env.backend.heard.add('deep caries on 36 mesial and occlusal 18 missing');
    env.backend.drafts.add(_examDraft);

    await _dictateAndReview(tester, env);
    await _tap(tester, 'dantai-review');

    // Caries moved onto the tooth the chart has as missing: unticked now.
    await _changeTooth(tester, 0, '18');
    expect(_ticked(tester, 0), isFalse);
    expect(
      find.text('The chart has this tooth as missing. Tick to add it anyway.'),
      findsOneWidget,
    );
    // The dentist ticks the other row: 18 really is missing.
    await _tap(tester, 'dantai-finding-1');
    expect(_ticked(tester, 1), isTrue);
    await _tap(tester, 'dantai-approve');
    await tester.tap(find.text(DantaiStrings.noteTeethSave));
    await settle(tester);

    final saved = (await env.repos.chart.findings(testPatientId)).single;
    expect(saved.tooth, _t('18'));
    expect(saved.description, 'Missing tooth');
    final states = await env.repos.chart.currentStates(testPatientId);
    expect(states[_t('18')], ToothState.missing);
  });

  testWidgets('findings alone can be approved, on a chart never opened', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('46 is missing');
    env.backend.drafts.add(
      DraftResult(
        draft: CaseDraft(
          findings: [
            DictatedFinding(
              tooth: _t('46'),
              kind: DictatedFindingKind.missing,
              said: 'missing',
            ),
          ],
        ),
      ),
    );

    await _dictateAndReview(tester, env);
    expect(find.text('Chart: 1 finding'), findsOneWidget);
    await _tap(tester, 'dantai-review');
    expect(find.text(DantaiStrings.noteSection), findsNothing);
    expect(find.text('Tooth 46: Missing tooth'), findsOneWidget);
    expect(_ticked(tester, 0), isTrue);
    expect(find.text(DantaiStrings.approve), findsOneWidget);
    await _tap(tester, 'dantai-approve');

    expect(env.location, '/patients/$testPatientId');
    expect(find.text(DantaiStrings.saved), findsOneWidget);
    final states = await env.repos.chart.currentStates(testPatientId);
    expect(states[_t('46')], ToothState.missing);
    expect(states[_t('45')], ToothState.present);
    expect(states, hasLength(52));
  });

  testWidgets('a number that is no tooth changes nothing, and unticking the '
      'only finding leaves nothing to save', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('11 is fractured');
    env.backend.drafts.add(
      DraftResult(
        draft: CaseDraft(
          findings: [
            DictatedFinding(
              tooth: _t('11'),
              kind: DictatedFindingKind.fracture,
            ),
          ],
        ),
      ),
    );

    await _dictateAndReview(tester, env);
    await _tap(tester, 'dantai-review');
    // What cannot be read as a tooth changes nothing, and says so.
    await _changeTooth(tester, 0, '39');
    expect(find.text(DantaiStrings.notATooth('39')), findsOneWidget);
    expect(find.text('Tooth 11: Fractured tooth'), findsOneWidget);
    expect(_ticked(tester, 0), isTrue);
    ScaffoldMessenger.of(tester.element(_key('dantai-approve')))
        .clearSnackBars();
    await settle(tester);

    await _tap(tester, 'dantai-finding-0');
    await _tap(tester, 'dantai-approve');
    expect(find.text(DantaiStrings.nothingToSave), findsOneWidget);
    expect(await env.repos.chart.findings(testPatientId), isEmpty);
    expect(await env.repos.chart.toothStateHistory(testPatientId), isEmpty);
  });

  testWidgets('teeth are shown and typed in the clinic\'s notation, and kept '
      'as FDI', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final review = ChartReview(
      dictated: [
        DictatedFinding(
          tooth: _t('36'),
          kind: DictatedFindingKind.mobility,
          said: 'grade 2 mobile',
          mobilityGrade: 2,
        ),
        DictatedFinding(tooth: _t('75'), kind: DictatedFindingKind.caries),
      ],
      states: chartStatesFor(ageYears: 9, current: const {}),
      onChart: const [],
    );
    var changes = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          notationProvider.overrideWithValue(ToothNotation.universal),
        ],
        child: AppStringsScope(
          strings: AppStrings.en,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ChartFindingsCard(
                  review: review,
                  onChanged: () => changes++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // FDI 36 is Universal 19; the primary tooth 75 is K.
    expect(find.text('Tooth 19: Mobility grade 2'), findsOneWidget);
    expect(find.text('Tooth K: Caries'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Universal 30 is FDI 46.
    await tester.tap(_key('dantai-finding-tooth-0'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('dantai-finding-tooth-field'), '30');
    await tester.tap(_key('dantai-finding-tooth-ok'));
    await tester.pumpAndSettle();
    expect(changes, 1);
    expect(review.proposal(0).dictated.tooth, _t('46'));
  });
}
