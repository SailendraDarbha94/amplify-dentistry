import 'package:ampdent_core/ampdent_core.dart';

import 'actor_context.dart';

/// Clinic (tenant) master data: the clinic row, chairs, members, settings
/// (GST rate history, display notation) and numbering counters.
abstract class ClinicRepository {
  /// Clinic by id.
  Future<Clinic?> getClinic(String clinicId);

  /// Stream of the clinic row.
  Stream<Clinic?> watchClinic(String clinicId);

  /// Creates the clinic and its default settings in one transaction: GST
  /// rates, notation and this device as the primary device through the
  /// audited writer (queued for the server), zeroed counters locally only.
  /// [ctx.clinicId] must equal [clinic.id].
  Future<Clinic> createClinic(ActorContext ctx, Clinic clinic);

  /// Updates the clinic row.
  Future<Clinic> updateClinic(ActorContext ctx, Clinic clinic);

  /// Chairs ordered by `sortOrder`.
  Future<List<Chair>> chairs(String clinicId, {bool includeInactive = false});

  /// Stream of chairs ordered by `sortOrder`.
  Stream<List<Chair>> watchChairs(
    String clinicId, {
    bool includeInactive = false,
  });

  /// Creates or updates a chair.
  Future<Chair> upsertChair(ActorContext ctx, Chair chair);

  /// Marks a chair inactive (soft delete).
  Future<Chair> deactivateChair(ActorContext ctx, String chairId);

  /// Members ordered by display name.
  Future<List<ClinicMember>> members(
    String clinicId, {
    bool includeInactive = false,
  });

  /// Stream of members.
  Stream<List<ClinicMember>> watchMembers(
    String clinicId, {
    bool includeInactive = false,
  });

  /// Member by id.
  Future<ClinicMember?> getMember(String memberId);

  /// Creates or updates a member.
  Future<ClinicMember> upsertMember(ActorContext ctx, ClinicMember member);

  /// Marks a member inactive (soft delete).
  Future<ClinicMember> deactivateMember(
    ActorContext ctx,
    String memberId, {
    String? reason,
  });

  /// Raw JSON value of a setting.
  Future<String?> getSetting(String clinicId, String key);

  /// Stream of a setting's raw JSON value.
  Stream<String?> watchSetting(String clinicId, String key);

  /// Writes a setting (audited as a settings change).
  Future<void> setSetting(ActorContext ctx, String key, String valueJson);

  /// GST rate history as the table every screen and bill reads
  /// (`gstRateTableFromSetting`): one row per class and effective date, and
  /// the India defaults (as `createClinic` seeds them) for any class without
  /// a row, such as every class of a clinic an older build created, on
  /// every phone but the one that created it.
  Future<GstRateTable> loadGstRateTable(String clinicId);

  /// The rows of [loadGstRateTable], by class then date.
  Future<List<GstRate>> loadGstRates(String clinicId);

  /// Puts [rate] in force for its class from its effectiveFrom
  /// (`GstRateTable.withRate`): the class's row on that date is replaced
  /// and every other date is kept. Reads and writes in one transaction, so
  /// it builds on the stored history, not on a screen's copy, and writes
  /// nothing when the history would not change. Returns the new table.
  /// Throws [ArgumentError] for an exempt health-care rate other than 0%.
  Future<GstRateTable> setGstRate(ActorContext ctx, GstRate rate);

  /// Display notation; the clinic's own default notation when unset.
  Future<ToothNotation> loadNotation(String clinicId);

  /// Saves the display notation.
  Future<void> saveNotation(ActorContext ctx, ToothNotation notation);

  /// Device id of the clinic's primary device (the one that mints plain
  /// `P-00001` numbers), or null when none is recorded yet.
  Future<String?> primaryDeviceId(String clinicId);

  /// Makes [deviceId] the clinic's primary device.
  Future<void> setPrimaryDevice(ActorContext ctx, String deviceId);

  /// Records this device as the primary (audited, queued for the server)
  /// when it created the clinic and the role is unrecorded or only seeded
  /// here. Call only when the server holds no `device.primary`: the sync
  /// engine checks after each pull. Returns whether it wrote; idempotent.
  Future<bool> publishPrimaryDevice(ActorContext ctx);

  /// Mints the next patient number: `P-00001`, `P-00002`, ... on the primary
  /// device; `P-<code>-00001` on any other device, where `code` is the first
  /// four characters of the device id, so numbers minted offline on several
  /// phones never collide on the server's unique index. Each sequence
  /// starts above the highest number of its form already in the clinic's
  /// patients. With no primary recorded, only the device that created the
  /// clinic takes the role.
  Future<String> nextPatientNumber(ActorContext ctx);

  /// Mints the next local draft invoice number
  /// (`DRAFT-INV-yyyyMM-<code>-0001`, device-unique).
  Future<String> nextDraftInvoiceNumber(ActorContext ctx, {DateTime? now});

  /// Mints the next local draft estimate number
  /// (`DRAFT-EST-yyyyMM-<code>-0001`, device-unique).
  Future<String> nextDraftEstimateNumber(ActorContext ctx, {DateTime? now});
}
