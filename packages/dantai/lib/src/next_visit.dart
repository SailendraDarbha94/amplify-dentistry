import 'package:meta/meta.dart';

/// Units of a dictated interval ("in one week"), as the server sends them.
enum NextVisitUnit {
  /// Days.
  days(730),

  /// Weeks.
  weeks(104),

  /// Calendar months.
  months(24);

  const NextVisitUnit(this.maxCount);

  /// The longest interval kept in this unit: two years.
  final int maxCount;
}

/// Names of [NextVisitUnit], as the server sends them.
final List<String> nextVisitUnits = [
  for (final unit in NextVisitUnit.values) unit.name,
];

/// Days of the week as the server sends them, Monday first: the position
/// plus one is the day's [DateTime.weekday].
const List<String> nextVisitWeekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

/// Longest [DictatedNextVisit.said] and [DictatedNextVisit.reason] kept.
const int maxNextVisitSaidLength = 120;

/// See [maxNextVisitSaidLength].
const int maxNextVisitReasonLength = 80;

/// When the dentist said the patient should come back, as dictated: an
/// interval ("in one week"), a day of the week ("on Monday") or a date ("on
/// the 15th"). Nothing is booked from it. The phone works the date out
/// ([dateAfter]) and opens the booking form with it, for the dentist to
/// check and book.
@immutable
class DictatedNextVisit {
  /// Creates a next visit. Use one form only.
  const DictatedNextVisit({
    this.count,
    this.unit,
    this.weekday,
    this.day,
    this.month,
    this.said = '',
    this.reason,
  });

  /// Parses a next visit; null unless it holds one usable form: a date (a
  /// day of the month, with the month when it was said), else a day of the
  /// week, else an interval of at most two years. A booking form opened on
  /// a wrong date is worse than none, so anything else is dropped.
  static DictatedNextVisit? fromJson(Object? json) {
    if (json is! Map) return null;
    final said = _text(json['said'], maxNextVisitSaidLength) ?? '';
    final reason = _text(json['reason'], maxNextVisitReasonLength);
    final day = _whole(json['day'], 1, 31);
    if (day != null) {
      final rawMonth = json['month'];
      final month = _whole(rawMonth, 1, 12);
      if (rawMonth != null && month == null) return null;
      return DictatedNextVisit(
        day: day,
        month: month,
        said: said,
        reason: reason,
      );
    }
    final weekday = nextVisitWeekdays.indexOf('${json['weekday']}') + 1;
    if (weekday > 0) {
      return DictatedNextVisit(weekday: weekday, said: said, reason: reason);
    }
    for (final unit in NextVisitUnit.values) {
      if (unit.name != json['unit']) continue;
      final count = _whole(json['count'], 1, unit.maxCount);
      if (count == null) return null;
      return DictatedNextVisit(
        count: count,
        unit: unit,
        said: said,
        reason: reason,
      );
    }
    return null;
  }

  static int? _whole(Object? value, int min, int max) =>
      value is num && value == value.truncate() && value >= min && value <= max
      ? value.toInt()
      : null;

  static String? _text(Object? value, int maxLength) {
    final text = value is String ? value.trim() : '';
    if (text.isEmpty) return null;
    return text.length > maxLength ? text.substring(0, maxLength) : text;
  }

  /// Length of the interval, with [unit]; null for the other forms.
  final int? count;

  /// Unit of the interval.
  final NextVisitUnit? unit;

  /// Day of the week as [DateTime.weekday] (Monday is 1); null for the
  /// other forms.
  final int? weekday;

  /// Day of the month of a date; null for the other forms.
  final int? day;

  /// Month of the date, 1 to 12; null when only the day was said.
  final int? month;

  /// The dentist's words for when (`review after one week`).
  final String said;

  /// What the visit is for, when the dentist said it.
  final String? reason;

  /// The calendar day the dentist meant, counted from [today] (only its
  /// year, month and day are read), as a UTC midnight. It is always after
  /// [today]: "Monday" said on a Monday is next week's, "the 15th" said on
  /// the 15th or later is next month's, and a date without a year is its
  /// next occurrence. A month is a calendar month ("in a month" from the
  /// 31st is the last day of next month). Null when no day within two years
  /// fits (30 February).
  DateTime? dateAfter(DateTime today) {
    final from = DateTime.utc(today.year, today.month, today.day);
    final found = _find(from);
    if (found == null || !found.isAfter(from)) return null;
    return found.difference(from).inDays > 731 ? null : found;
  }

  DateTime? _find(DateTime from) {
    final count = this.count;
    final weekday = this.weekday;
    final day = this.day;
    if (day != null) {
      final month = this.month;
      // The next month, or the next year's named month, that has this day.
      for (var i = 0; i <= 24; i++) {
        final first = month == null
            ? DateTime.utc(from.year, from.month + i)
            : DateTime.utc(from.year + i, month);
        if (day > _daysIn(first)) continue;
        final date = DateTime.utc(first.year, first.month, day);
        if (date.isAfter(from)) return date;
      }
      return null;
    }
    if (weekday != null) {
      final ahead = (weekday - from.weekday + 7) % 7;
      return from.add(Duration(days: ahead == 0 ? 7 : ahead));
    }
    if (count == null) return null;
    switch (unit) {
      case NextVisitUnit.days:
        return from.add(Duration(days: count));
      case NextVisitUnit.weeks:
        return from.add(Duration(days: 7 * count));
      case NextVisitUnit.months:
        final first = DateTime.utc(from.year, from.month + count);
        final last = _daysIn(first);
        return DateTime.utc(
          first.year,
          first.month,
          from.day > last ? last : from.day,
        );
      case null:
        return null;
    }
  }

  static int _daysIn(DateTime month) =>
      DateTime.utc(month.year, month.month + 1, 0).day;

  /// JSON form, readable by [fromJson].
  Map<String, Object?> toJson() => {
    'count': count,
    'unit': unit?.name,
    'weekday': weekday == null ? null : nextVisitWeekdays[weekday! - 1],
    'day': day,
    'month': month,
    'said': said,
    'reason': reason,
  };

  @override
  bool operator ==(Object other) =>
      other is DictatedNextVisit &&
      other.count == count &&
      other.unit == unit &&
      other.weekday == weekday &&
      other.day == day &&
      other.month == month &&
      other.said == said &&
      other.reason == reason;

  @override
  int get hashCode =>
      Object.hash(count, unit, weekday, day, month, said, reason);
}
