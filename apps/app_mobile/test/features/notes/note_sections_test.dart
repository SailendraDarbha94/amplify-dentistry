/// The collapsible sections of the note editor. A tile keeps its open or
/// closed state in page storage; the field inside must not read that slot
/// as its scroll offset.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart';

void main() {
  late AppTestEnv env;

  setUp(() async => env = await AppTestEnv.open(withPatient: true));
  tearDown(() => env.close());

  Finder field(String key) => find.byKey(ValueKey('note-$key'));

  Future<void> tapTitle(WidgetTester tester, String title) async {
    final tile = find.text(title);
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    await tester.tap(tile);
    await settle(tester, frames: 12);
    expect(tester.takeException(), isNull, reason: 'tapping "$title"');
  }

  testWidgets('every closed section opens to a field that takes text', (
    tester,
  ) async {
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/notes/new');
    for (final (title, key) in const [
      ('Past dental history', 'pastDentalHistory'),
      ('Past medical history', 'pastMedicalHistory'),
      ('Personal history', 'personalHistory'),
    ]) {
      expect(field(key), findsNothing);
      await tapTitle(tester, title);
      expect(field(key), findsOneWidget);
      await tester.enterText(field(key), 'Dictated $title');
      await settle(tester);
      expect(tester.takeException(), isNull);
    }
    // With sub-sections: the three fields of the intraoral examination.
    await tapTitle(tester, 'Intraoral examination');
    for (final key in const [
      'intraoralExamination',
      'intraoralSoftTissue',
      'intraoralHardTissue',
    ]) {
      expect(field(key), findsOneWidget);
    }
  });

  testWidgets('an open section closes and opens again', (tester) async {
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/notes/new');
    expect(field('chiefComplaint'), findsOneWidget);
    await tapTitle(tester, 'Chief complaint');
    expect(field('chiefComplaint'), findsNothing);
    await tapTitle(tester, 'Chief complaint');
    expect(field('chiefComplaint'), findsOneWidget);
  });

  testWidgets('a section opened by hand is still open after it was '
      'scrolled away', (tester) async {
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/notes/new');
    await tapTitle(tester, 'Past dental history');
    await tester.enterText(field('pastDentalHistory'), 'Extraction of 46');
    await settle(tester);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Follow-up'),
      300,
      scrollable: list,
    );
    await settle(tester);
    expect(find.text('Past dental history'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Past dental history'),
      -300,
      scrollable: list,
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(field('pastDentalHistory'), findsOneWidget);
    expect(find.text('Extraction of 46'), findsOneWidget);
  });
}
