import 'package:ampdent_core/ampdent_core.dart';
import 'package:meta/meta.dart';

/// Findings a dictation may put on the tooth chart: the ones the chart
/// draws a mark for. Anything else the dentist says stays in the note.
enum DictatedFindingKind {
  /// Decay of the tooth.
  caries,

  /// The tooth is fractured.
  fracture,

  /// The tooth is mobile.
  mobility,

  /// The tooth is not in the mouth.
  missing;

  /// The kind named [name], or null.
  static DictatedFindingKind? tryParse(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }

  /// Whether the chart records surfaces for this kind.
  bool get takesSurfaces => this == caries || this == fracture;
}

/// Names of [DictatedFindingKind], as the server sends them.
final List<String> dictatedFindingKinds = [
  for (final kind in DictatedFindingKind.values) kind.name,
];

/// Surface names a dictated finding may carry, with the canonical face each
/// one is stored as. `incisal` is the occlusal face of a front tooth,
/// `labial` and `buccal` are the facial face, `palatal` the lingual one, and
/// `cervical` is a Class V lesion.
const Map<String, ToothSurface> dictatedSurfaces = {
  'mesial': ToothSurface.mesial,
  'distal': ToothSurface.distal,
  'occlusal': ToothSurface.occlusal,
  'incisal': ToothSurface.occlusal,
  'buccal': ToothSurface.facial,
  'labial': ToothSurface.facial,
  'lingual': ToothSurface.lingual,
  'palatal': ToothSurface.lingual,
  'cervical': ToothSurface.classV,
};

/// Most findings one draft carries; the server cuts its list to this.
const int maxDictatedFindings = 40;

/// Longest [DictatedFinding.said] that is kept, in characters.
const int maxDictatedSaidLength = 120;

/// The name a canonical face is written back as: the first of
/// [dictatedSurfaces] that means it.
String? _surfaceName(ToothSurface surface) {
  for (final entry in dictatedSurfaces.entries) {
    if (entry.value == surface) return entry.key;
  }
  return null;
}

/// A finding the dentist stated for one tooth, as dictated: the tooth, what
/// it is, and the dentist's own words for it. Nothing here is worked out:
/// no surface and no grade that was not said.
@immutable
class DictatedFinding {
  /// Creates a finding.
  const DictatedFinding({
    required this.tooth,
    required this.kind,
    this.said = '',
    this.surfaces = const SurfaceSet.empty(),
    this.mobilityGrade,
  });

  /// Parses a finding; null when the tooth is not a two-digit FDI number or
  /// the kind is not one of [DictatedFindingKind]: a mark on the wrong tooth
  /// is worse than none. Surfaces are kept only for caries and a fracture,
  /// a grade only for mobility and only 1 to 3.
  static DictatedFinding? fromJson(Map<String, Object?> json) {
    final rawTooth = json['tooth'];
    final tooth = rawTooth is String ? ToothId.tryParse(rawTooth) : null;
    final kind = DictatedFindingKind.tryParse(json['kind']);
    if (tooth == null || tooth.isSupernumerary || kind == null) return null;
    final rawSaid = json['said'];
    final said = rawSaid is String ? rawSaid.trim() : '';
    final rawSurfaces = json['surfaces'];
    final grade = json['grade'];
    return DictatedFinding(
      tooth: tooth,
      kind: kind,
      said: said.length > maxDictatedSaidLength
          ? said.substring(0, maxDictatedSaidLength)
          : said,
      surfaces: kind.takesSurfaces && rawSurfaces is List
          ? SurfaceSet([
              for (final name in rawSurfaces) ?dictatedSurfaces[name],
            ])
          : const SurfaceSet.empty(),
      mobilityGrade:
          kind == DictatedFindingKind.mobility &&
              grade is int &&
              grade >= 1 &&
              grade <= 3
          ? grade
          : null,
    );
  }

  /// The tooth (FDI).
  final ToothId tooth;

  /// What was found.
  final DictatedFindingKind kind;

  /// The dentist's words for it (`deep caries`), without the tooth number.
  /// Empty when the server sent none.
  final String said;

  /// Surfaces the dentist named; empty when none was said.
  final SurfaceSet surfaces;

  /// Mobility grade as said, 1 to 3; null when no grade was said.
  final int? mobilityGrade;

  /// The same finding on another [tooth], for a number the dentist
  /// corrected.
  DictatedFinding onTooth(ToothId tooth) => DictatedFinding(
    tooth: tooth,
    kind: kind,
    said: said,
    surfaces: surfaces,
    mobilityGrade: mobilityGrade,
  );

  /// JSON form, readable by [fromJson].
  Map<String, Object?> toJson() => {
    'tooth': tooth.fdi,
    'kind': kind.name,
    'said': said,
    'surfaces': [
      for (final surface in surfaces.surfaces) ?_surfaceName(surface),
    ],
    'grade': mobilityGrade,
  };

  @override
  bool operator ==(Object other) =>
      other is DictatedFinding &&
      other.tooth == tooth &&
      other.kind == kind &&
      other.said == said &&
      other.surfaces == surfaces &&
      other.mobilityGrade == mobilityGrade;

  @override
  int get hashCode => Object.hash(tooth, kind, said, surfaces, mobilityGrade);
}
