import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dantai_test_env.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

/// Dictates one sentence: microphone on, speak, microphone off.
Future<void> _dictate(WidgetTester tester, DantaiTestEnv env) async {
  await _tap(tester, 'dantai-mic');
  env.microphone.speak(sentence());
  await settle(tester);
  await _tap(tester, 'dantai-mic');
}

void main() {
  testWidgets('discarding a dictation removes it', (tester) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('wrong patient');
    env.backend.drafts.add(
      const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'x'})),
    );
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    expect(find.textContaining('wrong patient'), findsOneWidget);
    await _tap(tester, 'dantai-discard');
    await _tap(tester, 'dantai-discard-confirm');
    expect(find.textContaining('wrong patient'), findsNothing);
    expect(find.text(DantaiStrings.intro), findsOneWidget);
    expect(_key('dantai-review'), findsNothing);
  });

  testWidgets('a failed request keeps the dictation and offers a retry', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open();
    addTearDown(env.close);
    env.backend.heard.add('pain in the front tooth');
    env.backend.drafts.add(
      const DraftResult(draft: CaseDraft(note: {'chiefComplaint': 'Pain'})),
    );
    env.backend.failNextDraft = const DantaiException(DantaiFailure.offline);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    await _dictate(tester, env);
    expect(
      find.text(DantaiStrings.failure(DantaiFailure.offline)),
      findsOneWidget,
    );
    expect(find.textContaining('pain in the front tooth'), findsOneWidget);
    await _tap(tester, 'dantai-retry');
    expect(_key('dantai-notice'), findsNothing);
    expect(find.text('Note: 1 section'), findsOneWidget);
  });

  testWidgets('without the clinic account the microphone is off', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open(withBackend: false);
    addTearDown(env.close);
    await env.pumpApp(tester);
    await _tap(tester, 'qa-dantai');
    expect(find.text(DantaiStrings.needsAccount), findsOneWidget);
    expect(tester.widget<FilledButton>(_key('dantai-mic')).onPressed, isNull);
    expect(find.text(DantaiStrings.tapToDictate), findsNothing);
    expect(env.microphone.starts, 0);
  });

  testWidgets('the settings page shows the switch and the month\'s use', (
    tester,
  ) async {
    final env = await DantaiTestEnv.open(
      status: DantaiStatus.fromJson({
        'enabled': true,
        'month': '2026-10',
        'members': [
          {
            'memberId': 'm1',
            'name': 'Dr. A. Rao',
            'sessions': 12,
            'speechSeconds': 754,
            'drafts': 31,
          },
          {
            'memberId': 'm2',
            'name': 'Dr. B. Iyer',
            'sessions': 1,
            'speechSeconds': 48,
            'drafts': 2,
          },
        ],
      }),
    );
    addTearDown(env.close);
    await env.pumpApp(tester);
    env.router.go('/settings/dantai');
    await settle(tester);
    expect(find.text(DantaiStrings.switchedOn), findsOneWidget);
    expect(find.text('2026-10'), findsOneWidget);
    expect(
      find.text('12 dictations  |  12 min 34 s of speech  |  31 drafts'),
      findsOneWidget,
    );
    expect(
      find.text('1 dictation  |  48 s of speech  |  2 drafts'),
      findsOneWidget,
    );
    expect(
      find.text('13 dictations  |  13 min 22 s of speech  |  33 drafts'),
      findsOneWidget,
    );
  });
}
