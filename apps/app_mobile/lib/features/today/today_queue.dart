/// Who is next, who follows and who has been seen: the day's appointments
/// sorted into what the Today page shows. Plain functions of the list and
/// the time, so tests can pin both.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/foundation.dart';

/// How late a patient may be before one who is already waiting goes first.
const Duration lateGrace = Duration(minutes: 10);

/// How long after the end of their time a patient who was never marked as
/// arrived stays in the queue. Past that they most likely did not come, and
/// must not hold the "next" card for the rest of the day.
const Duration missedAfter = Duration(minutes: 30);

/// The day's appointments, sorted for the Today page.
@immutable
class DayQueue {
  const DayQueue._({
    required this.inChair,
    required this.next,
    required this.unmarked,
    required this.then,
    required this.done,
  });

  /// Sorts [day] as seen at [now]. Of two patients booked for the same time,
  /// the one booked with [actingMemberId] comes first.
  factory DayQueue.of(
    Iterable<Appointment> day, {
    required DateTime now,
    String? actingMemberId,
  }) {
    int own(Appointment a) => a.providerId == actingMemberId ? 0 : 1;
    final sorted = day.toList()
      ..sort((a, b) {
        final byTime = a.startsAt.compareTo(b.startsAt);
        if (byTime != 0) return byTime;
        final byOwn = own(a).compareTo(own(b));
        return byOwn != 0 ? byOwn : a.id.compareTo(b.id);
      });
    final waiting = <Appointment>[];
    final unmarked = <Appointment>[];
    for (final a in sorted) {
      if (!a.status.occupiesChair || a.status == AppointmentStatus.inChair) {
        continue;
      }
      (_probablyMissed(a, now) ? unmarked : waiting).add(a);
    }
    final next = _next(waiting, now);
    return DayQueue._(
      inChair: [
        for (final a in sorted)
          if (a.status == AppointmentStatus.inChair) a,
      ],
      next: next,
      unmarked: unmarked,
      then: [
        for (final a in waiting)
          if (a.id != next?.id) a,
      ],
      done: [
        for (final a in sorted)
          if (!a.status.occupiesChair) a,
      ],
    );
  }

  /// In the chair now; more than one in a clinic with several chairs.
  final List<Appointment> inChair;

  /// The patient to see next; null when nobody is left.
  final Appointment? next;

  /// Booked for a time long past and never marked: did they come?
  final List<Appointment> unmarked;

  /// Everyone after [next], in time order.
  final List<Appointment> then;

  /// Nothing more to do today: completed, cancelled, no-show, rescheduled.
  final List<Appointment> done;

  /// Whether anyone is still to be seen or to be marked.
  bool get nobodyLeft =>
      inChair.isEmpty && next == null && unmarked.isEmpty && then.isEmpty;

  static bool _probablyMissed(Appointment a, DateTime now) =>
      a.status != AppointmentStatus.arrived &&
      now.isAfter(a.endsAt.add(missedAfter));

  static Appointment? _next(List<Appointment> waiting, DateTime now) {
    if (waiting.isEmpty) return null;
    final first = waiting.first;
    if (first.status == AppointmentStatus.arrived ||
        !now.isAfter(first.startsAt.add(lateGrace))) {
      return first;
    }
    for (final a in waiting) {
      if (a.status == AppointmentStatus.arrived) return a;
    }
    return first;
  }
}

/// `5 min`, `1 h`, `1 h 20 min`.
String shortDuration(Duration d) {
  final minutes = d.inMinutes;
  if (minutes < 60) return '$minutes min';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
}

/// When the patient of [a] is due, or how long they have waited, at [now]:
/// `in 5 min`, `now`, `due 10 min ago`, `waiting 12 min`. It never says that
/// a patient is late: it may be the dentist who is running behind.
String dueLabel(Appointment a, DateTime now) {
  DateTime minute(DateTime t) => DateTime.fromMillisecondsSinceEpoch(
    t.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute * 60000,
  );
  final at = minute(now);
  if (a.status == AppointmentStatus.arrived) {
    final since = a.arrivedAt;
    final waited = since == null ? 0 : at.difference(minute(since)).inMinutes;
    return waited < 1
        ? 'here now'
        : 'waiting ${shortDuration(Duration(minutes: waited))}';
  }
  final until = minute(a.startsAt).difference(at);
  if (until == Duration.zero) return 'now';
  return until.isNegative
      ? 'due ${shortDuration(-until)} ago'
      : 'in ${shortDuration(until)}';
}

/// Whether [a]'s time has passed without the patient being marked as here.
bool isOverdue(Appointment a, DateTime now) =>
    a.status != AppointmentStatus.arrived &&
    a.status.occupiesChair &&
    a.status != AppointmentStatus.inChair &&
    now.difference(a.startsAt).inMinutes >= 1;
