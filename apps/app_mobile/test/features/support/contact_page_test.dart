/// The contact page (`lib/features/support/contact_page.dart`): reachable
/// from More and, before a clinic exists, from sign-in and onboarding; it
/// opens WhatsApp, mail or the dialler on the maker's details, copies the
/// app details, and says what the app reports about its own errors.
library;

import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:ampdent_mobile/core/router.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart'
    show linkLauncherProvider;
import 'package:ampdent_mobile/features/support/contact_page.dart';
import 'package:ampdent_mobile/features/support/routes.dart';
import 'package:ampdent_mobile/features/support/support_contact.dart';
import 'package:ampdent_mobile/features/support/support_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart' show AppTheme;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../../cloud/cloud_test_support.dart';

const ErrorEnvironment _environment = ErrorEnvironment(
  appVersion: '0.1.0',
  platform: 'android',
  osVersion: 'Linux 6.1.0 #1 SMP',
);

const SupportContact _contact = SupportContact(
  whatsapp: '+91 90000 00001',
  email: 'help@example.com',
  phone: '+91 90000 00002',
);

void main() {
  late AppTestEnv env;
  var envOpen = false;
  late List<Uri> launched;
  late bool launches;
  late List<String> copied;
  late SupportContact contact;
  ErrorReporter? reporter;

  // Read when the page first builds, so a test sets [contact] and
  // [reporter] before it pumps the app.
  List<Override> overrides() => [
    supportContactProvider.overrideWith((ref) => contact),
    appEnvironmentProvider.overrideWithValue(_environment),
    linkLauncherProvider.overrideWithValue((uri) async {
      launched.add(uri);
      return launches;
    }),
    errorReporterProvider.overrideWith(
      (ref) => reporter ?? ErrorReporter.disabled(),
    ),
  ];

  /// Records what the page puts on the clipboard.
  void watchClipboard(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add('${(call.arguments as Map)['text']}');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  setUp(() {
    launched = [];
    launches = true;
    copied = [];
    contact = _contact;
    reporter = null;
  });

  /// Opens the app's test environment for a group's tests.
  Future<void> use(Future<AppTestEnv> opening) async {
    env = await opening;
    envOpen = true;
  }

  tearDown(() async {
    if (envOpen) await env.close();
    envOpen = false;
    reporter?.dispose();
  });

  group('in a clinic', () {
    setUp(() => use(AppTestEnv.open(overrides: overrides())));

    testWidgets('More leads to the contact page', (tester) async {
      await env.pumpApp(tester);
      await env.go(tester, '/more');
      final entry = find.byKey(const ValueKey('more-$contactLocation'));
      await tester.scrollUntilVisible(entry, 200);
      await tester.ensureVisible(entry);
      await settle(tester);
      expect(
        find.descendant(of: entry, matching: find.text('Contact us')),
        findsOneWidget,
      );
      await tester.tap(entry);
      await settle(tester);
      expect(env.location, contactLocation);
      expect(find.text(SupportStrings.intro), findsOneWidget);
      expect(find.text(SupportStrings.noPatientDetails), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('each way to reach us opens its app with the build named', (
      tester,
    ) async {
      await env.pumpApp(tester);
      await env.go(tester, contactLocation);

      expect(find.text('+91 90000 00001'), findsOneWidget);
      expect(find.text('help@example.com'), findsOneWidget);
      expect(find.text('+91 90000 00002'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('contact-whatsapp')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('contact-email')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('contact-phone')));
      await settle(tester);

      expect(launched, hasLength(3));
      expect(launched[0].host, 'wa.me');
      expect(launched[0].path, '/919000000001');
      expect(
        launched[0].queryParameters['text'],
        'Amplify Dentistry 0.1.0 (Android)\n\n',
      );
      expect(launched[1].scheme, 'mailto');
      expect(launched[1].path, 'help@example.com');
      expect('${launched[1]}', contains('Amplify%20Dentistry%200.1.0'));
      expect('${launched[2]}', 'tel:+919000000002');
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('with no app for it, the page says where to reach us', (
      tester,
    ) async {
      launches = false;
      await env.pumpApp(tester);
      await env.go(tester, contactLocation);
      await tester.tap(find.byKey(const ValueKey('contact-whatsapp')));
      await settle(tester);
      expect(
        find.text('Could not open WhatsApp. Reach us at +91 90000 00001.'),
        findsOneWidget,
      );
    });

    testWidgets('an address and the app details can be copied', (tester) async {
      reporter =
          ErrorReporter(
            environment: _environment,
            clock: () => DateTime(2026, 12, 26, 10),
          )..recordUncaught(
            StateError('Asha Rao'),
            StackTrace.fromString(
              '#0      A.b (package:ampdent_mobile/features/x.dart:10:5)\n',
            ),
          );
      await env.pumpApp(tester);
      watchClipboard(tester);
      await env.go(tester, contactLocation);

      await tester.tap(find.byKey(const ValueKey('contact-email-copy')));
      await settle(tester);
      expect(copied, ['help@example.com']);
      expect(find.text('Email copied'), findsOneWidget);

      final copy = find.byKey(const ValueKey('contact-copy-details'));
      await tester.scrollUntilVisible(copy, 200);
      await tester.tap(copy);
      await settle(tester);
      expect(
        copied.last,
        'Amplify Dentistry 0.1.0\n'
        'Android: Linux 6.1.0 #1 SMP\n'
        'Error reports waiting: 1\n'
        '- StateError at A.b (package:ampdent_mobile/features/x.dart:10), '
        '26 Dec 2026',
      );
      expect(launched, isEmpty);
    });

    testWidgets('it says what an error report holds and how many wait', (
      tester,
    ) async {
      final errors = reporter = ErrorReporter(environment: _environment);
      await env.pumpApp(tester);
      await env.go(tester, contactLocation);
      final status = find.byKey(const ValueKey('contact-reports-waiting'));
      await tester.scrollUntilVisible(status, 200);
      expect(find.text(SupportStrings.errorReportsBody), findsOneWidget);
      expect(find.text('No report is waiting on this phone.'), findsOneWidget);

      errors.recordUncaught(StateError('x'), StackTrace.current);
      await tester.pump();
      expect(find.text('1 report is waiting to be sent.'), findsOneWidget);
      errors.recordUncaught(ArgumentError('x'), StackTrace.current);
      await tester.pump();
      expect(find.text('2 reports are waiting to be sent.'), findsOneWidget);
    });

    testWidgets('a build that reports nothing says so', (tester) async {
      await env.pumpApp(tester);
      await env.go(tester, contactLocation);
      final off = find.text(SupportStrings.errorReportsOff);
      await tester.scrollUntilVisible(off, 200);
      expect(off, findsOneWidget);
      expect(
        find.byKey(const ValueKey('contact-reports-waiting')),
        findsNothing,
      );
    });

    testWidgets('a build with no contact details says so and offers none', (
      tester,
    ) async {
      contact = const SupportContact();
      await env.pumpApp(tester);
      await env.go(tester, contactLocation);
      expect(find.byKey(const ValueKey('contact-not-set')), findsOneWidget);
      expect(find.text(SupportStrings.notSetTitle), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-whatsapp')), findsNothing);
      expect(find.text(SupportStrings.noPatientDetails), findsNothing);
    });

    testWidgets('only the details a build names are offered', (tester) async {
      contact = const SupportContact(email: 'help@example.com');
      await env.pumpApp(tester);
      await env.go(tester, contactLocation);
      expect(find.byKey(const ValueKey('contact-email')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-whatsapp')), findsNothing);
      expect(find.byKey(const ValueKey('contact-phone')), findsNothing);
      expect(find.byKey(const ValueKey('contact-not-set')), findsNothing);
    });
  });

  group('before a clinic exists, offline', () {
    setUp(
      () => use(AppTestEnv.open(withClinic: false, overrides: overrides())),
    );

    testWidgets('onboarding has a help button that opens the page', (
      tester,
    ) async {
      await env.pumpApp(tester);
      expect(env.location, onboardingLocation);
      await tester.tap(find.byKey(const ValueKey('contact-us-button')));
      await settle(tester);
      expect(env.location, contactLocation);
      expect(find.byKey(const ValueKey('contact-whatsapp')), findsOneWidget);
      // Back returns to where the clinic is being set up.
      await tester.pageBack();
      await settle(tester);
      expect(env.location, onboardingLocation);
    });
  });

  group('before a clinic exists, with the cloud', () {
    setUp(
      () => use(
        openCloudEnv(FakeSupabase(), withClinic: false, overrides: overrides()),
      ),
    );

    testWidgets('the sign-in page has the help button too', (tester) async {
      await env.pumpApp(tester);
      expect(env.location, signInLocation);
      await tester.tap(find.byKey(const ValueKey('contact-us-button')));
      await settle(tester);
      expect(env.location, contactLocation);
      expect(find.text(SupportStrings.contactUs), findsWidgets);
    });
  });

  testWidgets('the page fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(theme: AppTheme.light(), home: const ContactPage()),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text(SupportStrings.errorReportsBody),
      200,
    );
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Off in this build.'), findsOneWidget);
  });
}
