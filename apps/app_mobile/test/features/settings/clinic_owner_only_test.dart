import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_env.dart';

/// The server takes changes to the clinic from its owner alone. One made by
/// anyone else would stay on their phone and keep the owner's later changes
/// out, the UPI id patients pay to among them, so the app never makes one.
void main() {
  late AppTestEnv env;

  Future<void> openAs(
    WidgetTester tester,
    ClinicRole role,
    String location,
  ) async {
    env = await AppTestEnv.open();
    addTearDown(env.close);
    await env.repos.clinics.updateClinic(
      testCtx,
      testClinic().copyWith(upiVpa: 'smile@okbank'),
    );
    await env.repos.clinics.upsertMember(
      testCtx,
      testDentist().copyWith(role: role),
    );
    await env.pumpApp(tester);
    // From the More tab, so that saving has a page to go back to.
    await env.go(tester, '/more');
    unawaited(env.router.push(location));
    await settle(tester);
  }

  Future<Clinic> stored() async =>
      (await env.repos.clinics.getClinic(testClinicId))!;

  testWidgets('the owner changes the UPI id', (tester) async {
    await openAs(tester, ClinicRole.ownerDentist, '/settings/clinic');
    final field = find.byKey(const ValueKey('clinic-upi'));
    await tester.scrollUntilVisible(
      field,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field, 'new@okbank');
    await tester.tap(find.byKey(const ValueKey('clinic-save')));
    await settle(tester);
    expect((await stored()).upiVpa, 'new@okbank');
  });

  for (final role in ClinicRole.values) {
    if (role == ClinicRole.ownerDentist) continue;
    testWidgets('${role.name} reads the profile and cannot change it', (
      tester,
    ) async {
      await openAs(tester, role, '/settings/clinic');
      expect(find.text(MobileStrings.clinicOwnerOnly), findsOneWidget);
      expect(find.text('smile@okbank'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(find.byKey(const ValueKey('clinic-save')), findsNothing);
    });
  }

  testWidgets('a receptionist cannot change the tooth notation', (
    tester,
  ) async {
    await openAs(tester, ClinicRole.receptionist, '/settings/notation');
    expect(find.text(MobileStrings.clinicOwnerOnly), findsOneWidget);
    final before = (await stored()).defaultNotation;
    for (final n in ToothNotation.values) {
      await tester.tap(find.byKey(ValueKey('notation-${n.name}')));
      await settle(tester);
    }
    expect((await stored()).defaultNotation, before);
  });

  testWidgets('the owner changes the tooth notation', (tester) async {
    await openAs(tester, ClinicRole.ownerDentist, '/settings/notation');
    final before = (await stored()).defaultNotation;
    final other = ToothNotation.values.firstWhere((n) => n != before);
    await tester.tap(find.byKey(ValueKey('notation-${other.name}')));
    await settle(tester);
    expect((await stored()).defaultNotation, other);
  });
}
