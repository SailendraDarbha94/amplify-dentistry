/// Ties the cloud to the app lifecycle: starts the `SyncScheduler` whenever
/// a real engine appears, syncs and probes reachability on resume, probes
/// every [reachabilityProbeInterval] while the app is in the foreground
/// (with a throttled device heartbeat), runs the clinic-link check once
/// when the app starts already signed in, and again on resume after it
/// failed, and copies the clinic's files (photos, signatures, licence
/// scans) after each pull. No connectivity plugin: the
/// engine reports `offline` on failure and the probe retries.
library;

import 'dart:async';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clinic_files/clinic_files_providers.dart';
import 'clinic_link.dart';
import 'cloud_auth.dart' show cloudAuthProvider;
import 'cloud_config.dart';
import 'cloud_providers.dart';
import 'reachability.dart';
import 'whatsapp_cloud.dart';

/// Wrap the app in this once, above the router.
class CloudLifecycle extends ConsumerStatefulWidget {
  /// Creates the hook around [child].
  const CloudLifecycle({super.key, required this.child});

  /// The app.
  final Widget child;

  @override
  ConsumerState<CloudLifecycle> createState() => _CloudLifecycleState();
}

class _CloudLifecycleState extends ConsumerState<CloudLifecycle> {
  AppLifecycleListener? _listener;
  ProviderSubscription<SyncScheduler?>? _schedulerSub;
  ProviderSubscription<AsyncValue<SyncState>>? _syncSub;
  Timer? _probeTimer;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onResume: _onResume,
      onStateChange: _onStateChange,
    );
    _schedulerSub = ref.listenManual(
      syncSchedulerProvider,
      (previous, next) => _start(next),
      fireImmediately: true,
    );
    // The records go first and are done; files follow, so a slow upload
    // never holds up a record.
    _syncSub = ref.listenManual(syncStateProvider, (previous, next) {
      final pulled = next.value?.lastPulledAt;
      if (pulled != null && pulled != previous?.value?.lastPulledAt) {
        unawaited(ref.read(fileBackupProvider.notifier).run());
      }
    });
    _startProbing();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(clinicLinkProvider.notifier).ensureStarted());
    });
  }

  void _start(SyncScheduler? scheduler) {
    if (scheduler == null || !ref.read(schedulerEnabledProvider)) return;
    scheduler
      ..start()
      ..resume();
  }

  /// The app is in the foreground: probe every [reachabilityProbeInterval].
  void _startProbing() {
    _probeTimer?.cancel();
    _probeTimer = Timer.periodic(reachabilityProbeInterval, (_) => _probe());
  }

  /// Backgrounded: no probing, no heartbeats.
  void _stopProbing() {
    _probeTimer?.cancel();
    _probeTimer = null;
  }

  void _probe() {
    if (!mounted) return;
    unawaited(ref.read(reachabilityProbeProvider)());
  }

  void _onStateChange(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startProbing();
    } else {
      _stopProbing();
    }
  }

  void _onResume() {
    ref.read(syncSchedulerProvider)?.onAppResumed();
    ref.invalidate(whatsappStatusProvider);
    _probe();
    _retryLinkCheck();
  }

  /// A link check that failed (offline right after a sign-in, or the
  /// account could not be checked) is run again when the app returns to
  /// the foreground; until it succeeds nothing syncs. Like every run but
  /// the app start's, it lists the memberships, so an account it could not
  /// check is still not trusted.
  void _retryLinkCheck() {
    if (!ref.read(cloudAuthProvider).isSignedIn) return;
    if (ref.read(clinicLinkProvider).phase != LinkPhase.failed) return;
    unawaited(ref.read(clinicLinkProvider.notifier).run());
  }

  @override
  void dispose() {
    _stopProbing();
    _schedulerSub?.close();
    _syncSub?.close();
    _listener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
