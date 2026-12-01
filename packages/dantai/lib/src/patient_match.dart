/// Finding the file for a dictation that was started without one: which of
/// the clinic's patients a name said aloud can mean.
///
/// It runs on the phone over the names on file and only ever offers
/// patients to choose from. The dentist picks; nothing here picks for them,
/// because recognition mishears names and two patients can share one.
library;

import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'patient_check.dart';

/// A patient on file, as far as the search needs it.
typedef NamedPatient = ({String id, String name});

/// The patients a name said aloud can mean.
@immutable
class PatientMatches {
  /// Creates a result.
  const PatientMatches({
    this.ids = const [],
    this.similarOnly = false,
    this.more = 0,
  });

  /// Ids of the patients offered, best first.
  final List<String> ids;

  /// No name on file agrees with what was said; [ids] are names that are
  /// one letter away or share a part, which is what a misheard name looks
  /// like.
  final bool similarOnly;

  /// Further matches of the same kind that were not listed.
  final int more;

  /// Whether nobody on file fits.
  bool get isEmpty => ids.isEmpty;
}

/// Letters two parts of a name may differ by and still be offered as a
/// look-alike (`Ramesh`, `Rakesh`).
const int _closeDistance = 1;

/// Shortest part that is compared loosely: any two short names are a letter
/// apart.
const int _closeMinLength = 4;

/// The patients among [patients] that the name [said] can mean, at most
/// [limit]. Those whose name agrees with it ([namesAgree]) come first, the
/// fuller agreement ahead; only when none agrees are look-alikes offered
/// instead. Within a kind the order of [patients] is kept, so pass the
/// recently seen first.
PatientMatches matchPatients(
  String said,
  Iterable<NamedPatient> patients, {
  int limit = 5,
}) {
  final saidParts = nameParts(said);
  if (saidParts.isEmpty) return const PatientMatches();
  final same = <(String, int)>[];
  final similar = <(String, int)>[];
  for (final patient in patients) {
    final fileParts = nameParts(patient.name);
    if (fileParts.isEmpty) continue;
    if (namesAgree(said, patient.name) ?? false) {
      same.add((patient.id, saidParts.intersection(fileParts).length));
      continue;
    }
    if (same.isNotEmpty) continue;
    final close = [
      for (final s in saidParts)
        if (fileParts.any((f) => _close(s, f))) s,
    ].length;
    if (close > 0) similar.add((patient.id, close));
  }
  final found = same.isNotEmpty ? same : similar;
  // A stable sort: equal scores keep the order they came in.
  final ranked = [
    for (var score = saidParts.length; score > 0; score--)
      for (final f in found)
        if (math.min(f.$2, saidParts.length) == score) f.$1,
  ];
  return PatientMatches(
    ids: ranked.take(limit).toList(),
    similarOnly: same.isEmpty && similar.isNotEmpty,
    more: math.max(0, ranked.length - limit),
  );
}

bool _close(String a, String b) {
  if (a == b) return true;
  if (math.min(a.length, b.length) < _closeMinLength) return false;
  return _distance(a, b) <= _closeDistance;
}

/// Edit distance between [a] and [b] (insert, delete or change a letter).
int _distance(String a, String b) {
  if ((a.length - b.length).abs() > _closeDistance) return _closeDistance + 1;
  var previous = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final current = [i, ...List.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      current[j] = math.min(
        math.min(current[j - 1] + 1, previous[j] + 1),
        previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    previous = current;
  }
  return previous.last;
}
