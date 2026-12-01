/// The wrong-file check: who the dentist named while dictating, compared
/// with the patient file the dictation is about to be saved to.
///
/// The comparison runs on the phone. The server returns the name and age it
/// heard in the transcript ([SpokenIdentity]); the name on file never leaves
/// the device.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:meta/meta.dart';

/// Keys of the `spoken` object the server returns, in order. Checked against
/// `supabase/functions/_shared/dantai_contract.json`.
const List<String> spokenIdentityKeys = ['name', 'ageYears', 'sex', 'phone'];

/// What the dentist said about who the patient is. Every part is null when
/// the dictation did not say it.
@immutable
class SpokenIdentity {
  /// Creates the value.
  const SpokenIdentity({this.name, this.ageYears, this.sex, this.phone});

  /// Parses the server's `spoken` object; anything malformed is dropped.
  factory SpokenIdentity.fromJson(Map<String, Object?> json) {
    final name = json['name'];
    final age = json['ageYears'];
    final sex = json['sex'];
    final phone = json['phone'];
    final text = name is String ? name.trim() : '';
    return SpokenIdentity(
      name: text.isEmpty ? null : text,
      ageYears: age is num && age >= 0 && age <= maxAgeYears
          ? age.floor()
          : null,
      sex: switch (sex) {
        'male' => Sex.male,
        'female' => Sex.female,
        'other' => Sex.other,
        _ => null,
      },
      phone: phone is String && _mobile.hasMatch(phone) ? phone : null,
    );
  }

  /// Oldest age taken as said; anything above is a misheard number.
  static const int maxAgeYears = 120;

  /// An Indian mobile number without the country code.
  static final RegExp _mobile = RegExp(r'^[6-9][0-9]{9}$');

  /// The patient's name as said, in Latin letters.
  final String? name;

  /// The patient's age in whole years as said.
  final int? ageYears;

  /// The patient's sex, only when it was said as a word.
  final Sex? sex;

  /// The patient's mobile number as said: ten digits, no country code.
  /// Used only to fill a new patient's form, where the dentist checks it.
  final String? phone;

  /// Whether the dictation said nothing about who the patient is.
  bool get isEmpty =>
      name == null && ageYears == null && sex == null && phone == null;

  /// `Ramesh, 32`, `Ramesh` or `age 32`; empty when neither was said.
  String get label => switch ((name, ageYears)) {
    (final n?, final a?) => '$n, $a',
    (final n?, null) => n,
    (null, final a?) => 'age $a',
    (null, null) => '',
  };

  /// JSON, as the server sends it.
  Map<String, Object?> toJson() => {
    'name': name,
    'ageYears': ageYears,
    'sex': sex?.name,
    'phone': phone,
  };

  @override
  bool operator ==(Object other) =>
      other is SpokenIdentity &&
      other.name == name &&
      other.ageYears == ageYears &&
      other.sex == sex &&
      other.phone == phone;

  @override
  int get hashCode => Object.hash(name, ageYears, sex, phone);

  @override
  String toString() => 'SpokenIdentity($label)';
}

/// A part of the identity that differs.
enum PatientCheckPart {
  /// The name said is not the name on file.
  name,

  /// The age said is more than a year from the age on file.
  age,
}

/// The dictation names someone other than the patient whose file is open.
@immutable
class PatientMismatch {
  /// Creates a mismatch.
  const PatientMismatch({
    required this.spoken,
    required this.fileName,
    required this.fileAgeYears,
    required this.parts,
  });

  /// What was said.
  final SpokenIdentity spoken;

  /// Name on the open file.
  final String fileName;

  /// Age on the open file in whole years, when known.
  final int? fileAgeYears;

  /// What differs; never empty.
  final Set<PatientCheckPart> parts;

  /// `Ramesh Kumar, 34` or `Ramesh Kumar`.
  String get fileLabel =>
      fileAgeYears == null ? fileName : '$fileName, $fileAgeYears';

  /// Names of [parts] in a fixed order, for the audit entry.
  List<String> get partNames => [
    for (final p in PatientCheckPart.values)
      if (parts.contains(p)) p.name,
  ];
}

/// Years the age said may differ from the age on file: a birthday since the
/// file was opened, or an age rounded in speech.
const int patientCheckAgeTolerance = 1;

/// Compares what was said with the open file ([fileName], [fileAgeYears]).
/// Returns null when they agree, when nothing was said, or when a part
/// cannot be compared (a name in another script, an age not on file). It
/// is a prompt to look, not proof either way: recognition mishears names,
/// and two patients can share one.
PatientMismatch? patientMismatch(
  SpokenIdentity spoken, {
  required String fileName,
  required int? fileAgeYears,
}) {
  final said = spoken.name;
  final age = spoken.ageYears;
  final parts = <PatientCheckPart>{
    if (said != null && namesAgree(said, fileName) == false)
      PatientCheckPart.name,
    if (age != null &&
        fileAgeYears != null &&
        (age - fileAgeYears).abs() > patientCheckAgeTolerance)
      PatientCheckPart.age,
  };
  if (parts.isEmpty) return null;
  return PatientMismatch(
    spoken: spoken,
    fileName: fileName,
    fileAgeYears: fileAgeYears,
    parts: parts,
  );
}

/// Words that are not part of a name.
const Set<String> _titles = {
  'mr',
  'mrs',
  'ms',
  'miss',
  'mister',
  'dr',
  'doctor',
  'master',
  'baby',
  'smt',
  'shri',
  'sri',
  'kumari',
};

List<String> _words(String name) => [
  for (final w in name.toLowerCase().split(RegExp('[^a-z]+')))
    if (w.isNotEmpty) w,
];

/// One spelling for the usual ways an Indian name is written in Latin
/// letters: `Sailendra` and `Shailendra`, `Laxmi` and `Lakshmi`, `Geetha`
/// and `Gita`, `Vijay` and `Vijai`, `Mohammed` and `Mohamed`. Names that
/// differ by a letter (`Ramesh`, `Rakesh`) stay apart.
String foldName(String word) => word
    .toLowerCase()
    .replaceAll(RegExp('[^a-z]'), '')
    .replaceAll('ph', 'f')
    .replaceAllMapped(RegExp('([bcdgjkpst])h'), (m) => m[1]!)
    .replaceAll('ee', 'i')
    .replaceAll('oo', 'u')
    .replaceAll('aa', 'a')
    .replaceAll('w', 'v')
    .replaceAll('x', 'ks')
    .replaceAll('y', 'i')
    .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);

/// The name [said] as a first name and the rest, for a new patient's form:
/// `Mrs Sunita Rao` is `Sunita` and `Rao`, `Ramesh` is `Ramesh` and nothing.
/// Titles in front are dropped; the spelling is kept as said.
({String first, String last}) splitName(String said) {
  final words = [
    for (final w in said.trim().split(RegExp(r'\s+')))
      if (w.isNotEmpty) w,
  ];
  bool isTitle(String w) =>
      _titles.contains(w.toLowerCase().replaceAll(RegExp('[^a-z]'), ''));
  final named = words.skipWhile(isTitle).toList();
  final kept = named.isEmpty ? words : named;
  if (kept.isEmpty) return (first: '', last: '');
  return (first: kept.first, last: kept.skip(1).join(' '));
}

/// The parts of [name] that identify a person, each in its folded spelling
/// ([foldName]): no titles, no initials, nothing that is not in Latin
/// letters.
Set<String> nameParts(String name) => {
  for (final w in _words(name))
    if (w.length > 1 && !_titles.contains(w)) foldName(w),
};

/// Whether the name [said] and the name [onFile] can be the same person's:
/// they share a part and one holds nothing the other contradicts, so
/// `Ramesh` agrees with `Ramesh Kumar` and `R. Kumar`, while `Ramesh Kumar`
/// does not agree with `Suresh Kumar`. Spelling variants count as equal
/// ([foldName]); titles and initials are never a reason to disagree. Null
/// when either has no part in Latin letters to compare.
bool? namesAgree(String said, String onFile) {
  final saidWords = _words(said);
  final fileWords = _words(onFile);
  Set<String> initials(List<String> words) => {
    for (final w in words)
      if (w.length == 1) w,
  };
  final s = nameParts(said);
  final f = nameParts(onFile);
  if (s.isEmpty || f.isEmpty) return null;
  if (s.intersection(f).isEmpty) {
    // One name written as two words on one side: Sri Lakshmi, Srilakshmi.
    return foldName(saidWords.join()) == foldName(fileWords.join());
  }
  bool covered(String part, Set<String> letters) =>
      letters.any(part.startsWith);
  final onlySaid = s
      .difference(f)
      .where((p) => !covered(p, initials(fileWords)));
  final onlyOnFile = f
      .difference(s)
      .where((p) => !covered(p, initials(saidWords)));
  return onlySaid.isEmpty || onlyOnFile.isEmpty;
}
