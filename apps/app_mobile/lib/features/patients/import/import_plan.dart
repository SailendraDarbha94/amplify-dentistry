import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/foundation.dart';

import 'import_field.dart';
import 'import_strings.dart';
import 'import_values.dart';
import 'sheet_text.dart';

/// A pasted list: its columns and its rows.
@immutable
class ImportSheet {
  const ImportSheet._(this.headings, this.rows, this.numbers);

  /// Reads pasted [text]; null when there is no row of patients in it. A
  /// first row with a mobile number in it is a patient, not the headings.
  static ImportSheet? read(String text) {
    final all = parseSheet(text).indexed.where((r) => r.$2.any(_filled));
    if (all.isEmpty) return null;
    final first = all.first.$2;
    final bare = first.any((c) => readMobiles(c).isNotEmpty);
    final patients = all.skip(bare ? 0 : 1).toList();
    if (patients.isEmpty) return null;
    return ImportSheet._(
      bare ? [for (var i = 1; i <= first.length; i++) 'Column $i'] : first,
      [for (final (_, row) in patients) row],
      [for (final (i, _) in patients) i + 1],
    );
  }

  static bool _filled(String cell) => cell.isNotEmpty;

  /// Column headings, made up when the list has none.
  final List<String> headings;

  /// Rows under the headings.
  final List<List<String>> rows;

  /// Number of each of [rows], counting the headings and any empty rows, as
  /// the spreadsheet shows it when the list starts at its top.
  final List<int> numbers;

  /// The first filled cell of [column], to show what it holds.
  String sample(int column) => rows
      .map((r) => r[column])
      .firstWhere((c) => c.isNotEmpty, orElse: () => '');
}

/// A row, or a cell of it, that could not be brought in.
@immutable
class ImportNote {
  /// Creates the note.
  const ImportNote(this.row, this.who, this.text);

  /// Row number in the list.
  final int row;

  /// Name in the row; empty when there is none.
  final String who;

  /// What is wrong with it.
  final String text;
}

/// What bringing in a list would do, worked out before anything is saved.
@immutable
class ImportPlan {
  const ImportPlan._({
    required this.patients,
    required this.alreadyHere,
    required this.duesNotAdded,
    required this.skipped,
    required this.leftOut,
    required this.sharedMobile,
    required this.withoutAge,
    required this.childrenWithoutGuardian,
  });

  /// Reads every row of [sheet] with [fields] saying what each column holds.
  /// [existing] are the clinic's patients, inactive ones too: a row with the
  /// same name and mobile as one of them, or as an earlier row, is not
  /// brought in again, so a list can be pasted twice without harm.
  factory ImportPlan.of(
    ImportSheet sheet,
    List<ImportField?> fields, {
    required String clinicId,
    required Iterable<Patient> existing,
    required DateTime now,
  }) {
    final column = {for (final (i, f) in fields.indexed) ?f: i};
    DateOrder orderOf(ImportField field) => dateOrderOf([
      if (column[field] case final i?) ...sheet.rows.map((r) => r[i]),
    ]);
    final reader = _RowReader(
      column: column,
      birthOrder: orderOf(ImportField.dateOfBirth),
      visitOrder: orderOf(ImportField.registeredOn),
      clinicId: clinicId,
      now: now,
    );
    final byPhone = <String, List<Patient>>{};
    for (final p in existing) {
      for (final phone in {p.phone, ?p.altPhone}) {
        (byPhone[phone] ??= []).add(p);
      }
    }
    final seen = {
      for (final p in existing) ...[
        _key(p.displayName, p.phone),
        for (final other in [?p.altPhone]) _key(p.displayName, other),
      ],
    };
    final patients = <OldPatient>[];
    final skipped = <ImportNote>[];
    final shared = <ImportNote>[];
    var alreadyHere = 0;
    var duesNotAdded = const Money.zero();
    for (final (i, row) in sheet.rows.indexed) {
      final read = reader.read(row, sheet.numbers[i], skipped);
      if (read == null) continue;
      final onPhone = byPhone[read.patient.phone] ?? const <Patient>[];
      final file = _oldNumberOf(read.patient);
      final sameFile =
          file != null && onPhone.any((p) => _oldNumberOf(p) == file);
      if (!sameFile &&
          seen.add(_key(read.patient.displayName, read.patient.phone))) {
        patients.add(read);
        if (onPhone.isNotEmpty) {
          shared.add(
            ImportNote(
              sheet.numbers[i],
              read.patient.displayName,
              ImportStrings.sameMobileAs(onPhone.first.displayName),
            ),
          );
        }
      } else {
        alreadyHere++;
        duesNotAdded += read.dues;
      }
    }
    return ImportPlan._(
      patients: patients,
      alreadyHere: alreadyHere,
      duesNotAdded: duesNotAdded,
      skipped: skipped,
      leftOut: reader.leftOut,
      sharedMobile: shared,
      withoutAge: patients.where((p) => !p.patient.hasKnownAge).length,
      childrenWithoutGuardian: patients
          .where(
            (p) => p.patient.isMinor(now) && p.patient.requiresGuardian(now),
          )
          .length,
    );
  }

  /// Patients to add, in the order of the list.
  final List<OldPatient> patients;

  /// Rows whose patient the clinic already has, or that repeat a row.
  final int alreadyHere;

  /// Old dues in those rows; they may be on the account already.
  final Money duesNotAdded;

  /// Rows that can't be brought in.
  final List<ImportNote> skipped;

  /// Cells that were not understood; their patient comes in without them.
  final List<ImportNote> leftOut;

  /// Patients to add whose mobile someone already here has under another
  /// name: family, or the same person after a spelling was corrected.
  final List<ImportNote> sharedMobile;

  /// How many of [patients] have neither an age nor a date of birth.
  final int withoutAge;

  /// How many of [patients] are children with no guardian's name and mobile.
  final int childrenWithoutGuardian;

  /// Old dues of all [patients].
  Money get dues => patients.map((p) => p.dues).total;

  /// Name and mobile, without a title, spaces, dots or commas in the name.
  static String _key(String name, String phone) {
    final plain = name
        .toLowerCase()
        .replaceFirst(_title, '')
        .replaceAll(RegExp(r'[\s.,]+'), '');
    return '$plain|$phone';
  }

  /// The line of the notes that keeps the old file number, if there is one.
  static String? _oldNumberOf(Patient p) => p.notes
      ?.split('\n')
      .where((l) => l.startsWith(ImportStrings.oldNumber('')))
      .firstOrNull;
}

/// Mr, Mrs and the like in front of a name.
final RegExp _title = RegExp(
  r'^(mr|mrs|ms|miss|shri|smt)(\.\s*|\s+)(?=\S)',
  caseSensitive: false,
);

class _RowReader {
  _RowReader({
    required this.column,
    required this.birthOrder,
    required this.visitOrder,
    required this.clinicId,
    required this.now,
  });

  final Map<ImportField, int> column;
  final DateOrder birthOrder;
  final DateOrder visitOrder;
  final String clinicId;
  final DateTime now;
  final List<ImportNote> leftOut = [];

  OldPatient? read(List<String> row, int number, List<ImportNote> skipped) {
    String cell(ImportField f) => column[f] == null ? '' : row[column[f]!];
    String? orNull(ImportField f) => cell(f).isEmpty ? null : cell(f);

    var first = cell(ImportField.firstName);
    var last = cell(ImportField.lastName);
    if (first.isEmpty) {
      final words = cell(ImportField.name).replaceFirst(_title, '').split(' ');
      first = words.first;
      last = [...words.skip(1), if (last.isNotEmpty) last].join(' ');
    }
    final who = [first, last].where((s) => s.isNotEmpty).join(' ');
    if (first.isEmpty) {
      skipped.add(ImportNote(number, who, ImportStrings.noName));
      return null;
    }
    final phones = readMobiles(cell(ImportField.phone));
    if (phones.isEmpty) {
      skipped.add(ImportNote(number, who, ImportStrings.noMobile));
      return null;
    }

    final found = <ImportNote>[];
    T? value<T>(ImportField field, T? Function(String) read) {
      final text = cell(field);
      if (text.isEmpty) return null;
      final result = read(text);
      if (result == null) {
        found.add(ImportNote(number, who, ImportStrings.unread(field, text)));
      }
      return result;
    }

    final birth = value(
      ImportField.dateOfBirth,
      (t) => readDate(t, birthOrder, now: now),
    );
    final visit = value(
      ImportField.registeredOn,
      (t) => readDate(t, visitOrder, now: now),
    );
    final age = value(ImportField.age, readAge);
    final sex = value(ImportField.sex, readSex) ?? age?.sex;
    final other = value(
      ImportField.altPhone,
      (t) => readMobiles(t).firstOrNull,
    );
    final guardianPhone = value(
      ImportField.guardianPhone,
      (t) => readMobiles(t).firstOrNull,
    );
    final dues = value(ImportField.dues, readDues) ?? const Money.zero();
    leftOut.addAll(found);
    final oldNumber = cell(ImportField.oldNumber);
    final notes = [
      if (oldNumber.isNotEmpty) ImportStrings.oldNumber(oldNumber),
      ?orNull(ImportField.notes),
    ].join('\n');
    final at = now.toUtc();
    final since = visit?.toUtc() ?? at;
    return (
      patient: Patient(
        id: newId(),
        clinicId: clinicId,
        patientNumber: '',
        firstName: first,
        lastName: last.isEmpty ? null : last,
        phone: phones.first,
        altPhone: other ?? phones.skip(1).firstOrNull,
        email: orNull(ImportField.email),
        dateOfBirth: birth,
        approxAgeYears: birth == null ? age?.years : null,
        ageRecordedAt: birth == null && age != null ? since : null,
        sex: sex ?? Sex.unspecified,
        addressLines: [?orNull(ImportField.address)],
        city: orNull(ImportField.city),
        pincode: orNull(ImportField.pincode),
        guardianName: orNull(ImportField.guardianName),
        guardianPhone: guardianPhone,
        notes: notes.isEmpty ? null : notes,
        createdAt: since,
        updatedAt: at,
      ),
      dues: dues,
    );
  }
}
