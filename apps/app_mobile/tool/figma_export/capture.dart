/// Renders every screen of the app with demo data and writes each one as a
/// picture and as a tree of layers, plus the theme's tokens: the input of
/// the Figma board. Run it through `export.sh`; README.md has the rest.
///
/// It is a widget test in everything but its name, which keeps it out of
/// `flutter test` and `melos run test`.
library;

import 'dart:io';

import 'package:ampdent_mobile/core/cloud_config.dart' show appBuildVersion;
import 'package:ampdent_mobile/core/error_reports/error_reporting.dart'
    show ErrorEnvironment, ErrorReporter, errorReporterProvider;
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/reachability.dart'
    show reachabilityProvider;
import 'package:ampdent_mobile/core/router.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:ampdent_mobile/features/dantai/dantai_providers.dart';
import 'package:ampdent_mobile/features/dantai/dantai_session.dart';
import 'package:ampdent_mobile/features/plan/plan_providers.dart';
import 'package:ampdent_mobile/features/support/contact_page.dart';
import 'package:ampdent_mobile/features/support/support_contact.dart';
import 'package:ampdent_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../../../packages/data/test/helpers.dart' as fx;
import '../../integration_test/smoke_support.dart' as smoke;
import '../../test/helpers/test_env.dart' show AppTestEnv, settle;
import 'dantai_demo.dart';
import 'harness.dart';
import 'screens.dart';
import 'seed.dart';
import 'tokens.dart';

/// The build the contact page names on the board.
const ErrorEnvironment _demoBuild = ErrorEnvironment(
  appVersion: appBuildVersion,
  platform: 'android',
  osVersion: '',
);

/// The ids `FIGMA_EXPORT_ONLY` names (comma separated), or null for all of
/// them. `first_run` stands for the onboarding steps.
final Set<String>? _only = Platform.environment['FIGMA_EXPORT_ONLY']
    ?.split(',')
    .toSet();

/// Whether the screen [id] is part of this run.
bool wanted(String id) => _only == null || _only!.contains(id);

void main() {
  // The pictures are written by the golden-file matcher in its update mode.
  autoUpdateGoldenFiles = true;

  // Databases close after the test body: inside it, the close would wait on
  // timers the test's fake clock never fires.
  final closers = <Future<void> Function()>[];

  setUpAll(() async {
    await startExport();
    await initializeDateFormatting('en_IN');
  });
  tearDown(() async {
    for (final close in closers) {
      await close();
    }
    closers.clear();
  });
  tearDownAll(finishExport);

  test('theme tokens', writeTokens);

  testWidgets('first run: onboarding', skip: !wanted('first_run'), (
    tester,
  ) async {
    debugDisableShadows = false;
    final env = await AppTestEnv.open(withClinic: false);
    closers.add(env.close);
    try {
      await pumpPhone(tester, env.app());
      await shot(
        tester,
        section: '1 First run',
        id: 'onboarding_clinic',
        title: 'Onboarding 1: clinic',
        route: '/onboarding',
      );
      await smoke.enterKey(tester, 'onboarding-clinic-name', 'Smile Dental');
      await smoke.enterKey(tester, 'onboarding-city', 'Hyderabad');
      await smoke.enterKey(tester, 'onboarding-phone', '9000000001');
      final state = tester.widget<DropdownButton<String>>(
        find.descendant(
          of: find.byKey(const ValueKey('onboarding-state')),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      state.onChanged!('36');
      await settle(tester);
      await shot(
        tester,
        section: '1 First run',
        id: 'onboarding_clinic_filled',
        title: 'Onboarding 1: clinic (filled)',
        route: '/onboarding',
      );
      await smoke.tapKey(tester, 'onboarding-next');
      await smoke.enterKey(tester, 'onboarding-dentist-name', 'Dr. A. Rao');
      await smoke.enterKey(tester, 'onboarding-registration', 'A-12345');
      await shot(
        tester,
        section: '1 First run',
        id: 'onboarding_dentist',
        title: 'Onboarding 2: dentist',
        route: '/onboarding',
      );
      await smoke.tapKey(tester, 'onboarding-next');
      await smoke.tapKey(tester, 'onboarding-chairs-plus');
      await shot(
        tester,
        section: '1 First run',
        id: 'onboarding_chairs',
        title: 'Onboarding 3: chairs',
        route: '/onboarding',
      );
      await smoke.tapKey(tester, 'onboarding-next', frames: 12);
      await settle(tester, frames: 12);
      await shot(
        tester,
        section: '1 First run',
        id: 'today_empty',
        title: 'Today (new clinic)',
        route: '/today',
      );
    } finally {
      debugDisableShadows = true;
    }
  });

  testWidgets(
    'working clinic: every screen',
    timeout: const Timeout(Duration(minutes: 20)),
    (tester) async {
      debugDisableShadows = false;
      final data = await fx.TestEnv.open();
      await seedDemoClinic(data);
      final dantai = DantaiDemo();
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
          // No sync state, so no "not synced" banner over every screen; the
          // first-run capture of Today shows it once.
          syncStateProvider.overrideWith((ref) => const Stream.empty()),
          reachabilityProvider.overrideWithValue(null),
          clockProvider.overrideWithValue(() => demoNow),
          // dantAI runs on a script: no microphone, no server.
          dantaiBackendProvider.overrideWithValue(dantai.backend),
          microphoneProvider.overrideWithValue(dantai.microphone),
          dantaiStatusProvider.overrideWith((ref) async => DantaiDemo.status),
          // The contact page with example details, on a named build: the
          // real ones come from env.json and are not in the repository.
          supportContactProvider.overrideWithValue(
            const SupportContact(
              whatsapp: '+91 90000 00001',
              email: 'help@example.com',
            ),
          ),
          appEnvironmentProvider.overrideWithValue(_demoBuild),
          // Reporting on, as in a release build, with nothing waiting.
          errorReporterProvider.overrideWithValue(
            ErrorReporter(environment: _demoBuild),
          ),
        ],
      );
      closers.add(() async {
        container.dispose();
        await data.close();
      });
      final router = container.read(routerProvider);
      Future<void> go(String path) async {
        router.go(path);
        await settle(tester, frames: 10);
      }

      Future<void> tapKey(String key) async {
        final f = find.byKey(ValueKey(key));
        if (f.evaluate().isEmpty) {
          // A row of a lazy list is not built until it is scrolled to.
          await tester.scrollUntilVisible(
            f,
            120,
            scrollable: find.byType(Scrollable).last,
          );
        }
        await tester.ensureVisible(f.first);
        await settle(tester, frames: 2);
        await tester.tap(f.first);
        await settle(tester, frames: 8);
      }

      // Closes whatever sheet, dialog or menu is open, on whichever
      // navigator: one opened inside a tab stays open through a change of
      // tab, and would be captured again as the next overlay.
      Future<void> closeOverlays() async {
        final navigators = find.byType(Navigator, skipOffstage: false);
        for (final nav in tester.stateList<NavigatorState>(navigators)) {
          nav.popUntil((route) => route is! PopupRoute);
        }
        await settle(tester, frames: 8);
      }

      try {
        await pumpPhone(
          tester,
          UncontrolledProviderScope(
            container: container,
            child: const AmpDentApp(),
          ),
        );
        for (final (section, id, title, path) in workingClinicScreens()) {
          if (!wanted(id)) continue;
          await attempt('screen $path', () async {
            await go(path);
            await shot(
              tester,
              section: section,
              id: id,
              title: title,
              route: routeOf(path),
            );
          });
        }

        // Warms the plan service, which the add-line sheet reads on open.
        container.read(planServiceProvider);
        for (final o in overlayShots()) {
          if (!wanted(o.id)) continue;
          await attempt('overlay ${o.id}', () async {
            await go(o.page);
            await tapKey(o.tap);
            await shot(
              tester,
              section: o.section,
              id: o.id,
              title: o.title,
              route: routeOf(o.page),
              note: o.note,
              tall: false,
            );
          });
          await closeOverlays();
        }

        // dantAI: a dictation from the Today page that names the patient,
        // then in the patient's file one that leaves questions open and a
        // second that answers them, the review and the add-on's settings.
        if ([dantaiHomeScreen, ...dantaiScreens].any((s) => wanted(s.$2))) {
          Future<void> dictate(String page) async {
            await go(page);
            await tapKey('dantai-mic');
            dantai.microphone.speak(sentence());
            await settle(tester, frames: 8);
            await tapKey('dantai-mic');
          }

          await attempt('dantAI from Today', () async {
            final (section, id, title, path) = dantaiHomeScreen;
            // Always dictated: the script answers in order.
            await dictate(path);
            if (wanted(id)) {
              await shot(
                tester,
                section: section,
                id: id,
                title: title,
                route: routeOf(path),
              );
            }
            await container
                .read(dantaiSessionProvider(null).notifier)
                .discard();
            await settle(tester, frames: 4);
          });

          await attempt('dantAI', () async {
            for (final (section, id, title, path) in dantaiScreens) {
              if (id != 'settings_dantai') {
                await dictate('$patientPath/dantai');
              }
              if (!wanted(id)) continue;
              await go(path);
              await shot(
                tester,
                section: section,
                id: id,
                title: title,
                route: routeOf(path),
              );
            }
          });
        }

        // The same screens in the dark theme.
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await settle(tester, frames: 8);
        for (final (id, title, path) in darkScreens) {
          if (!wanted(id)) continue;
          await attempt('dark $path', () async {
            await go(path);
            await shot(
              tester,
              section: '11 Dark theme',
              id: id,
              title: title,
              route: routeOf(path),
            );
          });
        }
      } finally {
        debugDisableShadows = true;
      }
    },
  );
}
