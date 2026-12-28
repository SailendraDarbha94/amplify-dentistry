/// Reads the cells of an old patient list the way clinics write them. Every
/// reader answers null for text it doesn't understand, never a guess.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_messaging/ampdent_messaging.dart' show PhoneNumbers;

/// Whether a column's all-number dates put the month before the day.
enum DateOrder {
  /// 31/12/1990, as India writes it.
  dayFirst,

  /// 12/31/1990, as a spreadsheet with US settings shows it.
  monthFirst,
}

final RegExp _numbers = RegExp(
  r'^(\d{1,2})[/.\- ](\d{1,2})[/.\- ](\d{4}|\d\d)$',
);
final RegExp _yearFirst = RegExp(r'^(\d{4})[/.\-](\d{1,2})[/.\-](\d{1,2})');
final RegExp _named = RegExp(
  r'^(\d{1,2})[/.\- ]*([A-Za-z]{3})[A-Za-z]*[/.,\- ]*(\d{4}|\d\d)$',
);
const String _months = 'janfebmaraprmayjunjulaugsepoctnovdec';

/// Month first only when a date in the column can't be read day first and
/// none says otherwise.
DateOrder dateOrderOf(Iterable<String> cells) {
  var dayFirst = false;
  var monthFirst = false;
  for (final cell in cells) {
    final m = _numbers.firstMatch(_withoutTime(cell));
    if (m == null) continue;
    if (int.parse(m[1]!) > 12) dayFirst = true;
    if (int.parse(m[2]!) > 12) monthFirst = true;
  }
  return monthFirst && !dayFirst ? DateOrder.monthFirst : DateOrder.dayFirst;
}

String _withoutTime(String cell) =>
    cell.trim().replaceFirst(RegExp(r'[ T]\d{1,2}:\d\d.*$'), '');

/// A date not after [now] and within the 120 years before it, as UTC
/// midnight of that day.
DateTime? readDate(String cell, DateOrder order, {required DateTime now}) {
  final text = _withoutTime(cell);
  final int year;
  final int month;
  final int day;
  if (_yearFirst.firstMatch(text) case final m?) {
    (year, month, day) = (int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  } else if (_named.firstMatch(text) case final m?) {
    final at = _months.indexOf(m[2]!.toLowerCase());
    if (at < 0 || at % 3 != 0) return null;
    (year, month, day) = (_year(m[3]!, now), at ~/ 3 + 1, int.parse(m[1]!));
  } else if (_numbers.firstMatch(text) case final m?) {
    final (first, second) = (int.parse(m[1]!), int.parse(m[2]!));
    final dayFirst = order == DateOrder.dayFirst;
    year = _year(m[3]!, now);
    month = dayFirst ? second : first;
    day = dayFirst ? first : second;
  } else {
    return null;
  }
  final date = DateTime.utc(year, month, day);
  // DateTime rolls 31 April over to 1 May.
  if (date.month != month || date.day != day) return null;
  return date.isAfter(now) || year < now.year - 120 ? null : date;
}

/// Two digits mean the latest such year that is not in the future.
int _year(String digits, DateTime now) {
  final n = int.parse(digits);
  if (digits.length == 4) return n;
  final century = now.year ~/ 100 * 100;
  return century + n > now.year ? century - 100 + n : century + n;
}

/// Age in years, and the sex when the cell holds both.
typedef AgeCell = ({num years, Sex? sex});

/// `35`, `35 yrs`, `8 months` or `35/M`; 0 to 120.
AgeCell? readAge(String cell) {
  final text = cell.trim().toLowerCase();
  final both = RegExp(r'^(.+?)\s*/\s*([a-z]+)$').firstMatch(text);
  final sex = both == null ? null : readSex(both[2]!);
  final m = RegExp(
    r'^(\d{1,3}(?:\.\d+)?)\s*(y|yr|yrs|year|years|mon|mth|mths|month|months)?\.?$',
  ).firstMatch(sex == null ? text : both![1]!);
  if (m == null) return null;
  final n = num.parse(m[1]!);
  final years = (m[2] ?? '').startsWith('m')
      ? double.parse((n / 12).toStringAsFixed(2))
      : n;
  return years > 120 ? null : (years: years, sex: sex);
}

/// `M`, `Male`, `F`, `Female`, `Other` and the like.
Sex? readSex(String cell) => switch (cell.trim().toLowerCase()) {
  'm' || 'male' || 'man' || 'boy' => Sex.male,
  'f' || 'female' || 'woman' || 'girl' => Sex.female,
  'o' || 'other' || 'others' || 't' || 'transgender' => Sex.other,
  _ => null,
};

/// The Indian mobiles in a cell, in order, as stored; `98765 43210 / 91234
/// 56789` holds two.
List<String> readMobiles(String cell) => [
  for (final part in cell.split(RegExp(r'[/,;&]|\bor\b')))
    // A number cell copied as `9876543210.0`.
    if (PhoneNumbers.tryNormaliseIndian(part.replaceFirst(_decimals, ''))
        case final one?)
      one
    else
      // Two with only a space or a line break between them.
      for (final m in _mobile.allMatches(part))
        ?PhoneNumbers.tryNormaliseIndian(m[0]!),
];

final RegExp _decimals = RegExp(r'\.0+$');
final RegExp _mobile = RegExp(
  r'(?<!\d)(?:\+?91[ -]?|0)?[6-9]\d{4}[ -]?\d{5}(?!\d)',
);

/// Money still owed: `1,500`, `₹1500.00`, `1500/-`; an empty cell, a dash or
/// `nil` is nothing. Null for a minus amount too, since lists use it both
/// ways.
Money? readDues(String cell) {
  final text = cell.trim().toLowerCase().replaceFirst(RegExp(r'/-$'), '');
  if (const {'', '-', 'nil', 'no', 'none', 'paid'}.contains(text)) {
    return const Money.zero();
  }
  if (text.length > 15) return null;
  final amount = Money.tryParse(text.replaceFirst(RegExp(r'^(rs\.?|inr)'), ''));
  return amount == null || amount.isNegative ? null : amount;
}
