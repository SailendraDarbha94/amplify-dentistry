/// Per-clinic settings and numbering counters shared by several Drift
/// repositories.
///
/// Locally minted identifiers must not collide across a clinic's devices,
/// because the server enforces `unique (clinic_id, patient_number)` and
/// `unique (clinic_id, number)` on first sync. Draft document numbers carry
/// a four-character device code (`DRAFT-INV-202610-A3F9-0001`), and plain
/// `P-00001` patient numbers are minted only on the clinic's primary device
/// ([SettingKeys.primaryDeviceId]); every other device mints
/// `P-<code>-00001`. Sterilisation loads (`SC-`) and issued estimates
/// (`EST-`) are numbered the same way. Only the device that created the
/// clinic can take the primary role on its own, and every counter starts
/// above the highest number already in the local tables
/// (number_floor.dart). See packages/data/README.md, "Numbering".
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';

import '../../db/app_database.dart';
import '../../db/settings_codec.dart';
import '../actor_context.dart';
import 'audited_writer.dart';
import 'number_floor.dart';

/// Reads and audits writes of `settings` rows and mints counter values.
mixin SettingsAccess on DatabaseAccessor<AppDatabase>, AuditedWriter {
  /// Raw JSON value of a setting, or null when unset.
  Future<String?> readSetting(String clinicId, String key) async {
    final row =
        await (select(attachedDatabase.settings)..where(
              (t) => t.clinicId.equals(clinicId) & t.settingKey.equals(key),
            ))
            .getSingleOrNull();
    return row?.valueJson;
  }

  /// Stream of a setting's raw JSON value.
  Stream<String?> watchSetting(String clinicId, String key) =>
      (select(attachedDatabase.settings)..where(
            (t) => t.clinicId.equals(clinicId) & t.settingKey.equals(key),
          ))
          .watchSingleOrNull()
          .map((r) => r?.valueJson);

  /// Writes a setting and audits it as a settings change.
  Future<void> writeSetting(
    ActorContext ctx,
    String key,
    String valueJson, {
    DateTime? at,
  }) => writeTransaction(() async {
    final before = await readSetting(ctx.clinicId, key);
    final now = nowUtc(at);
    await into(attachedDatabase.settings).insertOnConflictUpdate(
      SettingsCompanion.insert(
        clinicId: ctx.clinicId,
        settingKey: key,
        valueJson: valueJson,
        updatedAt: now,
      ),
    );
    await recordWrite(
      ctx: ctx,
      action: AuditAction.settingsChange,
      entityType: 'Setting',
      entityId: '${ctx.clinicId}:$key',
      table: attachedDatabase.settings,
      before: before == null ? null : {'key': key, 'value': before},
      after: {'key': key, 'value': valueJson},
    );
  });

  /// Increments the counter stored under [key] and returns the new value,
  /// which is above [floor] (the highest number already taken) as well.
  /// Counters are device bookkeeping: they are not audited (the document
  /// that consumed the number is) and never queued for the server, so a
  /// phone that adopts a clinic starts without them and relies on [floor].
  Future<int> nextCounter(ActorContext ctx, String key, {int floor = 0}) =>
      writeTransaction(() async {
        final stored = counterFromJson(await readSetting(ctx.clinicId, key));
        final next = (stored > floor ? stored : floor) + 1;
        await into(attachedDatabase.settings).insertOnConflictUpdate(
          SettingsCompanion.insert(
            clinicId: ctx.clinicId,
            settingKey: key,
            valueJson: counterToJson(next),
            updatedAt: nowUtc(),
          ),
        );
        return next;
      });

  /// Four upper-case alphanumerics from the start of [deviceId] (device ids
  /// are UUID v4, so these are the first four hex digits), padded when the
  /// id is shorter.
  static String deviceCode(String deviceId) {
    final cleaned = deviceId
        .replaceAll(RegExp('[^A-Za-z0-9]'), '')
        .toUpperCase();
    return cleaned.padRight(4, '0').substring(0, 4);
  }

  /// Device id recorded as the clinic's primary device, or null when unset.
  Future<String?> primaryDeviceId(String clinicId) async =>
      stringSettingFromJson(
        await readSetting(clinicId, SettingKeys.primaryDeviceId),
      );

  /// Records [deviceId] as the clinic's primary device (audited).
  Future<void> setPrimaryDevice(ActorContext ctx, String deviceId) =>
      writeSetting(
        ctx,
        SettingKeys.primaryDeviceId,
        stringSettingToJson(deviceId),
      );

  /// Whether the actor's device is the clinic's primary device. When no
  /// primary is recorded (a clinic created before the setting existed),
  /// the device that created the clinic acts as primary without recording
  /// it: the role is recorded only after a completed pull, against what the
  /// server holds ([publishPrimaryDevice]), so an offline mint can never
  /// overwrite a primary another phone recorded there. Any other device,
  /// such as a phone that adopted the clinic before the creating phone's
  /// setting reached the server, is not primary and mints device-coded
  /// numbers.
  Future<bool> isPrimaryDevice(ActorContext ctx) async {
    final primary = await primaryDeviceId(ctx.clinicId);
    if (primary != null) return primary == ctx.deviceId;
    return createdClinicHere(ctx);
  }

  /// Whether the actor's device created the clinic: the clinic's `create`
  /// audit event, written by `createClinic` with the clinic row, names this
  /// device. Audit events are never pushed, so a phone that pulled the
  /// clinic holds no such event of its own.
  Future<bool> createdClinicHere(ActorContext ctx) async {
    final rows = await customSelect(
      'SELECT 1 FROM audit_events WHERE clinic_id = ? AND entity_type = ? '
      'AND entity_id = ? AND action = ? AND device_id = ? LIMIT 1',
      variables: [
        Variable.withString(ctx.clinicId),
        Variable.withString('Clinic'),
        Variable.withString(ctx.clinicId),
        Variable.withString(AuditAction.create.name),
        Variable.withString(ctx.deviceId),
      ],
    ).get();
    return rows.isNotEmpty;
  }

  /// Whether [publishPrimaryDevice] would write: the actor's device created
  /// the clinic and the role is unrecorded, or recorded for this device
  /// only by a seed (no audit event of this device's: builds before the
  /// setting was audited). The sync engine checks the server's row before
  /// letting it write.
  Future<bool> wouldPublishPrimaryDevice(ActorContext ctx) async {
    if (!await createdClinicHere(ctx)) return false;
    final primary = await primaryDeviceId(ctx.clinicId);
    if (primary == null) return true;
    if (primary != ctx.deviceId) return false;
    final audited = await customSelect(
      'SELECT 1 FROM audit_events WHERE clinic_id = ? '
      'AND entity_type = ? AND entity_id = ? AND device_id = ? LIMIT 1',
      variables: [
        Variable.withString(ctx.clinicId),
        Variable.withString('Setting'),
        Variable.withString('${ctx.clinicId}:${SettingKeys.primaryDeviceId}'),
        Variable.withString(ctx.deviceId),
      ],
    ).get();
    return audited.isEmpty;
  }

  /// Records the actor's device as the primary through the audited writer
  /// (queued for the server) when [wouldPublishPrimaryDevice] holds: the
  /// creating phone claims a role nobody recorded, or queues one it only
  /// seeded. Call only when the server holds no `device.primary` (the sync
  /// engine checks after each pull); otherwise [acceptPrimaryDevice].
  /// Returns whether it wrote.
  Future<bool> publishPrimaryDevice(ActorContext ctx) =>
      writeTransaction(() async {
        if (!await wouldPublishPrimaryDevice(ctx)) return false;
        await setPrimaryDevice(ctx, ctx.deviceId);
        return true;
      });

  /// Stores the server's `device.primary` ([deviceId], as of the server's
  /// [updatedAt]) the way a pull writes it, with no audit event or outbox
  /// row. Used when this phone's seeded value survived the pull only
  /// because its own clock ran ahead of the server's.
  Future<void> acceptPrimaryDevice(
    String clinicId,
    String deviceId, {
    required DateTime updatedAt,
  }) => into(attachedDatabase.settings).insertOnConflictUpdate(
    SettingsCompanion.insert(
      clinicId: clinicId,
      settingKey: SettingKeys.primaryDeviceId,
      valueJson: stringSettingToJson(deviceId),
      updatedAt: updatedAt.toUtc(),
    ),
  );

  /// Mints the next patient number: `P-00001` on the primary device,
  /// `P-<code>-00001` elsewhere, each from its own counter and above the
  /// highest number of its form already in the clinic's patients, or in
  /// [alsoTaken] (numbers about to be written, such as a pulled page).
  Future<String> mintPatientNumber(
    ActorContext ctx, {
    Iterable<String> alsoTaken = const [],
  }) => writeTransaction(() async {
    final primary = await isPrimaryDevice(ctx);
    final code = deviceCode(ctx.deviceId);
    final head = primary ? 'P-' : 'P-$code-';
    final stored = await highestNumber(
      attachedDatabase,
      table: 'patients',
      column: 'patient_number',
      clinicId: ctx.clinicId,
      headGlob: globLiteral(head),
      headLength: head.length,
    );
    final pending = highestIn(alsoTaken, head);
    final n = await nextCounter(
      ctx,
      primary
          ? SettingKeys.patientNumberCounter
          : '${SettingKeys.patientNumberCounter}.$code',
      floor: stored > pending ? stored : pending,
    );
    return '$head${n.toString().padLeft(5, '0')}';
  });

  /// Mints the next local draft number for [prefix] (`INV` or `EST`):
  /// `DRAFT-INV-yyyyMM-<code>-0001`, from a per-device counter (one
  /// sequence across months) and above the highest draft number of this
  /// device code already in the clinic's invoices or estimates.
  Future<String> mintLocalDraftNumber(
    ActorContext ctx,
    String prefix, {
    DateTime? now,
  }) => writeTransaction(() async {
    final code = deviceCode(ctx.deviceId);
    final (counterKey, table) = switch (prefix) {
      'INV' => (SettingKeys.draftInvoiceCounter, 'invoices'),
      'EST' => (SettingKeys.draftEstimateCounter, 'estimates'),
      _ => ('counter.draft$prefix', null),
    };
    final floor = table == null
        ? 0
        : await highestNumber(
            attachedDatabase,
            table: table,
            column: 'number',
            clinicId: ctx.clinicId,
            headGlob:
                '${globLiteral('DRAFT-$prefix-')}${globDigit * 6}'
                '${globLiteral('-$code-')}',
            headLength: 'DRAFT-$prefix-'.length + 6 + '-$code-'.length,
          );
    final n = await nextCounter(ctx, '$counterKey.$code', floor: floor);
    final at = nowUtc(now);
    final month = at.month.toString().padLeft(2, '0');
    return 'DRAFT-$prefix-${at.year}$month-$code-${n.toString().padLeft(4, '0')}';
  });

  /// Mints the next sterilisation cycle (load) number like a patient
  /// number: `SC-00001` on the primary device, `SC-<code>-00001` on any
  /// other, each above the highest number of its form already in the
  /// clinic's register. A load number must be unique and a logged cycle is
  /// never changed, so two phones logging loads offline must not be able to
  /// mint the same one.
  Future<String> mintCycleNumber(ActorContext ctx) => _mintDocumentNumber(
    ctx,
    prefix: 'SC',
    counterKey: SettingKeys.sterilisationCycleCounter,
    table: 'sterilisation_cycles',
    column: 'cycle_number',
  );

  /// Mints the number an estimate is issued with, like a patient number:
  /// `EST-00001` on the primary device, `EST-<code>-00001` on any other,
  /// each above the highest number of its form already in the clinic's
  /// estimates. It is minted on the phone, with or without a network, and
  /// is final: the patient is handed the estimate under this number and the
  /// server keeps it as sent, so it prints the same every time.
  Future<String> mintEstimateNumber(ActorContext ctx) => _mintDocumentNumber(
    ctx,
    prefix: 'EST',
    counterKey: SettingKeys.estimateNumberCounter,
    table: 'estimates',
    column: 'number',
  );

  /// `<prefix>-00001` on the primary device from [counterKey],
  /// `<prefix>-<code>-00001` on any other from `<counterKey>.<code>`, above
  /// the highest number of that form already in [column] of the clinic's
  /// rows in [table].
  Future<String> _mintDocumentNumber(
    ActorContext ctx, {
    required String prefix,
    required String counterKey,
    required String table,
    required String column,
  }) => writeTransaction(() async {
    final primary = await isPrimaryDevice(ctx);
    final code = deviceCode(ctx.deviceId);
    final head = primary ? '$prefix-' : '$prefix-$code-';
    final floor = await highestNumber(
      attachedDatabase,
      table: table,
      column: column,
      clinicId: ctx.clinicId,
      headGlob: globLiteral(head),
      headLength: head.length,
    );
    final n = await nextCounter(
      ctx,
      primary ? counterKey : '$counterKey.$code',
      floor: floor,
    );
    return '$head${n.toString().padLeft(5, '0')}';
  });

  /// Loads the clinic's GST rate history as every reader takes it
  /// ([gstRateTableFromSetting]): India defaults for a class without rows.
  Future<GstRateTable> loadGstRateTable(String clinicId) async =>
      gstRateTableFromSetting(
        await readSetting(clinicId, SettingKeys.gstRates),
      );
}
