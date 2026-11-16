/// The highest number already present in a local table, used as a floor by
/// the minting counters (packages/data/README.md, "Numbering").
///
/// A counter can restart while the numbers it minted earlier are still in
/// the clinic: a phone that adopted the clinic has the other phones' rows
/// but none of their counters, a phone that discarded its local data keeps
/// its device id and device code, and two phones can share a device code.
/// Minting above the highest number the local tables already hold keeps a
/// new number off every row this phone has seen, which after the adopt pull
/// is every row on the server.
library;

import 'package:drift/drift.dart';

import '../../db/app_database.dart';

/// Escapes [text] for use as a literal inside a SQLite GLOB pattern.
String globLiteral(String text) =>
    text.replaceAllMapped(RegExp(r'[*?\[]'), (m) => '[${m[0]}]');

/// GLOB pattern for one decimal digit.
const String globDigit = '[0-9]';

/// Highest N among the [column] values of [table] in [clinicId] that are
/// exactly [headGlob] followed by one to nine digits (a longer run of
/// digits cannot be a number the counters mint), or 0 when none is. Rows of
/// every status count: clinical rows are never deleted, so their numbers
/// stay taken. [headLength] is the number of characters [headGlob] matches.
Future<int> highestNumber(
  AppDatabase db, {
  required String table,
  required String column,
  required String clinicId,
  required String headGlob,
  required int headLength,
}) async {
  final row = await db
      .customSelect(
        'SELECT MAX(CAST(SUBSTR("$column", ?) AS INTEGER)) AS n '
        'FROM "$table" '
        'WHERE clinic_id = ? AND "$column" GLOB ? AND "$column" NOT GLOB ? '
        'AND LENGTH("$column") <= ?',
        variables: [
          Variable.withInt(headLength + 1),
          Variable.withString(clinicId),
          Variable.withString('$headGlob$globDigit*'),
          Variable.withString('$headGlob*[^0-9]*'),
          Variable.withInt(headLength + 9),
        ],
      )
      .getSingle();
  return row.read<int?>('n') ?? 0;
}

/// Highest N among [numbers] that are exactly [head] followed by one to
/// nine digits (as [highestNumber] counts them), or 0.
int highestIn(Iterable<String> numbers, String head) {
  final pattern = RegExp('^${RegExp.escape(head)}([0-9]{1,9})\$');
  var best = 0;
  for (final n in numbers) {
    final m = pattern.firstMatch(n);
    if (m == null) continue;
    final v = int.parse(m.group(1)!);
    if (v > best) best = v;
  }
  return best;
}
