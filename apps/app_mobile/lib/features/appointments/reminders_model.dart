import 'package:ampdent_core/ampdent_core.dart';

import 'appointment_form_model.dart';
import 'appointment_messaging.dart';
import 'appointment_status.dart';

/// Which day's patients the reminders page lists. The two message texts say
/// "today" and "tomorrow", so there is no third day to offer.
enum ReminderDay {
  /// Later today, `APPT_REMINDER_MORNING`.
  today('Today', AppointmentMessageKind.reminderMorning),

  /// Tomorrow, `APPT_REMINDER_24H`.
  tomorrow('Tomorrow', AppointmentMessageKind.reminder24h);

  const ReminderDay(this.label, this.kind);

  /// Label of the switch.
  final String label;

  /// The message that fits the day.
  final AppointmentMessageKind kind;

  /// The local day meant at [now].
  DateTime dayFrom(DateTime now) => switch (this) {
    ReminderDay.today => dayStart(now),
    ReminderDay.tomorrow => DateTime(now.year, now.month, now.day + 1),
  };

  /// When this day's message last went out for [a]; null when it has not.
  DateTime? sentAt(Appointment a) => switch (this) {
    ReminderDay.today => a.reminderMorningSentAt,
    ReminderDay.tomorrow => a.reminder24hSentAt,
  };
}

/// The bookings of [day] a reminder still makes sense for: live, and not
/// started at [now]. In time order.
List<Appointment> remindable(Iterable<Appointment> day, DateTime now) =>
    day
        .where((a) => appointmentIsLive(a.status) && a.startsAt.isAfter(now))
        .toList()
      ..sort((a, b) => a.startsAt.compareTo(b.startsAt));

/// How many of [list] have had no reminder for [day] yet.
int notReminded(Iterable<Appointment> list, ReminderDay day) =>
    list.where((a) => day.sentAt(a) == null).length;
