import 'package:ampdent_chart_engine/ampdent_chart_engine.dart';
import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/chart/chart_mapping.dart';
import 'package:ampdent_mobile/features/dantai/chart_proposal.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:flutter_test/flutter_test.dart';

import '../feature_test_env.dart';

ToothId _t(String fdi) => ToothId.parse(fdi);

DictatedFinding _said(
  String tooth,
  DictatedFindingKind kind, {
  String said = '',
  String surfaces = '',
  int? grade,
}) => DictatedFinding(
  tooth: _t(tooth),
  kind: kind,
  said: said,
  surfaces: SurfaceSet.parse(surfaces),
  mobilityGrade: grade,
);

Finding _onChart(
  String tooth,
  String description, {
  String? icd10,
  FindingStatus status = FindingStatus.active,
}) => Finding(
  id: 'f-$tooth-$description',
  clinicId: testClinicId,
  patientId: testPatientId,
  tooth: _t(tooth),
  description: description,
  icd10Code: icd10,
  status: status,
  recordedAt: testNow,
  recordedBy: testDentistId,
  createdAt: testNow,
  updatedAt: testNow,
);

/// The finding a ticked proposal is saved as, for the chart's own code to
/// judge.
Finding _saved(ChartProposal p) => Finding(
  id: 'new',
  clinicId: testClinicId,
  patientId: testPatientId,
  tooth: p.dictated.tooth,
  surfaces: p.dictated.surfaces,
  description: p.description,
  icd10Code: p.icd10Code,
  note: p.note,
  recordedAt: testNow,
  recordedBy: testDentistId,
  createdAt: testNow,
  updatedAt: testNow,
);

void main() {
  // An adult's chart as it is first seeded.
  final adult = chartStatesFor(ageYears: 36, current: const {});

  ChartProposal propose(
    DictatedFinding dictated, {
    Map<ToothId, ToothState>? states,
    List<Finding> onChart = const [],
  }) => ChartProposal.of(dictated, states: states ?? adult, onChart: onChart);

  group('what a ticked finding is saved as', () {
    test('caries is worded and coded as the finding tab does, with the '
        'surfaces that were said and no depth read into "deep"', () {
      final p = propose(
        _said(
          '36',
          DictatedFindingKind.caries,
          said: 'deep caries',
          surfaces: 'MO',
        ),
      );
      expect(p.caution, isNull);
      expect(p.tickedAtFirst, isTrue);
      expect(p.description, 'Caries');
      expect(p.icd10Code, 'K02.9');
      expect(p.note, 'deep caries');
      expect(p.setsMissing, isFalse);
      final overlay = overlayForFinding(_saved(p))!;
      expect(overlay.kind, OverlayKind.caries);
      expect(overlay.surfaces, SurfaceSet.parse('MO'));
    });

    test('the dentist\'s words are kept only when they say more', () {
      for (final (kind, said, grade, note) in const [
        (DictatedFindingKind.caries, 'caries', null, null),
        (DictatedFindingKind.caries, 'Caries.', null, null),
        (
          DictatedFindingKind.caries,
          'arrested caries',
          null,
          'arrested caries',
        ),
        (DictatedFindingKind.mobility, 'grade 2 mobility', 2, null),
        (DictatedFindingKind.mobility, 'mobile', null, 'mobile'),
        (DictatedFindingKind.missing, 'missing', null, null),
        (
          DictatedFindingKind.fracture,
          'fractured cusp',
          null,
          'fractured cusp',
        ),
        (DictatedFindingKind.fracture, '', null, null),
      ]) {
        final p = propose(_said('36', kind, said: said, grade: grade));
        expect(p.note, note, reason: '$kind "$said"');
      }
    });

    test('a fracture, mobility and a missing tooth draw the marks the '
        'chart draws for its own findings', () {
      final fracture = propose(_said('11', DictatedFindingKind.fracture));
      expect(fracture.description, 'Fractured tooth');
      expect(fracture.icd10Code, isNull);
      expect(overlayForFinding(_saved(fracture))!.kind, OverlayKind.fracture);

      final graded = propose(
        _said('31', DictatedFindingKind.mobility, grade: 2),
      );
      expect(graded.description, 'Mobility grade 2');
      expect(overlayForFinding(_saved(graded))!.kind, OverlayKind.watch);
      // No grade was said, so none is written.
      final ungraded = propose(_said('31', DictatedFindingKind.mobility));
      expect(ungraded.description, 'Mobility');

      final missing = propose(_said('46', DictatedFindingKind.missing));
      expect(missing.description, 'Missing tooth');
      expect(missing.icd10Code, 'K08.1');
      expect(missing.setsMissing, isTrue);
      expect(overlayForFinding(_saved(missing))!.kind, OverlayKind.missing);
    });
  });

  group('what the chart says against a finding', () {
    test('a tooth the chart has as missing, extracted or shed', () {
      for (final state in const [
        ToothState.missing,
        ToothState.extracted,
        ToothState.exfoliated,
      ]) {
        final states = {...adult, _t('36'): state};
        final p = propose(
          _said('36', DictatedFindingKind.caries),
          states: states,
        );
        expect(p.caution, ChartCaution.toothAbsent, reason: '$state');
        expect(p.tickedAtFirst, isFalse);
      }
      expect(
        DantaiStrings.chartCaution(
          propose(
            _said('36', DictatedFindingKind.caries),
            states: {...adult, _t('36'): ToothState.extracted},
          ),
        ),
        'The chart has this tooth as extracted. Tick to add it anyway.',
      );
    });

    test('a tooth already missing is not marked missing again, and keeps '
        'the state it has when the dentist ticks it anyway', () {
      final p = propose(
        _said('36', DictatedFindingKind.missing),
        states: {...adult, _t('36'): ToothState.extracted},
      );
      expect(p.caution, ChartCaution.toothAbsent);
      expect(p.setsMissing, isFalse);
      expect(
        DantaiStrings.chartCaution(p),
        'The chart already has this tooth as extracted. '
        'Tick to add it anyway.',
      );
    });

    test('a tooth that is not erupted, and an implant', () {
      // A third molar is not erupted by default before 21.
      final young = chartStatesFor(ageYears: 19, current: const {});
      expect(
        propose(_said('18', DictatedFindingKind.caries), states: young).caution,
        ChartCaution.toothUnerupted,
      );
      expect(
        propose(
          _said('36', DictatedFindingKind.mobility),
          states: {...adult, _t('36'): ToothState.implant},
        ).caution,
        ChartCaution.implant,
      );
    });

    test('the same finding already open on that tooth', () {
      final onChart = [
        _onChart('36', 'Caries ICDAS 5', icd10: 'K02.1'),
        _onChart('11', 'Fractured tooth'),
        _onChart('31', 'Mobility grade 1'),
        _onChart(
          '16',
          'Caries',
          icd10: 'K02.9',
          status: FindingStatus.resolved,
        ),
      ];
      ChartCaution? caution(String tooth, DictatedFindingKind kind) =>
          propose(_said(tooth, kind), onChart: onChart).caution;

      expect(
        caution('36', DictatedFindingKind.caries),
        ChartCaution.alreadyOnChart,
      );
      expect(
        caution('11', DictatedFindingKind.fracture),
        ChartCaution.alreadyOnChart,
      );
      expect(
        caution('31', DictatedFindingKind.mobility),
        ChartCaution.alreadyOnChart,
      );
      // Another kind on that tooth, the same kind on another tooth, and a
      // finding that was resolved do not count.
      expect(caution('36', DictatedFindingKind.fracture), isNull);
      expect(caution('37', DictatedFindingKind.caries), isNull);
      expect(caution('16', DictatedFindingKind.caries), isNull);
    });

    test('recorded states win over the defaults for the age, and a child\'s '
        'primary tooth is checked as that tooth', () {
      final child = chartStatesFor(
        ageYears: 8,
        current: {_t('75'): ToothState.exfoliated},
      );
      expect(child[_t('75')], ToothState.exfoliated);
      expect(child[_t('74')], ToothState.present);
      expect(child[_t('35')], ToothState.unerupted);
      expect(
        propose(_said('74', DictatedFindingKind.caries), states: child).caution,
        isNull,
      );
      expect(
        propose(_said('75', DictatedFindingKind.caries), states: child).caution,
        ChartCaution.toothAbsent,
      );
      expect(
        propose(_said('35', DictatedFindingKind.caries), states: child).caution,
        ChartCaution.toothUnerupted,
      );
    });
  });

  group('ChartReview', () {
    ChartReview review(List<DictatedFinding> dictated) => ChartReview(
      dictated: dictated,
      states: {...adult, _t('18'): ToothState.missing},
      onChart: const [],
    );

    test('rows the chart speaks against start unticked, and can be ticked', () {
      final r = review([
        _said('36', DictatedFindingKind.caries),
        _said('18', DictatedFindingKind.caries),
      ]);
      expect([r.isTicked(0), r.isTicked(1)], [isTrue, isFalse]);
      expect(r.approved.map((f) => f.tooth.fdi), ['36']);
      r.tick(1, ticked: true);
      expect(r.approved.map((f) => f.tooth.fdi), ['36', '18']);
      r.tick(0, ticked: false);
      expect(r.approved.map((f) => f.tooth.fdi), ['18']);
      expect(r.correctedTeeth, 0);
    });

    test('a corrected tooth is checked afresh and counted', () {
      final r = review([_said('18', DictatedFindingKind.caries, said: 'deep')]);
      expect(r.isTicked(0), isFalse);
      r.setTooth(0, _t('17'));
      expect(r.isTicked(0), isTrue);
      expect(r.proposal(0).dictated.said, 'deep');
      expect(r.approved.single.tooth, _t('17'));
      expect(r.correctedTeeth, 1);
      // Back onto the tooth the chart has as missing: unticked again, and
      // no longer a correction.
      r.setTooth(0, _t('18'));
      expect(r.isTicked(0), isFalse);
      r.tick(0, ticked: true);
      expect(r.correctedTeeth, 0);
    });

    test('two ticked rows for one tooth and kind are written once', () {
      final r = review([
        _said('36', DictatedFindingKind.caries, said: 'first'),
        _said('37', DictatedFindingKind.caries, said: 'second'),
        _said('36', DictatedFindingKind.fracture),
      ]);
      r.setTooth(1, _t('36'));
      expect(
        [for (final f in r.approved) '${f.tooth.fdi} ${f.kind.name} ${f.said}'],
        ['36 caries second', '36 fracture '],
      );
    });

    test('no findings, nothing to review', () {
      expect(ChartReview.none().isEmpty, isTrue);
      expect(ChartReview.none().approved, isEmpty);
    });
  });
}
