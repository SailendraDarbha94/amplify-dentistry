/// Keys and JSON codecs for the per-clinic `settings` table.
library;

import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';

/// Well-known setting keys.
abstract final class SettingKeys {
  /// JSON array of GST rate rows (see [gstRatesToJson]).
  static const String gstRates = 'gst.rates';

  /// Tooth notation shown in the UI (`ToothNotation.name`).
  static const String notation = 'display.notation';

  /// Counter behind `P-00001` patient numbers on the primary device. Other
  /// devices mint `P-<code>-00001` from `counter.patientNumber.<code>`.
  static const String patientNumberCounter = 'counter.patientNumber';

  /// Counter behind local `DRAFT-INV-yyyyMM-<code>-0001` invoice numbers;
  /// keyed per device as `counter.draftInvoice.<code>`.
  static const String draftInvoiceCounter = 'counter.draftInvoice';

  /// Counter behind the local `DRAFT-EST-yyyyMM-<code>-0001` number of an
  /// estimate still in draft; keyed per device as
  /// `counter.draftEstimate.<code>`.
  static const String draftEstimateCounter = 'counter.draftEstimate';

  /// Counter behind `EST-00001` estimate numbers on the primary device,
  /// minted when an estimate is issued. Other devices mint
  /// `EST-<code>-00001` from `counter.estimateNumber.<code>`.
  static const String estimateNumberCounter = 'counter.estimateNumber';

  /// Device id (JSON string) of the clinic's primary device: the only one
  /// that mints plain `P-00001` patient, `SC-00001` cycle and `EST-00001`
  /// estimate numbers.
  /// Written by `createClinic` with the creating device (audited, so it
  /// reaches every phone); when unset, the creating device acts as primary
  /// and records the role after a pull if the server holds none.
  static const String primaryDeviceId = 'device.primary';

  /// Counter behind `SC-00001` sterilisation cycle numbers on the primary
  /// device. Other devices mint `SC-<code>-00001` from
  /// `counter.sterilisationCycle.<code>`.
  static const String sterilisationCycleCounter = 'counter.sterilisationCycle';

  /// The last time a day's payments were compared with the cash box and the
  /// bank (the app's `MoneyCheck`): day, total, member and time. One row that
  /// the next check replaces; the audit log keeps the earlier ones.
  static const String moneyCheck = 'money.check';
}

/// JSON form of one [GstRate].
Map<String, Object?> gstRateToJson(GstRate rate) => {
  'gstClass': rate.gstClass.name,
  'ratePercent': rate.ratePercent,
  'inputTaxCreditAllowed': rate.inputTaxCreditAllowed,
  'effectiveFrom': dateToJson(rate.effectiveFrom),
};

/// Parses one [GstRate].
GstRate gstRateFromJson(Map<String, Object?> json) => GstRate(
  gstClass: enumFromJson(GstClass.values, json['gstClass']),
  ratePercent: json['ratePercent'] as num,
  inputTaxCreditAllowed: json['inputTaxCreditAllowed'] as bool,
  effectiveFrom: dateFromJson(json['effectiveFrom']),
);

/// Encodes a rate history as JSON text.
String gstRatesToJson(Iterable<GstRate> rates) =>
    jsonEncode(rates.map(gstRateToJson).toList());

/// Decodes a rate history from JSON text, rows as stored.
List<GstRate> gstRatesFromJson(String json) => (jsonDecode(json) as List)
    .map((e) => gstRateFromJson((e as Map).cast<String, Object?>()))
    .toList();

/// The rate table a `gst.rates` setting holds, as every reader takes it
/// (the GST settings page, the plan builder, invoices and estimates): one
/// row per class and effective date, plus the India defaults for any class
/// without a row. That covers an unset or empty setting and a history an
/// older build saved with a single class.
///
/// The stored rows go through the sort an older build's billing applied
/// (by date, with Dart's sort, which is not stable above 33 elements) before
/// the later row of a date wins, so a history an older build stacked keeps
/// the rate billing already charged. Once saved, a history has one row per
/// class and date and the sort changes nothing.
///
/// The one deliberate change to what a stored history is charged: an
/// exempt health-care row above 0%, which an older build let a clinic
/// save, is ignored: tax is never charged on an exempt supply.
GstRateTable gstRateTableFromSetting(String? json) {
  final stored = json == null ? <GstRate>[] : gstRatesFromJson(json);
  stored.sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
  final table = GstRateTable([
    for (final r in GstRateTable(stored).rates)
      if (r.gstClass != GstClass.exemptHealthcare || r.ratePercent == 0) r,
  ]);
  final present = {for (final r in table.rates) r.gstClass};
  final missing = [
    for (final r in GstRateTable.indiaDefaults().rates)
      if (!present.contains(r.gstClass)) r,
  ];
  return missing.isEmpty ? table : GstRateTable([...table.rates, ...missing]);
}

/// Encodes a counter value.
String counterToJson(int value) => jsonEncode({'value': value});

/// Decodes a counter value (null or malformed input yields 0).
int counterFromJson(String? json) {
  if (json == null) return 0;
  final decoded = jsonDecode(json);
  if (decoded is Map && decoded['value'] is int) return decoded['value'] as int;
  return 0;
}

/// Encodes an enum setting.
String enumSettingToJson(Enum value) => jsonEncode(value.name);

/// Decodes an enum setting, falling back to [fallback].
T enumSettingFromJson<T extends Enum>(
  List<T> values,
  String? json,
  T fallback,
) {
  if (json == null) return fallback;
  return enumFromJsonOrNull(values, jsonDecode(json)) ?? fallback;
}

/// Encodes a plain string setting.
String stringSettingToJson(String value) => jsonEncode(value);

/// Decodes a string setting (null or non-string input yields null).
String? stringSettingFromJson(String? json) {
  if (json == null) return null;
  final decoded = jsonDecode(json);
  return decoded is String ? decoded : null;
}
