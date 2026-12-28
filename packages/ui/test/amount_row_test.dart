import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'text_fit.dart';

void main() {
  setUpAll(loadRoboto);

  testWidgets('amounts share a right edge and stay whole beside a long label', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(32),
            child: Column(
              children: [
                AmountRow(label: 'Subtotal', amount: '₹15,000.00'),
                AmountRow(
                  label: 'Phase 2: crowns and bridges after healing',
                  amount: '₹1,25,000.00',
                ),
                AmountRow(
                  label: 'Grand total',
                  amount: '₹1,40,000.00',
                  emphasis: MoneyEmphasis.strong,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(textFaults(tester), isEmpty);
    final right = {
      for (final a in ['₹15,000.00', '₹1,25,000.00', '₹1,40,000.00'])
        tester.getTopRight(find.text(a)).dx.round(),
    };
    expect(right, {360 - 32});
  });
}
