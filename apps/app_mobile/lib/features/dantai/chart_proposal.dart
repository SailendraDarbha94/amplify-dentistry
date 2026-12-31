import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/chart/chart_mapping.dart';
import 'package:ampdent_mobile/features/chart/chart_strings.dart';
import 'package:ampdent_mobile/features/chart/finding_tab.dart'
    show icd10ForIcdas;
import 'package:flutter/foundation.dart';

import 'kept_dictation.dart';
import 'note_teeth.dart';

/// Why a dictated finding arrives unticked on the review page: what the
/// tooth chart already says about the tooth. The dentist can still tick it.
enum ChartCaution {
  /// The chart has the tooth as missing, extracted or shed.
  toothAbsent,

  /// The chart has the tooth as not erupted.
  toothUnerupted,

  /// The chart has an implant in that position.
  implant,

  /// The tooth already carries an open finding of this kind.
  alreadyOnChart,
}

/// One dictated finding on the review page: what would be written to the
/// tooth chart, and what the chart says against it. Nothing here is saved;
/// a ticked row is written on approval, through the same service the
/// chart's own finding tab uses and with the same wording, so the chart
/// draws the same mark.
@immutable
class ChartProposal {
  /// Creates a proposal.
  const ChartProposal({required this.dictated, this.state, this.caution});

  /// Works out the proposal for [dictated] against the chart: [states] is
  /// the state of every tooth as the chart stands (age defaults included,
  /// see [chartStatesFor]) and [onChart] the patient's findings.
  factory ChartProposal.of(
    DictatedFinding dictated, {
    required Map<ToothId, ToothState> states,
    required Iterable<Finding> onChart,
  }) {
    final state = states[dictated.tooth];
    ChartCaution? caution;
    if (state != null && state.isAbsent) {
      caution = ChartCaution.toothAbsent;
    } else if (state == ToothState.unerupted) {
      caution = ChartCaution.toothUnerupted;
    } else if (state == ToothState.implant) {
      caution = ChartCaution.implant;
    } else if (onChart.any((f) => _sameFinding(f, dictated))) {
      caution = ChartCaution.alreadyOnChart;
    }
    return ChartProposal(dictated: dictated, state: state, caution: caution);
  }

  /// The finding as dictated, on the tooth as the dentist left it.
  final DictatedFinding dictated;

  /// The chart's state for the tooth; null when the chart has none.
  final ToothState? state;

  /// Why the row arrives unticked, or null when nothing speaks against it.
  final ChartCaution? caution;

  /// Whether the row is ticked when the review page opens.
  bool get tickedAtFirst => caution == null;

  /// The finding's description, worded as the chart's finding tab words it.
  String get description => switch (dictated.kind) {
    DictatedFindingKind.caries => ChartStrings.caries,
    DictatedFindingKind.fracture => 'Fractured tooth',
    DictatedFindingKind.mobility =>
      dictated.mobilityGrade == null
          ? 'Mobility'
          : 'Mobility grade ${dictated.mobilityGrade}',
    DictatedFindingKind.missing => 'Missing tooth',
  };

  /// ICD-10 code, where the finding tab gives one. Caries gets the
  /// unspecified code: no depth is read into the dentist's words.
  String? get icd10Code => switch (dictated.kind) {
    DictatedFindingKind.caries => icd10ForIcdas(null),
    DictatedFindingKind.missing => 'K08.1',
    DictatedFindingKind.fracture || DictatedFindingKind.mobility => null,
  };

  /// The dentist's own words, kept as the finding's note when they say
  /// more than [description] does (`deep caries`); null otherwise.
  String? get note {
    final said = dictated.said.trim();
    if (said.isEmpty) return null;
    final known = _words(description).toSet();
    return _words(said).every(known.contains) ? null : said;
  }

  /// Whether approval also sets the tooth's state to missing, as the
  /// finding tab does. A tooth the chart already has as missing, extracted
  /// or shed keeps the state it has.
  bool get setsMissing =>
      dictated.kind == DictatedFindingKind.missing &&
      !(state?.isAbsent ?? false);

  static Iterable<String> _words(String text) => text
      .toLowerCase()
      .split(RegExp('[^a-z0-9]+'))
      .where((word) => word.isNotEmpty);

  /// Whether [f] is an open finding of the dictated kind on the same tooth.
  static bool _sameFinding(Finding f, DictatedFinding dictated) {
    if (f.tooth != dictated.tooth) return false;
    if (f.status != FindingStatus.active &&
        f.status != FindingStatus.existingPrior) {
      return false;
    }
    final text = f.description.toLowerCase();
    return switch (dictated.kind) {
      DictatedFindingKind.caries => findingIsCaries(f),
      DictatedFindingKind.fracture => text.contains('fractur'),
      DictatedFindingKind.mobility => text.contains('mobil'),
      DictatedFindingKind.missing => text.contains('missing'),
    };
  }
}

/// The state of every tooth as the chart stands for a patient of
/// [ageYears]: the recorded [current] states over the defaults for the age.
/// A chart that was never opened has no states recorded yet; opening it
/// seeds exactly these defaults, so a finding is checked against what the
/// dentist would see there.
Map<ToothId, ToothState> chartStatesFor({
  required double ageYears,
  required Map<ToothId, ToothState> current,
}) => {...defaultToothStates(ageYears: ageYears), ...current};

/// The dictated findings as the review page holds them: each on the tooth
/// as the dentist corrected it there, with its tick. A row is ticked at
/// first unless the chart speaks against it ([ChartProposal.caution]).
class ChartReview {
  /// Starts the review of [dictated] against the chart: [states] as
  /// [chartStatesFor] gives them, [onChart] the patient's findings.
  ChartReview({
    required List<DictatedFinding> dictated,
    required Map<ToothId, ToothState> states,
    required Iterable<Finding> onChart,
  }) : _dictated = List.unmodifiable(dictated),
       _rows = [...dictated],
       _states = Map.unmodifiable(states),
       _onChart = List.unmodifiable(onChart) {
    for (var i = 0; i < _rows.length; i++) {
      if (proposal(i).tickedAtFirst) _ticked.add(i);
    }
  }

  /// A review with no findings.
  ChartReview.none()
    : this(dictated: const [], states: const {}, onChart: const []);

  final List<DictatedFinding> _dictated;
  final List<DictatedFinding> _rows;
  final Map<ToothId, ToothState> _states;
  final List<Finding> _onChart;
  final Set<int> _ticked = {};

  /// Puts back what the dentist changed before ([ReviewEdits.findingTeeth]
  /// and [ReviewEdits.findingTicks]). A finding a later draft no longer has
  /// takes its correction with it.
  void restore(ReviewEdits edits) {
    for (var i = 0; i < _rows.length; i++) {
      final key = ReviewEdits.findingKey(_dictated[i]);
      final tooth = ToothId.tryParse(edits.findingTeeth[key] ?? '');
      if (tooth != null) setTooth(i, tooth);
      final ticked = edits.findingTicks[key];
      if (ticked != null) tick(i, ticked: ticked);
    }
  }

  /// The teeth to keep in [ReviewEdits.findingTeeth].
  Map<String, String> get keptTeeth => {
    for (var i = 0; i < _rows.length; i++)
      if (_rows[i].tooth != _dictated[i].tooth)
        ReviewEdits.findingKey(_dictated[i]): _rows[i].tooth.storageKey,
  };

  /// The ticks to keep in [ReviewEdits.findingTicks]: those that are not
  /// what the chart would have them be.
  Map<String, bool> get keptTicks => {
    for (var i = 0; i < _rows.length; i++)
      if (isTicked(i) != proposal(i).tickedAtFirst)
        ReviewEdits.findingKey(_dictated[i]): isTicked(i),
  };

  /// Number of rows.
  int get length => _rows.length;

  /// Whether nothing was dictated for the chart.
  bool get isEmpty => _rows.isEmpty;

  /// Row [i] against the chart.
  ChartProposal proposal(int i) =>
      ChartProposal.of(_rows[i], states: _states, onChart: _onChart);

  /// Whether row [i] is ticked.
  bool isTicked(int i) => _ticked.contains(i);

  /// Ticks or unticks row [i].
  void tick(int i, {required bool ticked}) =>
      ticked ? _ticked.add(i) : _ticked.remove(i);

  /// Moves row [i] to [tooth]. The row is then ticked or not by what the
  /// chart says about that tooth.
  void setTooth(int i, ToothId tooth) {
    if (tooth == _rows[i].tooth) return;
    _rows[i] = _rows[i].onTooth(tooth);
    tick(i, ticked: proposal(i).tickedAtFirst);
  }

  /// The findings to write: the ticked rows, in order. Two ticked rows for
  /// one tooth and kind (a tooth number corrected onto a row that was
  /// already there) are written once, as the later row.
  List<DictatedFinding> get approved {
    final byKey = <(ToothId, DictatedFindingKind), DictatedFinding>{};
    for (var i = 0; i < _rows.length; i++) {
      if (!_ticked.contains(i)) continue;
      final key = (_rows[i].tooth, _rows[i].kind);
      byKey.remove(key);
      byKey[key] = _rows[i];
    }
    return byKey.values.toList();
  }

  /// The correction made to row [i]'s tooth, or null when it is on the
  /// tooth that was dictated.
  ToothCorrection? correction(int i) => _rows[i].tooth == _dictated[i].tooth
      ? null
      : ToothCorrection(from: _dictated[i].tooth, to: _rows[i].tooth);

  /// Every correction made, ticked rows or not: a finding that will not go
  /// on the chart was still dictated for another tooth than it is on.
  Set<ToothCorrection> get corrections => {
    for (var i = 0; i < _rows.length; i++) ?correction(i),
  };

  /// How many ticked rows are on another tooth than the one dictated.
  int get correctedTeeth => [
    for (final i in _ticked)
      if (_rows[i].tooth != _dictated[i].tooth) i,
  ].length;
}
