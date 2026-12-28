import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/patients/import/import_field.dart';
import 'package:ampdent_mobile/features/patients/import/import_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../recall/feature_harness.dart';

/// Fails on the second batch, once.
class _StopsOnce extends DriftPatientRepository {
  _StopsOnce(super.db);

  int _calls = 0;

  @override
  Future<void> addOldPatients(
    ActorContext ctx,
    List<OldPatient> patients, {
    required String duesReason,
  }) => ++_calls == 2
      ? Future.error(StateError('disk full'))
      : super.addOldPatients(ctx, patients, duesReason: duesReason);
}

/// Patients > Bring in old patients, over a real database.
void main() {
  late FeatureHarness h;

  Future<void> open(
    WidgetTester tester,
    String copied, {
    bool stopsOnce = false,
    ClinicRole? role,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': copied} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    h = await FeatureHarness.open(
      initialLocation: '/patients',
      overrides: [
        if (stopsOnce)
          patientRepositoryProvider.overrideWith(
            (ref) => _StopsOnce(ref.watch(databaseProvider)),
          ),
      ],
    );
    addTearDown(h.close);
    if (role != null) {
      final me = (await h.env.repos.clinics.getMember(testDentistId))!;
      await h.env.repos.clinics.upsertMember(testCtx, me.copyWith(role: role));
    }
    await h.pumpApp(tester);
    await settle(tester, frames: 10);
    await tester.tap(find.byKey(const ValueKey('patients-import')));
    await settle(tester, frames: 12);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await settle(tester, frames: 15);
  }

  Future<List<Patient>> all() => h.env.repos.patients.everyone(testClinicId);

  testWidgets('paste, check, save: patients and old dues', (tester) async {
    await open(
      tester,
      'Name\tMobile\tAge\tBalance\n'
      'Vikram Shah\t9123456789\t42\t1500\n'
      'Meena Iyer\t9123456780\t30\t\n'
      'Nobody\t12\t30\t\n',
    );
    await tapKey(tester, 'import-paste');
    expect(await all(), hasLength(1), reason: 'only the fixture patient');
    expect(
      tester
          .widget<BigActionButton>(find.byKey(const ValueKey('import-save')))
          .label,
      ImportStrings.bringIn(2),
    );
    expect(find.textContaining('₹1,500.00 of old dues'), findsOneWidget);

    await tapKey(tester, 'import-save');
    await tester.tap(find.text('Cancel'));
    await settle(tester, frames: 12);
    expect(await all(), hasLength(1), reason: 'nothing before the yes');

    await tapKey(tester, 'import-save');
    await tester.tap(find.text(ImportStrings.confirm));
    await settle(tester, frames: 20);
    expect(find.text(ImportStrings.done(2)), findsOneWidget);
    expect(h.location, '/patients');
    final patients = await all();
    expect(patients, hasLength(3));
    final vikram = patients.singleWhere((p) => p.firstName == 'Vikram');
    expect(vikram.patientNumber, startsWith('P-'));
    expect(
      await h.env.repos.billing.patientBalance(vikram.id),
      const Money.rupees(1500),
    );
    expect(
      await h.env.repos.consents.latestDataConsents(vikram.id),
      isEmpty,
      reason: 'a list is not consent',
    );
  });

  testWidgets('columns can be corrected', (tester) async {
    await open(tester, 'Who\tWhere\nVikram Shah\t9123456789\n');
    await tapKey(tester, 'import-paste');
    expect(find.byKey(const ValueKey('import-need-columns')), findsOneWidget);
    for (final (column, field) in [
      (0, ImportField.name),
      (1, ImportField.phone),
    ]) {
      await tapKey(tester, 'import-column-$column');
      await tester.tap(find.text(field.label).last);
      await settle(tester, frames: 12);
    }
    expect(find.byKey(const ValueKey('import-need-columns')), findsNothing);
    expect(find.text('Vikram Shah'), findsNWidgets(2));
  });

  testWidgets('stopped half way, it goes on with the rest', (tester) async {
    await open(
      tester,
      [
        'Name\tMobile\tBalance',
        for (var i = 0; i < 40; i++) 'Patient $i\t${9000000000 + i}\t100',
      ].join('\n'),
      stopsOnce: true,
    );
    await tapKey(tester, 'import-paste');
    Future<void> save() async {
      await tapKey(tester, 'import-save');
      await tester.tap(find.text(ImportStrings.confirm));
      await settle(tester, frames: 25);
    }

    await save();
    expect(find.text(ImportStrings.stopped(25, 40)), findsOneWidget);
    expect(await all(), hasLength(26));
    expect(find.text(ImportStrings.bringIn(15)), findsOneWidget);
    await save();
    final patients = await all();
    expect(patients, hasLength(41));
    expect(patients.map((p) => p.phone).toSet(), hasLength(41));
  });

  testWidgets('leaving the page does not stop the saving', (tester) async {
    await open(
      tester,
      [
        'Name\tMobile',
        for (var i = 0; i < 60; i++) 'Patient $i\t${9000000000 + i}',
      ].join('\n'),
    );
    await tapKey(tester, 'import-paste');
    await tapKey(tester, 'import-save');
    await tester.tap(find.text(ImportStrings.confirm));
    await tester.pump();
    h.router.go('/today');
    await settle(tester, frames: 40);
    expect(h.location, '/today');
    expect(await all(), hasLength(61));
    expect(find.text(ImportStrings.done(60)), findsOneWidget);
  });

  testWidgets('dues are only offered to who the server takes them from', (
    tester,
  ) async {
    await open(
      tester,
      'Name\tMobile\tBalance\nVikram Shah\t9123456789\t1500\n',
      role: ClinicRole.accountant,
    );
    await tapKey(tester, 'import-paste');
    expect(find.text(ImportStrings.duesNeedRole), findsOneWidget);
    expect(find.textContaining('of old dues'), findsNothing);
  });

  testWidgets('an empty clipboard says what to do', (tester) async {
    await open(tester, '');
    await tapKey(tester, 'import-paste');
    expect(find.text(ImportStrings.nothingPasted), findsOneWidget);
  });
}
