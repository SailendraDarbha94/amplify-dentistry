import 'package:ampdent_core/ampdent_core.dart';
import 'package:test/test.dart';

void main() {
  group('upiPayLink', () {
    test('carries the UPI id, name, amount, currency and note', () {
      final link = upiPayLink(
        vpa: 'smile@okbank',
        payeeName: 'Smile Dental',
        amount: const Money.paise(125050),
        note: 'INV/2026-27/0001',
      );
      expect(
        link,
        'upi://pay?pa=smile@okbank&pn=Smile%20Dental&am=1250.50&cu=INR'
        '&tn=INV%2F2026-27%2F0001',
      );
      final read = Uri.parse(link);
      expect(read.scheme, 'upi');
      expect(read.host, 'pay');
      expect(read.queryParameters, {
        'pa': 'smile@okbank',
        'pn': 'Smile Dental',
        'am': '1250.50',
        'cu': 'INR',
        'tn': 'INV/2026-27/0001',
      });
    });

    test('a space is %20 and never a plus sign', () {
      final link = upiPayLink(
        vpa: 'smile.dental-1@okbank',
        payeeName: 'Smile & Shine Dental Care',
        amount: const Money.rupees(500),
      );
      expect(link, isNot(contains('+')));
      expect(link, contains('pa=smile.dental-1@okbank&'));
      expect(link, contains('pn=Smile%20%26%20Shine%20Dental%20Care&'));
    });

    test('the amount always has two decimals', () {
      String am(Money m) =>
          Uri.parse(upiPayLink(vpa: 'a@b', payeeName: 'C', amount: m))
              .queryParameters['am']!;
      expect(am(const Money.rupees(15440)), '15440.00');
      expect(am(const Money.paise(5)), '0.05');
      expect(am(const Money.paise(100000050)), '1000000.50');
    });

    test('a blank note or name is left out', () {
      final link = upiPayLink(
        vpa: ' smile@okbank ',
        payeeName: ' ',
        amount: const Money.rupees(1),
        note: '  ',
      );
      expect(link, 'upi://pay?pa=smile@okbank&am=1.00&cu=INR');
    });

    test('refuses a blank UPI id and an amount that is not positive', () {
      expect(
        () => upiPayLink(
          vpa: ' ',
          payeeName: 'Smile Dental',
          amount: const Money.rupees(1),
        ),
        throwsArgumentError,
      );
      for (final amount in const [Money.zero(), Money.paise(-100)]) {
        expect(
          () => upiPayLink(
            vpa: 'smile@okbank',
            payeeName: 'Smile Dental',
            amount: amount,
          ),
          throwsArgumentError,
        );
      }
    });
  });

  test('hasUpiId is false for null and blank', () {
    expect(hasUpiId(null), isFalse);
    expect(hasUpiId('  '), isFalse);
    expect(hasUpiId('smile@okbank'), isTrue);
  });
}
