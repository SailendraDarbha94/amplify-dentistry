/// User-facing strings of the Today page that are not in the shared table,
/// kept in one English table like `MobileStrings` so a translation hook can
/// replace it.
library;

/// Today page strings.
abstract final class TodayStrings {
  /// Heading of the day's list.
  static const String appointments = "Today's appointments";

  /// In place of the patients still to be seen, once there are none.
  static const String noOneLeft = 'No one left to see today';

  /// Heading over the appointments that need nothing more today: completed,
  /// cancelled, no-show and rescheduled.
  static String doneForToday(int count) => 'Done for today ($count)';

  /// Heading of the shortcuts.
  static const String quickActions = 'Quick actions';

  /// Heading of the number tiles.
  static const String numbers = 'Clinic numbers';
}
