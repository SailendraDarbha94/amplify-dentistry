/// On the screens: the tooth chart section's ticks and corrected teeth, and
/// the next visit's tick, are still there after "Dictate more" and after
/// the app was closed, as the review page's other corrections are.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

ToothId _t(String fdi) => ToothId.parse(fdi);

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

Future<void> _dictate(WidgetTester tester, DantaiTestEnv env) async {
  await _tap(tester, 'dantai-mic');
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
}

/// Whether the next visit, below the fold of the page, is ticked.
Future<bool> _visitTicked(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _key('dantai-next-visit'),
    150,
    scrollable: find.byType(Scrollable).first,
  );
  await settle(tester);
  return _ticked(tester, 'dantai-next-visit');
}

bool _ticked(WidgetTester tester, String key) =>
    tester.widget<CheckboxListTile>(_key(key)).value!;

Future<void> _changeTooth(WidgetTester tester, int row, String number) async {
  await _tap(tester, 'dantai-finding-tooth-$row');
  await tester.enterText(_key('dantai-finding-tooth-field'), number);
  await _tap(tester, 'dantai-finding-tooth-ok');
}

/// The app is closed and opened again, on the patient's page.
Future<DantaiTestEnv> _reopen(WidgetTester tester, DantaiTestEnv env) async {
  await settle(tester);
  await tester.pumpWidget(const SizedBox.shrink());
  final next = env.restart();
  await next.pumpApp(tester);
  return next;
}

final _caries36 = DictatedFinding(
  tooth: _t('36'),
  kind: DictatedFindingKind.caries,
  said: 'deep caries',
);
final _mobile31 = DictatedFinding(
  tooth: _t('31'),
  kind: DictatedFindingKind.mobility,
  said: 'grade 1 mobile',
  mobilityGrade: 1,
);
const _inAWeek = DictatedNextVisit(
  count: 1,
  unit: NextVisitUnit.weeks,
  said: 'review after one week',
);

DraftResult _draft(
  List<DictatedFinding> findings, {
  DictatedNextVisit visit = _inAWeek,
}) => DraftResult(
  draft: CaseDraft(
    note: const {'intraoralExamination': 'Deep caries lower left molar'},
    findings: findings,
    nextVisit: visit,
  ),
);

void main() {
  /// Dictates [first] and, on the review page, moves the caries to 37,
  /// unticks the mobile tooth and unticks the next visit.
  Future<DantaiTestEnv> reviewed(
    WidgetTester tester, {
    DraftResult? second,
  }) async {
    final env = await DantaiTestEnv.open();
    env.backend.heard.addAll(['deep caries 36 grade 1 mobile 31', 'and 46']);
    env.backend.drafts.addAll([
      _draft([_caries36, _mobile31]),
      ?second,
    ]);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');
    await _changeTooth(tester, 0, '37');
    await _tap(tester, 'dantai-finding-1');
    await _tap(tester, 'dantai-next-visit');
    return env;
  }

  void expectAsLeft(WidgetTester tester) {
    expect(find.text('Tooth 37: Caries'), findsOneWidget);
    expect(find.text(DantaiStrings.toothCorrected('36')), findsOneWidget);
    expect(_ticked(tester, 'dantai-finding-0'), isTrue);
    expect(_ticked(tester, 'dantai-finding-1'), isFalse);
  }

  testWidgets('leaving the page and closing the app lose no tick and no '
      'corrected tooth', (tester) async {
    var env = await reviewed(tester);
    addTearDown(() => env.close());
    await _tap(tester, 'dantai-dictate-more');
    await _tap(tester, 'dantai-review');
    expectAsLeft(tester);
    expect(await _visitTicked(tester), isFalse);

    env = await _reopen(tester, env);
    await _tap(tester, 'qa-dantai');
    await _tap(tester, 'dantai-review');
    expectAsLeft(tester);
    expect(await _visitTicked(tester), isFalse);

    await _tap(tester, 'dantai-approve');
    expect(env.location, '/patients/$testPatientId');
    final saved = (await env.repos.chart.findings(testPatientId)).single;
    expect(saved.tooth, _t('37'));
    expect(saved.description, 'Caries');
  });

  testWidgets('after more is dictated they stay with their findings, whatever '
      'the new order, and what is new arrives as it always does', (
    tester,
  ) async {
    final env = await reviewed(
      tester,
      second: _draft(
        [
          DictatedFinding(
            tooth: _t('46'),
            kind: DictatedFindingKind.fracture,
            said: 'fractured',
          ),
          _mobile31,
          _caries36,
        ],
        visit: const DictatedNextVisit(
          count: 2,
          unit: NextVisitUnit.weeks,
          said: 'review after two weeks',
        ),
      ),
    );
    addTearDown(env.close);
    await _tap(tester, 'dantai-dictate-more');
    await _dictate(tester, env);
    await _tap(tester, 'dantai-review');

    expect(find.text('Tooth 46: Fractured tooth'), findsOneWidget);
    expect(_ticked(tester, 'dantai-finding-0'), isTrue);
    expect(_ticked(tester, 'dantai-finding-1'), isFalse);
    expect(find.text('Tooth 37: Caries'), findsOneWidget);
    expect(_ticked(tester, 'dantai-finding-2'), isTrue);
    // Another visit than the one that was unticked: offered again.
    expect(await _visitTicked(tester), isTrue);
  });
}
