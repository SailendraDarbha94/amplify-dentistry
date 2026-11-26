/// The Devices card of the account page. A phone registers itself on the
/// server just after its clinic link is recorded, so a list read when the
/// link appears comes back without it.
library;

import 'dart:async';

import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cloud_test_support.dart';

void main() {
  late FakeSupabase fake;
  AppTestEnv? opened;

  // Opened and closed outside the widget test's fake clock: drift's
  // teardown runs through zero timers that only fire in real time.
  setUp(() async {
    fake = FakeSupabase();
    opened = await openCloudEnv(fake);
  });
  tearDown(() async {
    await opened?.close();
    opened = null;
  });

  Finder card() => find.byKey(const ValueKey('account-devices'));
  Finder thisPhone() => find.byKey(const ValueKey('device-$testDeviceId'));

  Future<void> showCard(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      card(),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await settle(tester);
  }

  testWidgets('the first link: this phone shows up once it has registered, '
      'with no refresh', (tester) async {
    final env = opened!;
    // The registration is answered late, so the list is read before it.
    final answered = Completer<void>();
    fake.holdWhere = (call) =>
        call.path == 'rpc/register_device' ? answered.future : null;
    await signInFromAccount(
      tester,
      env,
      email: fake.email,
      password: fake.password,
    );
    final create = find.byKey(const ValueKey('link-confirm-create'));
    await tester.ensureVisible(create);
    await settle(tester);
    await tester.tap(create);
    await settle(tester, frames: 20);
    expect(env.container.read(clinicLinkProvider).phase, LinkPhase.linked);
    expect(env.location, '/settings/account');
    await showCard(tester);
    expect(fake.callsTo('devices', method: 'GET'), isNotEmpty);
    expect(fake.row('devices', testDeviceId), isNull);
    expect(find.text('No devices registered yet.'), findsOneWidget);

    answered.complete();
    await settle(tester, frames: 20);
    expect(fake.row('devices', testDeviceId), isNotNull);
    expect(thisPhone(), findsOneWidget);
    expect(
      find.descendant(of: thisPhone(), matching: find.text('Primary')),
      findsOneWidget,
    );
    expect(find.text('No devices registered yet.'), findsNothing);
  });

  testWidgets('opening the page again reads the list again', (tester) async {
    final env = opened!;
    await signIn(env.container, fake);
    await linkAsOwner(env.container);
    await env.pumpApp(tester);
    await env.go(tester, '/settings/account');
    await showCard(tester);
    expect(thisPhone(), findsOneWidget);
    final reads = fake.callsTo('devices', method: 'GET').length;

    // Another phone of the clinic registers while the page is closed.
    fake.seed('devices', {
      'id': 'device-second',
      'clinic_id': testClinicId,
      'platform': 'android',
      'app_version': '1.0.0+1',
      'is_primary': false,
      'last_seen_at': fake.nextTimestamp(),
    });
    await env.go(tester, '/settings');
    expect(card(), findsNothing);
    await env.go(tester, '/settings/account');
    await showCard(tester);
    expect(fake.callsTo('devices', method: 'GET').length, greaterThan(reads));
    expect(find.byKey(const ValueKey('device-device-second')), findsOneWidget);
  });
}
