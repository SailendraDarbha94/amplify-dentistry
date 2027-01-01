import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

/// Tables that exist on one side only, each with the reason. Nothing else
/// may differ: the sync outbox targets Drift table names, so every table it
/// can name must exist on the server.
const Set<String> localOnlyTables = {
  // Per-device upload queue; it is the transport, never replicated.
  'sync_outbox',
  // Query index flattened from perio_exams.sites (the JSON column is the
  // source of truth); rebuilt locally, never written to the outbox.
  'perio_site_readings',
  // Per-device pull watermarks, device id and clinic link.
  'sync_state',
};
const Set<String> serverOnlyTables = {
  // One row per auth user (display data), not a tenant table.
  'profiles',
  // Server-side GST rate history for reporting. Nothing writes it yet: the
  // history lives in the `gst.rates` setting, which syncs as a settings row.
  'gst_rates',
  // Device registry (0008): one row per install, written by the app through
  // its own RPC, not replicated into the local store.
  'devices',
  // Per-clinic WhatsApp credentials (0008): server-side only, token in Vault.
  'clinic_whatsapp_configs',
  // Staff invite codes (0010): minted and claimed through RPCs, never
  // replicated to a phone (the code is a capability).
  'member_invites',
  // Paid add-ons switched on for a clinic (0015): written by the service role
  // only; the app reads the switch through `get_dantai_status`.
  'clinic_addons',
  // dantAI usage meter (0015): one row per billable call, inserted by the
  // Edge Functions; read through `get_dantai_status`, never replicated.
  'dantai_usage',
  // Error reports from the phones (0019): sent through `report_app_errors`,
  // read by the service role only; the phone keeps its own in a file.
  'app_error_reports',
  // Account requests from the website (0023): written through
  // `request_account` and decided by a platform admin; no phone sees them.
  'account_requests',
};

void main() {
  final migrations = Directory('../../supabase/migrations');

  /// `create table public.<name>` across every migration (schema `app`
  /// tables are internal counters and are excluded on purpose).
  Set<String> sqlTables() {
    final pattern = RegExp(
      r'create\s+table\s+(?:if\s+not\s+exists\s+)?public\.(\w+)',
      caseSensitive: false,
    );
    final files =
        migrations
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.sql'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty, reason: 'no migrations found at $migrations');
    return {
      for (final f in files)
        for (final m in pattern.allMatches(f.readAsStringSync())) m.group(1)!,
    };
  }

  test('every Drift table exists in the SQL migrations and vice versa', () {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase.inMemory(seedOnOpen: false);
    addTearDown(db.close);
    final drift = db.allTables.map((t) => t.actualTableName).toSet();
    final sql = sqlTables();

    final missingOnServer = drift.difference(sql).difference(localOnlyTables);
    expect(
      missingOnServer,
      isEmpty,
      reason:
          'Drift tables with no server table (outbox rows would have no '
          'target): $missingOnServer',
    );
    final missingLocally = sql.difference(drift).difference(serverOnlyTables);
    expect(
      missingLocally,
      isEmpty,
      reason: 'server tables with no Drift table: $missingLocally',
    );
    // The exception lists must stay honest.
    expect(localOnlyTables.difference(drift), isEmpty);
    expect(serverOnlyTables.difference(sql), isEmpty);
    expect(drift.intersection(sql), contains('settings'));
  });

  test('columns that are a day on the server are sent as a day', () {
    final db = AppDatabase.inMemory(seedOnOpen: false);
    addTearDown(db.close);
    final synced = {for (final t in db.allTables) t.actualTableName};
    final table = RegExp(
      r'create table public\.(\w+)\s*\((.*?)\n\);',
      dotAll: true,
    );
    final day = RegExp(r'^\s+(\w+)\s+date\b', multiLine: true);
    final added = RegExp(
      r'alter table public\.(\w+)\s+add column (\w+)\s+date\b',
    );
    final found = <String, Set<String>>{};
    for (final f in migrations.listSync().whereType<File>()) {
      if (!f.path.endsWith('.sql')) continue;
      final sql = f.readAsStringSync();
      for (final t in table.allMatches(sql)) {
        for (final c in day.allMatches(t[2]!)) {
          (found[t[1]!] ??= {}).add(c[1]!);
        }
      }
      for (final c in added.allMatches(sql)) {
        (found[c[1]!] ??= {}).add(c[2]!);
      }
    }
    found.removeWhere((name, _) => !synced.contains(name));
    expect(serverDayColumns, found);
  });

  test('renamed and added columns are present server-side', () {
    final all = migrations
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.sql'))
        .map((f) => f.readAsStringSync())
        .join('\n');
    // Dart is the contract: drift names reminder24hSentAt
    // `reminder24h_sent_at`, not `reminder_24h_sent_at`.
    expect(all, contains('reminder24h_sent_at'));
    expect(all, contains('rename column reminder_24h_sent_at'));
    expect(all, contains('removed_at'));
    expect(all, contains('bpe_furcation'));
    // Drift schema v4.
    expect(all, contains('plan_version'));
    expect(all, contains('plan_snapshot_hash'));
    expect(all, contains('estimate_declined_reason'));
    expect(all, contains('patient_snapshot'));
    expect(all, contains('drugs_clinic_id_idx'));
    // Drift schema v7: the plan frozen on an estimate, a jsonb column
    // (`plan_snapshot_hash` alone must not satisfy this).
    expect(
      all,
      matches(
        RegExp(
          r'alter table public\.estimates\s+add column plan_snapshot jsonb\b',
        ),
      ),
    );
    // Drift schema v9.
    expect(
      all,
      matches(
        RegExp(
          r'alter table public\.treatment_plans\s+'
          r'add column accepted_estimate_id uuid\b',
        ),
      ),
    );
  });
}
