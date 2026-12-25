/// The converter of the plan an estimate freezes at issue (kept apart from
/// `converters.dart`, which holds the storage conventions).
library;

import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:drift/drift.dart';

/// Stores the plan frozen on an estimate at issue as JSON.
class EstimatePlanSnapshotConverter
    extends TypeConverter<EstimatePlanSnapshot, String>
    with JsonTypeConverter2<EstimatePlanSnapshot, String, Object?> {
  /// Const constructor.
  const EstimatePlanSnapshotConverter();

  @override
  EstimatePlanSnapshot fromSql(String fromDb) => fromJson(jsonDecode(fromDb));

  @override
  String toSql(EstimatePlanSnapshot value) => jsonEncode(toJson(value));

  @override
  EstimatePlanSnapshot fromJson(Object? json) =>
      EstimatePlanSnapshot.fromJson((json as Map).cast<String, Object?>());

  @override
  Object? toJson(EstimatePlanSnapshot value) => value.toJson();
}
