/// Where the note still names the tooth a finding was corrected from. The
/// tooth chart follows a correction by itself; the note does not, because
/// its text is the dentist's to change: the same number in it may belong to
/// something else.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/foundation.dart';

/// A finding whose tooth number was corrected on the review page.
@immutable
class ToothCorrection {
  /// Creates a correction.
  const ToothCorrection({required this.from, required this.to});

  /// The tooth as dictated.
  final ToothId from;

  /// The tooth as the dentist left it.
  final ToothId to;

  @override
  bool operator ==(Object other) =>
      other is ToothCorrection && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// Whether [text] names [tooth] by its FDI number, the form dantAI writes
/// teeth in. Digits of a longer number (`2036`, `36.5`) are not a tooth.
bool namesTooth(String text, ToothId tooth) =>
    RegExp('(?<![0-9])(?<![0-9][.])${tooth.storageKey}(?![0-9]|[.][0-9])')
        .hasMatch(text);

/// The sections of [note] (text by section key) that still name the tooth
/// [correction] moved a finding away from, in the note's order.
List<String> sectionsNaming(
  Map<String, String> note,
  ToothCorrection correction,
) => [
  for (final MapEntry(:key, value: text) in note.entries)
    if (namesTooth(text, correction.from)) key,
];
