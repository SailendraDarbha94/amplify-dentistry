import 'dart:convert';
import 'dart:io';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:test/test.dart';

DateTime _d(int y, int m, int d) => DateTime.utc(y, m, d);

void main() {
  DictatedNextVisit? parse(Map<String, Object?> fields) =>
      DictatedNextVisit.fromJson({
        'count': null,
        'unit': null,
        'weekday': null,
        'day': null,
        'month': null,
        'said': 'review after one week',
        'reason': null,
        ...fields,
      });

  group('parsing', () {
    test('an interval, a day of the week and a date', () {
      final interval = parse({
        'count': 1,
        'unit': 'weeks',
        'reason': ' suture removal ',
      })!;
      expect(interval.count, 1);
      expect(interval.unit, NextVisitUnit.weeks);
      expect(interval.said, 'review after one week');
      expect(interval.reason, 'suture removal');

      final weekday = parse({'weekday': 'monday'})!;
      expect(weekday.weekday, DateTime.monday);
      expect(parse({'weekday': 'sunday'})!.weekday, DateTime.sunday);

      final date = parse({'day': 15, 'month': 1})!;
      expect((date.day, date.month), (15, 1));
      expect(parse({'day': 15})!.month, isNull);
    });

    test('one form only: a date, else a day of the week, else an interval', () {
      final all = parse({
        'day': 15,
        'weekday': 'monday',
        'count': 2,
        'unit': 'weeks',
      })!;
      expect(all.day, 15);
      expect(all.weekday, isNull);
      expect(all.count, isNull);
      final two = parse({'weekday': 'friday', 'count': 3, 'unit': 'days'})!;
      expect(two.weekday, DateTime.friday);
      expect(two.unit, isNull);
    });

    test('what cannot be a visit to book is dropped', () {
      for (final bad in <Map<String, Object?>>[
        {},
        {'count': 0, 'unit': 'days'},
        {'count': 1.5, 'unit': 'weeks'},
        {'count': 3},
        {'count': 3, 'unit': 'years'},
        {'count': 731, 'unit': 'days'},
        {'count': 105, 'unit': 'weeks'},
        {'count': 25, 'unit': 'months'},
        {'day': 0},
        {'day': 32},
        {'day': 15, 'month': 13},
        {'day': 15, 'month': 13, 'count': 1, 'unit': 'weeks'},
        {'weekday': 'someday'},
      ]) {
        expect(parse(bad), isNull, reason: '$bad');
      }
      expect(DictatedNextVisit.fromJson(null), isNull);
      expect(DictatedNextVisit.fromJson('in a week'), isNull);
    });

    test('a whole number sent as a double is that number, and long words '
        'are cut', () {
      expect(parse({'count': 2.0, 'unit': 'weeks'})!.count, 2);
      final long = parse({
        'count': 1,
        'unit': 'days',
        'said': 'a' * 200,
        'reason': 'r' * 200,
      })!;
      expect(long.said, hasLength(maxNextVisitSaidLength));
      expect(long.reason, hasLength(maxNextVisitReasonLength));
    });

    test('round trip, and inside a draft', () {
      for (final fields in <Map<String, Object?>>[
        {'count': 6, 'unit': 'months', 'reason': 'recall'},
        {'weekday': 'saturday'},
        {'day': 5, 'month': 1},
      ]) {
        final visit = parse(fields)!;
        expect(DictatedNextVisit.fromJson(visit.toJson()), visit);
      }
      final draft = CaseDraft.fromJson({
        'note': {'followUp': 'Review after 1 week'},
        'nextVisit': {'count': 1, 'unit': 'weeks', 'said': 'after one week'},
      });
      expect(draft.nextVisit!.count, 1);
      expect(CaseDraft.fromJson(draft.toJson()).nextVisit, draft.nextVisit);
      // A server from before the booking offer sends none.
      expect(CaseDraft.fromJson(const {'note': {}}).nextVisit, isNull);
    });
  });

  group('the date meant', () {
    // Thursday 31 December 2026.
    final today = _d(2026, 12, 31);

    DateTime? date(Map<String, Object?> fields, [DateTime? from]) =>
        parse(fields)!.dateAfter(from ?? today);

    test('an interval counts from today', () {
      expect(date({'count': 1, 'unit': 'days'}), _d(2027, 1, 1));
      expect(date({'count': 10, 'unit': 'days'}), _d(2027, 1, 10));
      expect(date({'count': 1, 'unit': 'weeks'}), _d(2027, 1, 7));
      expect(date({'count': 6, 'unit': 'months'}), _d(2027, 6, 30));
      expect(date({'count': 12, 'unit': 'months'}), _d(2027, 12, 31));
    });

    test('a month is a calendar month, ending on the month\'s last day', () {
      expect(
        date({'count': 1, 'unit': 'months'}, _d(2027, 1, 31)),
        _d(2027, 2, 28),
      );
      expect(
        date({'count': 1, 'unit': 'months'}, _d(2028, 1, 31)),
        _d(2028, 2, 29),
      );
      expect(
        date({'count': 3, 'unit': 'months'}, _d(2027, 1, 15)),
        _d(2027, 4, 15),
      );
    });

    test('a day of the week is the next one, never today', () {
      expect(date({'weekday': 'friday'}), _d(2027, 1, 1));
      expect(date({'weekday': 'monday'}), _d(2027, 1, 4));
      expect(date({'weekday': 'wednesday'}), _d(2027, 1, 6));
      // Said on a Thursday, "Thursday" is next week's.
      expect(date({'weekday': 'thursday'}), _d(2027, 1, 7));
    });

    test('a day of the month is its next occurrence', () {
      expect(date({'day': 15}), _d(2027, 1, 15));
      expect(date({'day': 20}, _d(2027, 1, 15)), _d(2027, 1, 20));
      // The 15th said on the 15th is next month's.
      expect(date({'day': 15}, _d(2027, 1, 15)), _d(2027, 2, 15));
      // A month without the day is passed over.
      expect(date({'day': 31}, _d(2027, 2, 10)), _d(2027, 3, 31));
      expect(date({'day': 30}, _d(2027, 1, 30)), _d(2027, 3, 30));
    });

    test('a date with its month is this year\'s if still ahead, else next '
        'year\'s', () {
      expect(date({'day': 5, 'month': 1}), _d(2027, 1, 5));
      expect(date({'day': 20, 'month': 3}, _d(2027, 3, 1)), _d(2027, 3, 20));
      expect(date({'day': 20, 'month': 3}, _d(2027, 3, 20)), _d(2028, 3, 20));
      expect(date({'day': 29, 'month': 2}, _d(2027, 1, 1)), _d(2028, 2, 29));
      // No such day in any year.
      expect(date({'day': 30, 'month': 2}), isNull);
      expect(date({'day': 31, 'month': 4}), isNull);
    });

    test('only the calendar day of "today" is read', () {
      expect(
        date({'count': 1, 'unit': 'days'}, DateTime.utc(2026, 12, 31, 23, 59)),
        _d(2027, 1, 1),
      );
    });
  });

  test('the Edge Functions use the same units and days of the week', () {
    final contract = jsonDecode(
      File('../../supabase/functions/_shared/dantai_contract.json')
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(contract['nextVisitUnits'], nextVisitUnits);
    expect(contract['nextVisitWeekdays'], nextVisitWeekdays);
  });
}
