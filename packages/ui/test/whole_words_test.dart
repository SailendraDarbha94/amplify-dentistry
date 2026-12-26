import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_app.dart';
import 'text_fit.dart';

/// [child] in a box [width] wide, at the top left of the screen.
Widget _boxed(double width, Widget child) => testApp(
  Align(
    alignment: Alignment.topLeft,
    child: SizedBox(width: width, child: child),
  ),
);

void main() {
  // The test font draws every letter as a square of the font size, so at
  // size 10 a text is ten pixels wide per letter.
  const style = TextStyle(fontSize: 10, height: 1, letterSpacing: 0);

  group('WholeWords', () {
    RenderWholeWords render(WidgetTester tester) =>
        tester.renderObject<RenderWholeWords>(find.byType(WholeWords));

    testWidgets('leaves a label alone when its words fit', (tester) async {
      await tester.pumpWidget(
        _boxed(120, const Text('New patient', style: style)),
      );
      final bare = tester.getSize(find.text('New patient'));
      await tester.pumpWidget(
        _boxed(120, const WholeWords(child: Text('New patient', style: style))),
      );
      expect(render(tester).scale, 1);
      expect(tester.getSize(find.byType(WholeWords)), bare);
      expect(tester.getSize(find.text('New patient')), bare);
    });

    testWidgets('wraps between words before it draws anything smaller', (
      tester,
    ) async {
      await tester.pumpWidget(
        _boxed(80, const WholeWords(child: Text('New patient', style: style))),
      );
      expect(render(tester).scale, 1);
      expect(tester.getSize(find.byType(WholeWords)).height, 20);
      expect(textFaults(tester), isEmpty);
    });

    testWidgets('draws a word that is too wide smaller instead of breaking '
        'it', (tester) async {
      // Without it, the 110 px word breaks in an 80 px box.
      await tester.pumpWidget(
        _boxed(80, const Text('Appointment', style: style)),
      );
      expect(textFaults(tester).single.brokenWord, isTrue);

      await tester.pumpWidget(
        _boxed(80, const WholeWords(child: Text('Appointment', style: style))),
      );
      expect(textFaults(tester), isEmpty);
      expect(render(tester).scale, closeTo(80 / 110, 0.01));
      final size = tester.getSize(find.byType(WholeWords));
      expect(size.width, lessThanOrEqualTo(80));
      expect(size.height, closeTo(10 * 80 / 110, 0.2), reason: 'one line');
      // The label is still found by its text, and where it is drawn.
      expect(
        tester.getRect(find.text('Appointment')).width,
        lessThanOrEqualTo(80),
      );
    });

    testWidgets('keeps two lines when only the longer word is too wide', (
      tester,
    ) async {
      await tester.pumpWidget(
        _boxed(
          80,
          const WholeWords(
            child: Text(
              'New appointment',
              style: style,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
      expect(textFaults(tester), isEmpty);
      expect(render(tester).scale, closeTo(80 / 110, 0.01));
      expect(
        tester.getSize(find.byType(WholeWords)).height,
        closeTo(20 * 80 / 110, 0.3),
        reason: 'two lines',
      );
    });

    testWidgets('never draws below its smallest size', (tester) async {
      await tester.pumpWidget(
        _boxed(
          40,
          const WholeWords(
            minScale: 0.8,
            child: Text('Appointment', style: style),
          ),
        ),
      );
      expect(render(tester).scale, 0.8);
    });

    testWidgets('answers the sizes a parent asks for before layout', (
      tester,
    ) async {
      // IntrinsicHeight asks for the height at a width without laying out.
      await tester.pumpWidget(
        _boxed(
          80,
          const IntrinsicHeight(
            child: WholeWords(child: Text('Appointment', style: style)),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(IntrinsicHeight)).height,
        closeTo(10 * 80 / 110, 0.2),
      );
    });
  });

  group('OneLine', () {
    testWidgets('draws a text that is too long smaller, whole and on one '
        'line', (tester) async {
      await tester.pumpWidget(
        _boxed(100, const OneLine('Send confirmation', style: style)),
      );
      expect(textFaults(tester), isEmpty);
      final box = tester.getSize(find.byType(OneLine));
      expect(box.width, 100);
      expect(box.height, closeTo(10 * 100 / 170, 0.2));
    });

    testWidgets('leaves a text that fits at its own size', (tester) async {
      await tester.pumpWidget(_boxed(100, const OneLine('Book', style: style)));
      expect(tester.getSize(find.text('Book')), const Size(40, 10));
    });
  });

  group('on a 360 px phone, in the phone\'s own font', () {
    setUpAll(loadRoboto);

    testWidgets('a shortcut tile keeps each word of its label whole', (
      tester,
    ) async {
      // Three tiles across a 360 px phone are 104 px wide each.
      for (final label in const [
        'Appointment',
        'Compliance',
        'Prescription',
        'New patient',
        'Treatment plan',
      ]) {
        await tester.pumpWidget(
          _boxed(
            104,
            QuickActionTile(icon: Icons.event, label: label, onTap: () {}),
          ),
        );
        expect(textFaults(tester), isEmpty, reason: label);
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('an amount is drawn smaller, never cut', (tester) async {
      await tester.pumpWidget(
        _boxed(
          90,
          const MoneyText('₹1,25,000.00', emphasis: MoneyEmphasis.hero),
        ),
      );
      expect(textFaults(tester), isEmpty);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text('₹1,25,000.00'),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(tester.getSize(find.byType(MoneyText)).width, 90);
    });

    testWidgets('a phone number is drawn smaller, never cut', (tester) async {
      await tester.pumpWidget(_boxed(90, const PhoneText('9876543210')));
      expect(textFaults(tester), isEmpty);
      expect(find.text('+91 98765 43210'), findsOneWidget);
    });

    testWidgets('the big button keeps its whole label', (tester) async {
      await tester.pumpWidget(
        _boxed(
          200,
          BigActionButton(
            label: 'Record payment (₹1,11,800.00)',
            icon: Icons.payments_outlined,
            onPressed: () {},
          ),
        ),
      );
      expect(textFaults(tester), isEmpty);
    });

    testWidgets('a hint or an error under a narrow field wraps', (
      tester,
    ) async {
      await tester.pumpWidget(
        _boxed(
          126,
          const TextField(
            decoration: InputDecoration(
              labelText: 'Age',
              helperText: 'Required if DOB unknown',
            ),
          ),
        ),
      );
      expect(textFaults(tester), isEmpty);
      await tester.pumpWidget(
        _boxed(
          126,
          const TextField(
            decoration: InputDecoration(
              labelText: 'Age',
              errorText: 'Enter the age in years',
            ),
          ),
        ),
      );
      expect(textFaults(tester), isEmpty);
    });

    testWidgets('four tabs across the phone show their whole labels', (
      tester,
    ) async {
      await tester.pumpWidget(
        _boxed(
          360,
          const DefaultTabController(
            length: 4,
            child: TabBar(
              tabs: [
                Tab(text: 'Finding'),
                Tab(text: 'Procedure'),
                Tab(text: 'State'),
                Tab(text: 'History'),
              ],
            ),
          ),
        ),
      );
      expect(textFaults(tester), isEmpty);
    });

    testWidgets('a card keeps a sentence of explanation whole', (tester) async {
      await tester.pumpWidget(
        _boxed(
          328,
          const SectionCard(
            title: 'Total',
            subtitle:
                'Pre-tax patient estimate. GST, where a line is taxable, '
                'is shown per line and on the estimate.',
            child: SizedBox.shrink(),
          ),
        ),
      );
      expect(textFaults(tester), isEmpty);
    });
  });
}
