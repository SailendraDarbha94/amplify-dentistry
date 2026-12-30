import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/appointments/appointment_form_model.dart'
    show dayKey;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Someone compared a day's payments with the cash box and the bank.
///
/// Only the last check is kept, as the clinic setting
/// [SettingKeys.moneyCheck]: it syncs to the clinic's other phones, and the
/// audit log holds every earlier one.
@immutable
class MoneyCheck {
  /// Creates a check.
  const MoneyCheck({
    required this.day,
    required this.total,
    required this.checkedBy,
    required this.checkedAt,
  });

  /// The check in a stored [json]; null when there is none or it cannot be
  /// read, which only means the day has to be checked again.
  static MoneyCheck? parse(String? json) {
    if (json == null) return null;
    try {
      final map = (jsonDecode(json) as Map).cast<String, Object?>();
      return MoneyCheck(
        day: map['day']! as String,
        total: Money.paise(map['paise']! as int),
        checkedBy: map['by']! as String,
        checkedAt: DateTime.parse(map['at']! as String),
      );
    } on Object {
      return null;
    }
  }

  /// The local day, as [dayKey].
  final String day;

  /// What the app showed when it was compared.
  final Money total;

  /// The member who did.
  final String checkedBy;

  /// When.
  final DateTime checkedAt;

  /// Whether this check still stands for [date] with [now] on the books: a
  /// payment or refund recorded after it asks for another look.
  bool covers(DateTime date, Money now) => day == dayKey(date) && total == now;

  /// The stored form.
  String toJsonText() => jsonEncode({
    'day': day,
    'paise': total.paise,
    'by': checkedBy,
    'at': checkedAt.toUtc().toIso8601String(),
  });
}

/// The clinic's last money check, live.
final StreamProvider<MoneyCheck?> moneyCheckProvider =
    StreamProvider<MoneyCheck?>((ref) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(null);
      return ref
          .watch(clinicRepositoryProvider)
          .watchSetting(clinicId, SettingKeys.moneyCheck)
          .map(MoneyCheck.parse);
    });
