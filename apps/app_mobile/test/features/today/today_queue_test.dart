import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/money/money_check.dart';
import 'package:ampdent_mobile/features/today/today_next_card.dart';
import 'package:ampdent_mobile/features/today/today_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DateTime at(int h, [int m = 0]) => DateTime(2026, 10, 25, h, m);

  Appointment appt(
    String id,
    DateTime start, {
    AppointmentStatus status = AppointmentStatus.scheduled,
    String provider = 'owner',
    DateTime? arrivedAt,
  }) => Appointment(
    id: id,
    clinicId: 'c',
    patientId: 'p-$id',
    providerId: provider,
    startsAt: start.toUtc(),
    endsAt: start.add(const Duration(minutes: 30)).toUtc(),
    status: status,
    arrivedAt: arrivedAt?.toUtc(),
    createdAt: at(8),
    updatedAt: at(8),
  );

  DayQueue queue(List<Appointment> day, DateTime now) =>
      DayQueue.of(day, now: now, actingMemberId: 'owner');
  List<String> ids(List<Appointment> list) => [for (final a in list) a.id];

  group('DayQueue', () {
    test('an empty day has nobody', () {
      final q = queue(const [], at(9));
      expect(q.next, isNull);
      expect(q.nobodyLeft, isTrue);
      expect(q.done, isEmpty);
    });

    test('the earliest is next, the others follow in time order', () {
      final q = queue([
        appt('c', at(12)),
        appt('a', at(10)),
        appt('b', at(11)),
      ], at(9));
      expect(q.next!.id, 'a');
      expect(ids(q.then), ['b', 'c']);
    });

    test('completed, cancelled, no-show and moved ones are done', () {
      final q = queue([
        for (final (i, s) in const [
          AppointmentStatus.completed,
          AppointmentStatus.cancelled,
          AppointmentStatus.noShow,
          AppointmentStatus.rescheduled,
        ].indexed)
          appt('$i', at(9 + i), status: s),
      ], at(8));
      expect(ids(q.done), ['0', '1', '2', '3']);
      expect(q.nobodyLeft, isTrue);
    });

    test('two chairs at work: both are in the chair, the next is the one '
        'after', () {
      final q = queue([
        appt('a', at(10), status: AppointmentStatus.inChair),
        appt('b', at(10), status: AppointmentStatus.inChair),
        appt('c', at(11)),
      ], at(10, 5));
      expect(ids(q.inChair), ['a', 'b']);
      expect(q.next!.id, 'c');
      expect(q.nobodyLeft, isFalse);
    });

    test('of two booked for one time, the acting dentist\'s own is next', () {
      final q = queue([
        appt('a', at(10), provider: 'other'),
        appt('b', at(10)),
      ], at(9));
      expect(q.next!.id, 'b');
      expect(ids(q.then), ['a']);
    });

    test('a patient in the waiting room goes before one who is more than ten '
        'minutes overdue, and not before that', () {
      final day = [
        appt('late', at(10)),
        appt('here', at(10, 30), status: AppointmentStatus.arrived),
      ];
      expect(queue(day, at(9, 55)).next!.id, 'late');
      expect(queue(day, at(10, 10)).next!.id, 'late');
      final q = queue(day, at(10, 11));
      expect(q.next!.id, 'here');
      expect(ids(q.then), ['late']);
    });

    test('with nobody waiting, an overdue patient stays next', () {
      expect(
        queue([appt('a', at(10)), appt('b', at(11))], at(10, 25)).next!.id,
        'a',
      );
    });

    test('someone never marked stops being next half an hour after the slot, '
        'and is asked about', () {
      final day = [appt('a', at(10)), appt('b', at(12))];
      expect(queue(day, at(11)).next!.id, 'a');
      final q = queue(day, at(11, 1));
      expect(q.next!.id, 'b');
      expect(ids(q.unmarked), ['a']);
      expect(queue([appt('a', at(10))], at(20)).nobodyLeft, isFalse);
    });

    test('someone who arrived stays in the queue however long they wait', () {
      final q = queue([
        appt('a', at(10), status: AppointmentStatus.arrived),
      ], at(13));
      expect(q.next!.id, 'a');
      expect(q.unmarked, isEmpty);
    });
  });

  group('dueLabel', () {
    test('counts in whole minutes, both ways', () {
      final a = appt('a', at(15));
      expect(dueLabel(a, at(14, 55)), 'in 5 min');
      expect(dueLabel(a, DateTime(2026, 10, 25, 14, 55, 40)), 'in 5 min');
      expect(dueLabel(a, at(13, 40)), 'in 1 h 20 min');
      expect(dueLabel(a, at(12)), 'in 3 h');
      expect(dueLabel(a, DateTime(2026, 10, 25, 15, 0, 59)), 'now');
      expect(dueLabel(a, at(15, 10)), 'due 10 min ago');
    });

    test('says how long an arrived patient has waited', () {
      Appointment here(DateTime? since) => appt(
        'a',
        at(15),
        status: AppointmentStatus.arrived,
        arrivedAt: since,
      );
      expect(dueLabel(here(at(14, 48)), at(15)), 'waiting 12 min');
      expect(dueLabel(here(at(15)), at(15)), 'here now');
      expect(dueLabel(here(null), at(15, 30)), 'here now');
    });

    test('only a patient who is not here can be overdue', () {
      expect(isOverdue(appt('a', at(15)), at(15)), isFalse);
      expect(isOverdue(appt('a', at(15)), at(15, 1)), isTrue);
      for (final s in const [
        AppointmentStatus.arrived,
        AppointmentStatus.inChair,
        AppointmentStatus.completed,
      ]) {
        expect(isOverdue(appt('a', at(15), status: s), at(16)), isFalse);
      }
    });
  });

  test('medical warnings are not for the accountant or the lab', () {
    expect(ClinicRole.values.where((r) => !seesMedicalWarnings(r)), [
      ClinicRole.accountant,
      ClinicRole.lab,
    ]);
    expect(seesMedicalWarnings(null), isFalse);
  });

  group('MoneyCheck', () {
    final check = MoneyCheck(
      day: '2026-10-25',
      total: const Money.rupees(5000),
      checkedBy: 'owner',
      checkedAt: at(19),
    );

    test('stands for its day and its total only', () {
      expect(check.covers(at(20), const Money.rupees(5000)), isTrue);
      expect(check.covers(at(20), const Money.rupees(5500)), isFalse);
      expect(
        check.covers(DateTime(2026, 10, 26), const Money.rupees(5000)),
        isFalse,
      );
    });

    test('survives being stored', () {
      final read = MoneyCheck.parse(check.toJsonText())!;
      expect(read.toJsonText(), check.toJsonText());
      expect(read.checkedAt.isAtSameMomentAs(check.checkedAt), isTrue);
    });

    test('text it cannot read is no check', () {
      for (final json in const [null, '', 'null', '[]', '{}', '{"day":1}']) {
        expect(MoneyCheck.parse(json), isNull);
      }
    });
  });
}
