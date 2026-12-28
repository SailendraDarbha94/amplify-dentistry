// Every screen of the working clinic on the smallest phone the app is built
// for (360 x 800), drawn in the phone's own font. Nowhere is a word broken
// over two lines ("Appointme" / "nt"), nowhere is the wording of a button, a
// tab, a shortcut tile or a form field cut short, and no screen overflows.
//
// The screens and the demo clinic they show are the Figma export's
// (tool/figma_export/screens.dart and seed.dart), so a screen added there is
// checked here too.

import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/reachability.dart'
    show reachabilityProvider;
import 'package:ampdent_mobile/core/router.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:ampdent_mobile/features/plan/plan_providers.dart';
import 'package:ampdent_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../../packages/data/test/helpers.dart' as fx;
import '../../../packages/ui/test/text_fit.dart';
import '../tool/figma_export/harness.dart'
    show fitHeight, phoneHeight, phoneWidth, pixelRatio, pumpPhone;
import '../tool/figma_export/screens.dart';
import '../tool/figma_export/seed.dart';
import 'helpers/test_env.dart' show settle;

void main() {
  // Databases close after the test body: inside it, the close would wait on
  // timers the test's fake clock never fires.
  final closers = <Future<void> Function()>[];

  setUpAll(() async {
    await loadRoboto();
    await initializeDateFormatting('en_IN');
  });
  tearDown(() async {
    for (final close in closers) {
      await close();
    }
    closers.clear();
  });

  /// Shows the demo clinic's app on a 360 x 800 phone; returns its router
  /// and its providers.
  Future<(GoRouter, ProviderContainer)> openDemoClinic(
    WidgetTester tester,
  ) async {
    final data = await fx.TestEnv.open();
    await seedDemoClinic(data);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(data.db),
        initialSessionProvider.overrideWithValue(
          const AppSession(
            deviceId: fx.deviceId,
            clinicId: fx.clinicId,
            memberId: fx.dentistId,
          ),
        ),
        schedulerEnabledProvider.overrideWithValue(false),
        syncStateProvider.overrideWith((ref) => const Stream.empty()),
        reachabilityProvider.overrideWithValue(null),
        clockProvider.overrideWithValue(() => demoNow),
      ],
    );
    closers.add(() async {
      container.dispose();
      await data.close();
    });
    await pumpPhone(
      tester,
      UncontrolledProviderScope(
        container: container,
        child: const AmpDentApp(),
      ),
    );
    return (container.read(routerProvider), container);
  }

  /// What the screen on show gets wrong; empty when its text fits.
  List<String> faultsOf(WidgetTester tester) => [
    if (tester.takeException() case final Object error)
      'threw ${'$error'.split('\n').first}',
    for (final fault in smallPhoneFaults(tester)) '$fault',
  ];

  testWidgets(
    'at 360 wide no screen breaks a word, cuts the wording of a control '
    'or overflows',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final (router, container) = await openDemoClinic(tester);
      final problems = <String>[];

      for (final (_, id, _, path) in workingClinicScreens()) {
        router.go(path);
        await settle(tester, frames: 10);
        problems.addAll(faultsOf(tester).map((f) => '$id: $f'));
        // A long page builds its lower rows only when they come into view:
        // the phone grows until the whole page is on show, as in the export.
        if (await fitHeight(tester) != phoneHeight) {
          problems.addAll(faultsOf(tester).map((f) => '$id, lower down: $f'));
          tester.view.physicalSize =
              const Size(phoneWidth, phoneHeight) * pixelRatio;
          await settle(tester, frames: 4);
        }
      }

      // The sheets, menus and dialogs opened over a page.
      container.read(planServiceProvider);
      for (final overlay in overlayShots()) {
        router.go(overlay.page);
        await settle(tester, frames: 10);
        final trigger = find.byKey(ValueKey(overlay.tap));
        if (trigger.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            trigger,
            120,
            scrollable: find.byType(Scrollable).last,
          );
        }
        await tester.ensureVisible(trigger.first);
        await settle(tester, frames: 2);
        await tester.tap(trigger.first);
        await settle(tester, frames: 8);
        problems.addAll(faultsOf(tester).map((f) => '${overlay.id}: $f'));
        final navigators = find.byType(Navigator, skipOffstage: false);
        for (final navigator in tester.stateList<NavigatorState>(navigators)) {
          navigator.popUntil((route) => route is! PopupRoute);
        }
        await settle(tester, frames: 8);
      }

      expect(problems, isEmpty, reason: problems.join('\n'));
    },
  );

  testWidgets('a day with two chairs shows each patient\'s whole name', (
    tester,
  ) async {
    final (router, _) = await openDemoClinic(tester);
    router.go('/schedule');
    await settle(tester, frames: 10);
    await fitHeight(tester);

    const names = ['Anil Kumar', 'Asha Rao', 'Meera Nair', 'Imran Khan'];
    for (final name in names) {
      expect(find.text(name), findsWidgets, reason: '$name is on the day');
    }
    expect([
      for (final fault in textFaults(tester))
        if (names.contains(fault.text)) '$fault',
    ], isEmpty);
    // Beside the name a narrow block has room for the status's icon only.
    expect(
      find.byKey(const ValueKey('schedule-status-scheduled')),
      findsWidgets,
    );
    expect(find.text('Scheduled'), findsNothing);
  });

  testWidgets('patient facts wrap after a dot, never inside a fact', (
    tester,
  ) async {
    const parts = ['P-DEVI-00012', '36 y / Male', '+91 90000 00002'];
    final facts = AppFormat.facts(parts, wide: true);
    final painter = TextPainter(
      text: TextSpan(
        text: facts,
        style: const TextStyle(fontFamily: 'Roboto', fontSize: 14),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 220);
    addTearDown(painter.dispose);
    final lines = <String>[];
    for (var start = 0; start < facts.length;) {
      final line = painter.getLineBoundary(TextPosition(offset: start));
      lines.add(
        facts.substring(line.start, line.end).replaceAll('\u00A0', ' '),
      );
      start = line.end;
    }
    expect(lines.length, greaterThan(1), reason: 'too long for one line');
    for (final part in parts) {
      expect(
        lines.where((line) => line.contains(part)),
        hasLength(1),
        reason: '"$part" is whole on one line of $lines',
      );
    }
  });
}
