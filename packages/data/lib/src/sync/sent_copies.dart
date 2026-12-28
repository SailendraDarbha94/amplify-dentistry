/// Clears the copies of changes the server has confirmed.
library;

import 'package:ampdent_core/ampdent_core.dart';

import 'outbox_repository.dart';
import 'sync_state_repository.dart';
import 'sync_tables.dart';

/// Every write queues a copy of the row in `sync_outbox`. Once the server has
/// confirmed it nothing reads that copy again: the row is in its own table and
/// on the server, and the phone's history (`audit_events`) holds the same
/// content. [clear] deletes such a copy [keep] after it was confirmed.
///
/// What still waits is never touched, and neither is what was set aside or
/// discarded (`OutboxRepository.clearSent` has the conditions).
///
/// The phone's own clock may be wrong or be moved, so age is counted with the
/// server's, read from the newest `updated_at` a pull has brought
/// (`SyncStateRepository.latestServerTime`). Every doubt makes a copy stay
/// longer:
///
/// * [settle] moves the time a copy counts as confirmed up to the server's,
///   once the pull after the push shows a later one: a phone whose clock is
///   behind would otherwise make a new copy look old;
/// * [clear] takes the earlier of the two clocks as now, so a clock set ahead
///   makes nothing look old either.
class SentCopies {
  /// Creates the cleaner of [clinicId]'s copies.
  SentCopies({
    required this.outbox,
    required this.syncState,
    required this.clinicId,
    required this.clock,
  });

  /// How long a confirmed copy stays.
  static const Duration keep = Duration(days: 30);

  /// How often [clear] looks for copies.
  static const Duration every = Duration(days: 1);

  /// Copies deleted per statement, so a write of the user's never waits long.
  static const int perStep = 500;

  /// Steps per [clear]; a phone with years of copies takes several syncs.
  static const int stepsPerRun = 10;

  /// The tables whose copies are cleared: those whose every queued row is
  /// sent. A row of the shared catalogue is acknowledged without being sent.
  static final Set<String> tables = {
    for (final t in syncTables)
      if (!t.scopeNullable) t.name,
  };

  static const Logger _log = Logger('SentCopies');

  /// Outbox.
  final OutboxRepository outbox;

  /// Server times and this class's own bookkeeping.
  final SyncStateRepository syncState;

  /// Clinic whose copies are cleared.
  final String clinicId;

  /// This phone's clock.
  final DateTime Function() clock;

  /// The time to record on changes the server has just confirmed: the later
  /// of the two clocks, so that [settle] moves only these and not, after a
  /// spell with the clock years behind, every copy there is.
  Future<DateTime> stamp() async {
    final at = _later(clock(), await syncState.latestServerTime());
    final since = await syncState.readInstant(SyncStateKeys.sentSince);
    if (since == null || at.isBefore(since)) {
      await syncState.writeInstant(SyncStateKeys.sentSince, at);
    }
    return at;
  }

  /// After a completed pull: what was confirmed since the last one was
  /// confirmed no later than the server time that pull has shown.
  Future<void> settle() async {
    final since = await syncState.readInstant(SyncStateKeys.sentSince);
    if (since == null) return;
    final server = await syncState.latestServerTime();
    if (server == null) return;
    if (server.isAfter(since)) {
      await outbox.restampSent(clinicId, from: since, to: server, at: server);
    }
    await syncState.write(SyncStateKeys.sentSince, null);
  }

  /// Deletes the copies confirmed at least [keep] ago; returns how many.
  /// Looks once per [every] and does nothing before the first pull.
  Future<int> clear() async {
    final server = await syncState.latestServerTime();
    if (server == null) return 0;
    final here = clock().toUtc();
    final now = server.isBefore(here) ? server : here;
    final last = await syncState.readInstant(SyncStateKeys.sentClearedAt);
    if (last != null && now.difference(last).abs() < every) return 0;

    // Confirmed while the clock was ahead: the date lies in the future and
    // would keep the copy until then.
    final latest = _later(here, server);
    await outbox.restampSent(clinicId, from: latest.add(every), at: latest);

    var cleared = 0;
    for (var step = 0; step < stepsPerRun; step++) {
      final n = await outbox.clearSent(
        clinicId,
        confirmedBefore: now.subtract(keep),
        tables: tables,
        limit: perStep,
      );
      cleared += n;
      if (n < perStep) {
        await syncState.writeInstant(SyncStateKeys.sentClearedAt, now);
        break;
      }
    }
    if (cleared > 0) _log.info('$cleared sent copies cleared');
    return cleared;
  }

  static DateTime _later(DateTime a, DateTime? b) =>
      (b != null && b.isAfter(a) ? b : a).toUtc();
}
