// The next visit section of the review page and the approve button's new
// label on the smallest phone (360 x 800), drawn in the phone's own font:
// no word is broken over two lines, nothing is cut short, nothing overflows.

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/features/dantai/dantai_review_next_visit.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../../../../packages/ui/test/text_fit.dart';

/// The longest the server lets the dentist's words and the reason be.
final DictatedNextVisit _long = DictatedNextVisit(
  count: 6,
  unit: NextVisitUnit.months,
  said:
      ('review after six months for the recall examination and scaling, '
              'earlier if the sensitivity comes back before that')
          .padRight(maxNextVisitSaidLength, '.'),
  reason:
      'recall examination, scaling and a radiograph of the lower left '
      'molars if needed',
);

Future<void> _pump(WidgetTester tester, List<Widget> children) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    AppStringsScope(
      strings: AppStrings.en,
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          // The review page's own padding.
          body: ListView(padding: AppSpacing.screenPadding, children: children),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _faults(WidgetTester tester) => [
  if (tester.takeException() case final Object error)
    'threw ${'$error'.split('\n').first}',
  for (final fault in smallPhoneFaults(tester)) '$fault',
];

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_IN');
    await loadRoboto();
  });

  testWidgets('the next visit section fits at 360 wide', (tester) async {
    // A Wednesday in September: the widest day the card can show.
    final offer = NextVisitOffer.of(_long, now: DateTime(2026, 3, 30, 9))!;
    expect(offer.startsAt, DateTime(2026, 9, 30, 9));
    expect(_long.reason, hasLength(lessThanOrEqualTo(80)));
    await _pump(tester, [
      NextVisitCard(offer: offer, included: true, onChanged: (_) {}),
      const SizedBox(height: AppSpacing.md),
      NextVisitCard(
        offer: NextVisitOffer.of(
          const DictatedNextVisit(weekday: DateTime.wednesday),
          now: DateTime(2026, 9, 23, 9),
        )!,
        included: false,
        afterPrescription: true,
        onChanged: (_) {},
      ),
    ]);
    // "Sept" in Indian English.
    final day = find.text('${AppFormat.weekdayDate(offer.startsAt)} 2026');
    expect(day, findsNWidgets(2));
    expect(find.text(DantaiStrings.nextVisitHint), findsOneWidget);
    expect(find.text(DantaiStrings.nextVisitHintAfterRx), findsOneWidget);
    expect(find.textContaining('For: recall examination'), findsOneWidget);
    final problems = _faults(tester);
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  testWidgets('"Approve, then booking" fits the approve button at 360 wide', (
    tester,
  ) async {
    await _pump(tester, [
      BigActionButton(
        label: DantaiStrings.approveThenBook,
        icon: Icons.check,
        onPressed: () {},
      ),
    ]);
    final problems = _faults(tester);
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
