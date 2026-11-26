import 'package:ampdent_core/ampdent_core.dart';
import 'package:meta/meta.dart';

import 'case_draft.dart';

/// A dictated drug found in the clinic's drug list.
@immutable
class DrugMatch {
  /// Creates a match.
  const DrugMatch({required this.drug, required this.strengthDiffers});

  /// The drug-list entry.
  final Drug drug;

  /// The dentist said a strength and the list entry has another one. Such a
  /// line is never carried into a prescription by itself: the dentist picks
  /// the drug.
  final bool strengthDiffers;
}

String _normalise(String text) => text
    .toLowerCase()
    .replaceAll(RegExp('[^a-z0-9]+'), ' ')
    .trim()
    .replaceAll(RegExp(' +'), ' ');

/// Digits and unit letters of a strength without spaces: `500 mg` and
/// `500mg` compare equal, `500 mg + 125 mg` becomes `500mg125mg`.
String _strengthKey(String text) =>
    text.toLowerCase().replaceAll(RegExp('[^a-z0-9.]+'), '');

/// Words long enough to tell drugs apart.
const int _stemLength = 6;

bool _sameWord(String a, String b) {
  if (a == b) return true;
  if (a.length < _stemLength || b.length < _stemLength) return false;
  return a.substring(0, _stemLength) == b.substring(0, _stemLength);
}

/// Words that join the parts of a combination when it is said aloud.
const Set<String> _joiningWords = {'and', 'with', 'plus'};

/// Whether every word of [said] is a word of [name] (`amoxicillin
/// clavulanate` against `Amoxicillin + Clavulanic acid`).
bool _wordsWithin(String said, String name) {
  final nameWords = name.split(' ');
  final saidWords = said
      .split(' ')
      .where((w) => w.length > 2 && !_joiningWords.contains(w))
      .toList();
  if (saidWords.isEmpty) return false;
  return saidWords.every((w) => nameWords.any((n) => _sameWord(w, n)));
}

/// Whether a brand of [drug] is [said]: the same name when [exact], else
/// one that starts with the other (`dolo` for `Dolo 650`).
bool _brandMatches(String said, Drug drug, {required bool exact}) {
  for (final brand in drug.brandNames) {
    final b = _normalise(brand);
    if (b.isEmpty) continue;
    if (exact ? b == said : b.startsWith('$said ') || said.startsWith('$b ')) {
      return true;
    }
  }
  return false;
}

/// Finds the drug-list entry for a dictated [line], or null when none or
/// more than one fits: a wrong drug on a prescription is worse than asking
/// the dentist to pick. The generic name is tried first (exactly, then word
/// by word for combinations), then brand names (the exact brand before one
/// that only starts the same, so `Zerodol-P` is not `Zerodol`). Among
/// entries of the same generic the one with the dictated strength wins.
DrugMatch? matchDictatedDrug(DictatedRxLine line, List<Drug> drugs) {
  final said = _normalise(line.drug);
  if (said.isEmpty) return null;
  final active = drugs.where((d) => d.isActive).toList();

  var candidates = active
      .where((d) => _normalise(d.genericName) == said)
      .toList();
  if (candidates.isEmpty) {
    candidates = active
        .where((d) => _wordsWithin(said, _normalise(d.genericName)))
        .toList();
  }
  for (final exact in [true, false]) {
    if (candidates.isNotEmpty) break;
    candidates = active
        .where((d) => _brandMatches(said, d, exact: exact))
        .toList();
  }
  if (candidates.isEmpty) return null;

  final generics = {for (final d in candidates) _normalise(d.genericName)};
  if (generics.length > 1) return null;

  final strength = line.strength;
  if (strength == null) {
    return DrugMatch(drug: candidates.first, strengthDiffers: false);
  }
  final wanted = _strengthKey(strength);
  for (final d in candidates) {
    if (_strengthKey(d.strength) == wanted) {
      return DrugMatch(drug: d, strengthDiffers: false);
    }
  }
  return DrugMatch(drug: candidates.first, strengthDiffers: true);
}
