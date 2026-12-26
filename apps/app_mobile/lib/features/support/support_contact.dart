/// How a clinic reaches the app's maker: a WhatsApp number, an email address
/// and a phone number, each optional, read from the build
/// (`--dart-define-from-file=env.json`: `SUPPORT_WHATSAPP`, `SUPPORT_EMAIL`,
/// `SUPPORT_PHONE`). They are the maker's to choose and are not in the
/// repository; a build without them shows the contact page with no way to
/// write, and says so.
library;

import 'package:ampdent_messaging/ampdent_messaging.dart' show whatsappDeepLink;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The maker's contact details for this build. A value that is not in its
/// shape counts as not set.
@immutable
class SupportContact {
  /// Creates contact details; empty strings mean "not set".
  const SupportContact({this.whatsapp = '', this.email = '', this.phone = ''});

  /// Reads `SUPPORT_WHATSAPP`, `SUPPORT_EMAIL` and `SUPPORT_PHONE` from the
  /// dart-defines.
  const SupportContact.fromEnvironment()
    : this(
        whatsapp: const String.fromEnvironment('SUPPORT_WHATSAPP'),
        email: const String.fromEnvironment('SUPPORT_EMAIL'),
        phone: const String.fromEnvironment('SUPPORT_PHONE'),
      );

  /// WhatsApp number with its country code, as given (`+91 90000 00001`).
  final String whatsapp;

  /// Email address.
  final String email;

  /// Phone number to call, with its country code, as given.
  final String phone;

  static final RegExp _email = RegExp(
    r'^[A-Za-z0-9._%+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$',
  );

  /// The digits of an international number, or null: a plus, then 8 to 15
  /// digits, with spaces, dashes and brackets allowed between them.
  static String? _digits(String number) {
    final trimmed = number.trim();
    if (!RegExp(r'^\+[0-9 ()\-]+$').hasMatch(trimmed)) return null;
    final digits = trimmed.replaceAll(RegExp('[^0-9]'), '');
    return digits.length < 8 || digits.length > 15 ? null : digits;
  }

  /// The WhatsApp number to show, or null when none is set.
  String? get whatsappNumber =>
      _digits(whatsapp) == null ? null : whatsapp.trim();

  /// The email address to show, or null when none is set.
  String? get emailAddress =>
      _email.hasMatch(email.trim()) ? email.trim() : null;

  /// The phone number to show, or null when none is set.
  String? get phoneNumber => _digits(phone) == null ? null : phone.trim();

  /// Whether the clinic has any way to write or call.
  bool get hasAny =>
      whatsappNumber != null || emailAddress != null || phoneNumber != null;

  /// Opens a WhatsApp chat with the maker, [text] typed in and not sent.
  Uri? whatsappLink(String text) {
    final digits = _digits(whatsapp);
    return digits == null ? null : whatsappDeepLink(digits, text);
  }

  /// Opens the mail app on a new message to the maker.
  Uri? emailLink({required String subject, required String body}) {
    final address = emailAddress;
    if (address == null) return null;
    return Uri.parse(
      'mailto:$address?subject=${Uri.encodeComponent(subject)}'
      '&body=${Uri.encodeComponent(body)}',
    );
  }

  /// Opens the dialler on the maker's number.
  Uri? get phoneLink {
    final digits = _digits(phone);
    return digits == null ? null : Uri.parse('tel:+$digits');
  }
}

/// The maker's contact details; `main` uses the build's, tests override it.
final Provider<SupportContact> supportContactProvider =
    Provider<SupportContact>((ref) => const SupportContact.fromEnvironment());
