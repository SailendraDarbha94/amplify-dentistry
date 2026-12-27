/// The maker's contact details as a build names them
/// (`lib/features/support/support_contact.dart`) and the app-details text
/// (`support_details.dart`).
library;

import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:ampdent_mobile/features/support/support_contact.dart';
import 'package:ampdent_mobile/features/support/support_details.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  group('SupportContact', () {
    test('a build that names nothing has no way to write', () {
      const contact = SupportContact();
      expect(contact.hasAny, isFalse);
      expect(contact.whatsappNumber, isNull);
      expect(contact.emailAddress, isNull);
      expect(contact.phoneNumber, isNull);
      expect(contact.whatsappLink('hello'), isNull);
      expect(contact.emailLink(subject: 's', body: 'b'), isNull);
      expect(contact.phoneLink, isNull);
    });

    test('WhatsApp: a chat with the number, the text typed in', () {
      const contact = SupportContact(whatsapp: ' +91 90000 00001 ');
      expect(contact.hasAny, isTrue);
      expect(contact.whatsappNumber, '+91 90000 00001');
      final link = contact.whatsappLink(
        'Amplify Dentistry 0.1.0 (Android)\n\n',
      )!;
      expect(link.scheme, 'https');
      expect(link.host, 'wa.me');
      expect(link.path, '/919000000001');
      expect(
        link.queryParameters['text'],
        'Amplify Dentistry 0.1.0 (Android)\n\n',
      );
    });

    test('email: a new message with subject and opening', () {
      const contact = SupportContact(email: 'help@example.com');
      expect(contact.emailAddress, 'help@example.com');
      final link = contact.emailLink(
        subject: 'Amplify Dentistry: question',
        body: 'Amplify Dentistry 0.1.0 (Android)\n\n',
      )!;
      expect(link.scheme, 'mailto');
      expect(link.path, 'help@example.com');
      expect(
        '$link',
        'mailto:help@example.com?subject=Amplify%20Dentistry%3A%20question'
            '&body=Amplify%20Dentistry%200.1.0%20(Android)%0A%0A',
      );
    });

    test('phone: the dialler on the number', () {
      const contact = SupportContact(phone: '+91-90000-00002');
      expect(contact.phoneNumber, '+91-90000-00002');
      expect('${contact.phoneLink}', 'tel:+919000000002');
    });

    test('a value that is not in shape counts as not set', () {
      for (final number in [
        '90000 00001', // no country code
        '+91 9000', // too short
        '+91 90000 00001 00000 00', // too long
        '+91 90000 0000x',
        'call us',
        '',
      ]) {
        final contact = SupportContact(whatsapp: number, phone: number);
        expect(contact.whatsappNumber, isNull, reason: number);
        expect(contact.phoneNumber, isNull, reason: number);
        expect(contact.hasAny, isFalse, reason: number);
      }
      for (final address in [
        'help',
        'help@',
        '@example.com',
        'help@example',
        'help @example.com',
        'help@example.com?cc=other@example.com',
        '',
      ]) {
        expect(
          SupportContact(email: address).emailAddress,
          isNull,
          reason: address,
        );
      }
    });
  });

  group('appDetailsText', () {
    const environment = ErrorEnvironment(
      appVersion: '0.1.0',
      platform: 'android',
      osVersion: 'Linux 6.1.0 #1 SMP',
    );

    setUpAll(() => initializeDateFormatting('en_IN'));

    test('with nothing waiting: the build and the system', () {
      expect(
        appDetailsText(
          appName: 'Amplify Dentistry',
          environment: environment,
          waiting: const [],
        ),
        'Amplify Dentistry 0.1.0\n'
        'Android: Linux 6.1.0 #1 SMP',
      );
    });

    test('one line per waiting report: class, code, place, count, day', () {
      final report = ErrorReport.build(
        id: 'eeeeeeee-0000-4000-8000-000000000001',
        kind: ErrorKind.logged,
        errorType: 'PostgrestException',
        code: '42501',
        stack: 'PaymentSheet._save (package:ampdent_mobile/features/billing/payment_sheet.dart:212:9)',
        firstAt: DateTime(2026, 12, 24, 10),
        lastAt: DateTime(2026, 12, 26, 10),
        count: 3,
        environment: environment,
      );
      final other = ErrorReport.build(
        id: 'eeeeeeee-0000-4000-8000-000000000002',
        kind: ErrorKind.uncaught,
        errorType: 'StateError',
        stack: '',
        firstAt: DateTime(2026, 12, 25, 10),
        environment: environment,
      );
      expect(
        appDetailsText(
          appName: 'Amplify Dentistry',
          environment: environment,
          waiting: [report, other],
        ).split('\n'),
        [
          'Amplify Dentistry 0.1.0',
          'Android: Linux 6.1.0 #1 SMP',
          'Error reports waiting: 2',
          '- PostgrestException [42501] at PaymentSheet._save '
              '(package:ampdent_mobile/features/billing/payment_sheet.dart:212), '
              '3 times, 26 Dec 2026',
          '- StateError, 25 Dec 2026',
        ],
      );
    });

    test('names the system as people do', () {
      expect(systemName('android'), 'Android');
      expect(systemName('ios'), 'iPhone');
      expect(systemName('other'), 'other');
    });
  });
}
