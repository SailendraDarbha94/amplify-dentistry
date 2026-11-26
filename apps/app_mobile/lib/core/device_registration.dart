/// Registers this device in `public.devices` after the clinic link: its
/// platform and app version, under the signed-in account, and whether it is
/// the clinic's primary device (`device.primary` names it).
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import 'cloud_config.dart';
import 'device_info.dart' show devicePlatformName;

const Logger _log = Logger('clinic-link');

/// How often this phone has registered itself on the server since launch.
/// The devices list watches it: the registration comes just after the
/// clinic link is recorded, so a list read when the link appears lacks
/// this phone.
final NotifierProvider<DeviceRegistrations, int> deviceRegistrationsProvider =
    NotifierProvider<DeviceRegistrations, int>(DeviceRegistrations.new);

/// Counter behind [deviceRegistrationsProvider].
class DeviceRegistrations extends Notifier<int> {
  @override
  int build() => 0;

  /// Notes one more registration the server accepted.
  void recorded() => state++;
}

/// Registers [deviceId] for [clinicId] through the `register_device` RPC
/// (migration 0013). The server records the signed-in account and its own
/// clock, so a phone that another member of the clinic signs in on stays one
/// row and moves to that member.
///
/// The primary flag is asked for when the clinic's `device.primary` setting
/// names this device; the server applies it for the clinic owner only and
/// keeps it as it is for everyone else. When the server already has another
/// primary, registers this device as not primary. An unreadable setting
/// leaves the server's flag untouched. Failures are logged, never thrown;
/// returns whether the server took the registration.
Future<bool> registerLinkedDevice({
  required SupabaseClient client,
  required ClinicRepository clinics,
  required String clinicId,
  required String deviceId,
}) async {
  bool? primary;
  try {
    primary = await clinics.primaryDeviceId(clinicId) == deviceId;
  } on Object catch (e) {
    // A malformed `device.primary` setting (for example a pulled jsonb
    // string stored without its quotes) must not block the link.
    _log.warning('primary device setting unreadable: ${e.runtimeType}');
  }
  for (final claimPrimary in primary == true ? [true, false] : [primary]) {
    try {
      await client.rpc<Object?>(
        'register_device',
        params: {
          'p_id': deviceId,
          'p_clinic': clinicId,
          'p_platform': devicePlatformName(),
          'p_app_version': appBuildVersion,
          'p_is_primary': claimPrimary,
        },
      );
      return true;
    } on Object catch (e) {
      _log.warning(
        'device registration failed (${e.runtimeType}, '
        'primary=$claimPrimary)',
      );
    }
  }
  return false;
}
