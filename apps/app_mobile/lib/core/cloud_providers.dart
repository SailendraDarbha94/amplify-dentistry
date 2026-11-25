/// Providers that switch between the offline and the cloud implementations:
/// the sync engine (Supabase when configured, signed in and linked; no-op
/// otherwise), its scheduler, and the messaging provider (Cloud API queue
/// when the clinic's WhatsApp is enabled, deep link otherwise). Re-exported
/// from `providers.dart`; features import that file.
library;

import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_messaging/ampdent_messaging.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clinic_link.dart';
import 'cloud_messaging.dart';
import 'device_info.dart';
import 'providers.dart';
import 'reachability.dart' show reachabilityProvider;
import 'whatsapp_cloud.dart';

const Logger _log = Logger('cloud');

/// Sync engine: `SupabaseSyncEngine` when the cloud is configured, a user is
/// signed in and this device is linked to the current clinic; otherwise a
/// `NoopSyncEngine` that only mirrors the outbox count.
final Provider<SyncEngine> syncEngineProvider = Provider<SyncEngine>((ref) {
  final clinicId = ref.watch(currentClinicIdProvider);
  final client = ref.watch(cloudClientProvider);
  final signedIn = ref.watch(cloudAuthProvider.select((s) => s.isSignedIn));
  final linked =
      clinicId != null &&
      ref.watch(clinicLinkProvider.select((s) => s.isLinkedTo(clinicId)));
  final outbox = ref.watch(outboxRepositoryProvider);
  if (client == null || !signedIn || clinicId == null || !linked) {
    final engine = NoopSyncEngine(
      pendingCount: clinicId == null
          ? null
          : outbox.watchPendingCount(clinicId),
    );
    ref.onDispose(engine.dispose);
    return engine;
  }
  final engine = SupabaseSyncEngine(
    client: client,
    db: ref.watch(databaseProvider),
    clinicId: clinicId,
    accessTokenProvider: ref.watch(accessTokenProvider),
    outbox: outbox,
    // Platform and version for the `devices` heartbeat after each push.
    deviceInfo: ref.watch(deviceInfoProvider),
    // Nothing is sent once another account (or none) is signed in, even by
    // a run that started before the change.
    sessionUserId: () => client.auth.currentUser?.id,
  );
  // The server refused this account's writes and no longer lists it as an
  // active member of the clinic: the link is checked again at once, which
  // turns the sync off and shows the not-a-member card.
  var accessLost = false;
  final accessSub = engine.state.listen((s) {
    if (s.accessLost && !accessLost && ref.mounted) {
      unawaited(ref.read(clinicLinkProvider.notifier).recheckMembership());
    }
    accessLost = s.accessLost;
  });
  unawaited(engine.restoreLastSyncTimes());
  ref.onDispose(accessSub.cancel);
  ref.onDispose(engine.dispose);
  return engine;
});

/// How long sign-out waits to send what the departing account changed.
const Duration sendBeforeSignOut = Duration(seconds: 12);

/// Signs out of this phone. Changes still waiting are first sent under the
/// departing account while the phone is online, best effort and for at most
/// [sendBeforeSignOut], so the server records who made them and an account
/// with another role never has to send them; whatever is left is sent when
/// an account of the clinic next signs in here. The scheduler is paused
/// first and the push queues behind a run already in flight (the engine's
/// lock); once the session is gone the engine's account check stops the
/// rest before its next request. A second call while one runs joins it.
final Provider<Future<void> Function()> signOutProvider =
    Provider<Future<void> Function()>((ref) {
      Future<void>? running;
      Future<void> signOut() async {
        final engine = ref.read(syncEngineProvider);
        final scheduler = ref.read(syncSchedulerProvider);
        if (engine is SupabaseSyncEngine && (scheduler?.isOnline ?? true)) {
          scheduler?.pause();
          try {
            await engine.pushPending().timeout(sendBeforeSignOut);
          } on Object catch (e) {
            _log.warning(
              'changes not all sent before sign-out (${e.runtimeType})',
            );
          }
        }
        await ref.read(cloudAuthProvider.notifier).signOut();
      }

      return () => running ??= signOut().whenComplete(() => running = null);
    });

/// Live sync state for banners and the account page.
final StreamProvider<SyncState> syncStateProvider = StreamProvider<SyncState>(
  (ref) => ref.watch(syncEngineProvider).state,
);

/// Scheduler for a real engine; null for the no-op engine. Started by
/// `CloudLifecycle` when [schedulerEnabledProvider] allows.
final Provider<SyncScheduler?> syncSchedulerProvider = Provider<SyncScheduler?>(
  (ref) {
    final engine = ref.watch(syncEngineProvider);
    if (engine is! SupabaseSyncEngine) return null;
    final scheduler = SyncScheduler(
      engine: engine,
      pendingCount: engine.outbox.watchPendingCount(engine.clinicId),
      accessTokenProvider: ref.watch(accessTokenProvider),
      // Behind `probeReachability`, run by `CloudLifecycle` on resume and
      // every minute in the foreground.
      reachability: ref.watch(reachabilityProvider),
    );
    ref.onDispose(() => unawaited(scheduler.dispose()));
    return scheduler;
  },
);

/// Runs a sync now: through the scheduler when one exists, else directly on
/// the engine. Safe to call with the no-op engine. Read it and call:
/// `ref.read(syncNowProvider)()`.
final Provider<Future<void> Function()> syncNowProvider =
    Provider<Future<void> Function()>(
      (ref) => () async {
        final scheduler = ref.read(syncSchedulerProvider);
        if (scheduler != null) return scheduler.syncNow();
        final engine = ref.read(syncEngineProvider);
        if (engine is SupabaseSyncEngine) return engine.syncNow();
        await engine.pushPending();
        await engine.pullSince(null);
      },
    );

/// Which messaging backend is in use: Cloud API when the clinic's WhatsApp
/// status is configured and enabled, deep link otherwise (and always while
/// the status is still loading or unavailable).
final Provider<MessagingMode> messagingModeProvider = Provider<MessagingMode>((
  ref,
) {
  final status = ref.watch(whatsappStatusProvider).value;
  return status?.isActive == true
      ? MessagingMode.cloudApi
      : MessagingMode.deepLink;
});

/// Outbound messaging. Every send is persisted through the
/// `MessageLogRepository` under the current actor: the deep-link provider is
/// wrapped in [LoggedMessagingProvider]; the cloud queue provider writes
/// through its sink after its own opt-in check.
final Provider<MessagingProvider> messagingProvider =
    Provider<MessagingProvider>((ref) {
      final logs = ref.watch(messageLogRepositoryProvider);
      final clock = ref.watch(clockProvider);
      if (ref.watch(messagingModeProvider) == MessagingMode.cloudApi) {
        return CloudQueueMessagingProvider(
          (log) async {
            await logs.enqueue(ref.read(actorContextProvider), log);
          },
          decide: buildCloudOptInDecider(
            patients: ref.watch(patientRepositoryProvider),
            consents: ref.watch(consentRepositoryProvider),
            clock: clock,
          ),
          statusLookup: (id) async => (await logs.getById(id))?.status,
          clock: clock,
        );
      }
      return LoggedMessagingProvider(
        DeepLinkMessagingProvider(clock: clock),
        logs: logs,
        actor: () => ref.read(actorContextProvider),
      );
    });

/// Wraps a [MessagingProvider] so every queued message is persisted through
/// the [MessageLogRepository] under the current actor.
class LoggedMessagingProvider implements MessagingProvider {
  /// Creates the wrapper.
  const LoggedMessagingProvider(
    this._inner, {
    required this.logs,
    required this.actor,
  });

  final MessagingProvider _inner;

  /// Where queued messages are persisted.
  final MessageLogRepository logs;

  /// Supplies the actor at send time.
  final ActorContext Function() actor;

  @override
  Future<MessageLog> send(MessageRequest request) async {
    final log = await _inner.send(request);
    return logs.enqueue(actor(), log);
  }

  @override
  Future<MessageStatus> status(String providerMessageId) =>
      _inner.status(providerMessageId);
}
