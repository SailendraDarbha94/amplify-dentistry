/// Registers this device in `public.devices` after the clinic link: its
/// platform, app version and last-seen time, and whether it is the clinic's
/// primary device (`device.primary` names it).
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import 'cloud_config.dart';
import 'device_info.dart' show devicePlatformName;

const Logger _log = Logger('clinic-link');

/// Upserts [deviceId] into `public.devices` for [clinicId] and [userId];
/// primary when the clinic's `device.primary` setting names it. When the
/// server already has another primary, registers this device as not
/// primary. Failures are logged, never thrown.
Future<void> registerLinkedDevice({
  required SupabaseClient client,
  required ClinicRepository clinics,
  required String clinicId,
  required String userId,
  required String deviceId,
}) async {
  String? primary;
  try {
    primary = await clinics.primaryDeviceId(clinicId);
  } on Object catch (e) {
    // A malformed `device.primary` setting (for example a pulled jsonb
    // string stored without its quotes) must not block the link; the
    // device is then simply not primary.
    _log.warning('primary device setting unreadable: ${e.runtimeType}');
  }
  final row = <String, Object?>{
    'id': deviceId,
    'clinic_id': clinicId,
    'user_id': userId,
    'platform': devicePlatformName(),
    'app_version': appBuildVersion,
    'last_seen_at': DateTime.now().toUtc().toIso8601String(),
    'is_primary': primary == deviceId,
  };
  for (final claimPrimary in [row['is_primary'] == true, false]) {
    try {
      await client.from('devices').upsert({
        ...row,
        'is_primary': claimPrimary,
      }, onConflict: 'id');
      return;
    } on Object catch (e) {
      _log.warning(
        'device registration failed (${e.runtimeType}, '
        'primary=$claimPrimary)',
      );
      if (!claimPrimary) return;
    }
  }
}
