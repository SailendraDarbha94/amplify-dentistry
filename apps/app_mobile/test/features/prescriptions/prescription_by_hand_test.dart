// Prescribing outside the drug list on the prescription page: a medicine
// the list lacks is typed by hand, and a listed drug is given in another
// strength or form. The allergy check, the audit of an override and the
// issued row are the same as for a drug picked from the list.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/features/prescriptions/drug_by_hand_sheet.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_line_sheet.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../../packages/ui/test/text_fit.dart';
import '../../helpers/test_env.dart';

final String _amoxId = seedId('drug', 'AMOX-500');
final DateTime _now = DateTime.utc(2026, 10, 25, 11);

void main() {
  late AppTestEnv env;

  setUpAll(loadRoboto);
  setUp(() async {
    env = await AppTestEnv.open(withPatient: true);
    await env.repos.prescriptions.seedDrugMasterIfEmpty();
  });
  tearDown(() => env.close());

  Future<void> openEditor(WidgetTester tester) async {
    await env.pumpApp(tester);
    await env.go(tester, '/patients/$testPatientId/prescriptions/new');
    await settle(tester);
  }

  /// Scrolls the line sheet until [finder] is visible, then taps it.
  Future<void> tapInSheet(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      120,
      scrollable: find
          .descendant(
            of: find.byType(RxLineSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle(tester, frames: 2);
    await tester.tap(finder);
    await settle(tester, frames: 2);
  }

  String fieldText(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

  bool enabled(WidgetTester tester, String key) =>
      tester
          .widget<FilledButton>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(FilledButton),
            ),
          )
          .onPressed !=
      null;

  /// Searches for [name], finds nothing, and opens the form for a medicine
  /// typed by hand.
  Future<void> searchThenTypeByHand(WidgetTester tester, String name) async {
    // On a short phone the button is below the empty prescription.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('rx-add-drug')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester, frames: 2);
    await tester.tap(find.byKey(const ValueKey('rx-add-drug')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('drug-search')), name);
    await settle(tester);
    expect(find.text('No results'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drug-by-hand')));
    await settle(tester);
  }

  /// Fills the typed-medicine form and goes on.
  Future<void> typeMedicine(
    WidgetTester tester, {
    String? name,
    required String strength,
    String? form,
  }) async {
    if (name != null) {
      await tester.enterText(find.byKey(const ValueKey('by-hand-name')), name);
    }
    await tester.enterText(
      find.byKey(const ValueKey('by-hand-strength')),
      strength,
    );
    if (form != null) {
      await tester.tap(find.byKey(const ValueKey('by-hand-form')));
      await settle(tester);
      await tester.tap(find.text(form).last);
      await settle(tester);
    }
    await settle(tester, frames: 2);
    await tester.tap(find.byKey(const ValueKey('by-hand-next')));
    await settle(tester);
  }

  Future<void> pickAmoxicillin(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('rx-add-drug')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('drug-search')), 'amox');
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('drug-$_amoxId')));
    await settle(tester);
  }

  Future<Prescription> issue(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('rx-save')));
    await settle(tester, frames: 12);
    final issued = await env.repos.prescriptions.prescriptionsForPatient(
      testPatientId,
    );
    expect(issued, hasLength(1));
    return issued.single;
  }

  testWidgets('a medicine the list lacks is typed in, completed by the '
      'dentist and issued', (tester) async {
    await openEditor(tester);
    await searchThenTypeByHand(tester, 'rabeprazole');

    // The form starts from what was searched for and waits for a strength.
    expect(fieldText(tester, 'by-hand-name'), 'rabeprazole');
    expect(find.byKey(const ValueKey('by-hand-note')), findsOneWidget);
    expect(enabled(tester, 'by-hand-next'), isFalse);
    await typeMedicine(tester, strength: '20 mg');

    // No allergy on file: straight to the line, with nothing clinical
    // filled in beyond one tablet.
    expect(find.byKey(const ValueKey('allergy-block-dialog')), findsNothing);
    expect(find.text('RABEPRAZOLE 20 mg'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('rx-line-facts'))).data,
      'Tab · Typed by hand',
    );
    expect(fieldText(tester, 'rx-dose'), '1 tablet');
    expect(fieldText(tester, 'rx-frequency'), isEmpty);
    expect(fieldText(tester, 'rx-route'), 'oral');
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('rx-line-save')),
      120,
      scrollable: find
          .descendant(
            of: find.byType(RxLineSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('rx-line-missing'))).data,
      'Still to fill in: frequency, days',
    );
    expect(enabled(tester, 'rx-line-save'), isFalse);

    await tapInSheet(tester, find.byKey(const ValueKey('rx-freq-1-0-0')));
    for (var i = 0; i < 5; i++) {
      await tapInSheet(tester, find.byKey(const ValueKey('rx-duration-plus')));
    }
    expect(fieldText(tester, 'rx-quantity'), '5');
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('rx-line-missing')), findsNothing);

    expect(find.textContaining('RABEPRAZOLE 20 mg'), findsOneWidget);
    expect(find.byKey(const ValueKey('rx-line-1-typed')), findsOneWidget);

    final rx = await issue(tester);
    final line = rx.lines.single;
    expect(line.drugId, isNull);
    expect(line.genericName, 'RABEPRAZOLE');
    expect(line.strength, '20 mg');
    expect(line.form, DrugForm.tablet);
    expect(line.dose, '1 tablet');
    expect(line.frequency, '1-0-0');
    expect(line.durationDays, 5);
    expect(line.quantity, 5);
    expect(line.route, 'oral');
    expect(rx.prescriberRegistrationNumber, 'A-12345');

    // The issued prescription shows the line and its tag.
    expect(env.location, '/patients/$testPatientId/prescriptions/${rx.id}');
    expect(find.textContaining('RABEPRAZOLE 20 mg'), findsOneWidget);
    expect(find.byKey(const ValueKey('rx-line-1-typed')), findsOneWidget);
  });

  testWidgets('a typed medicine of a group the patient is allergic to is '
      'blocked until a reason is given, and the override is audited', (
    tester,
  ) async {
    // The entry names the group; Ampicillin is in no list and shares no
    // word with it.
    await env.repos.clinical.recordMedicalHistory(
      testCtx,
      MedicalHistory(
        id: 'mh-1',
        clinicId: testClinicId,
        patientId: testPatientId,
        recordedAt: _now,
        recordedBy: testDentistId,
        allergies: const [
          AllergyEntry(
            substance: 'Penicillin',
            reaction: 'anaphylaxis',
            severity: AllergySeverity.severe,
            allergyGroup: AllergyGroups.penicillin,
          ),
        ],
        createdAt: _now,
      ),
    );
    await openEditor(tester);

    await searchThenTypeByHand(tester, 'Ampicillin');
    await typeMedicine(tester, strength: '500 mg', form: 'Capsule');
    expect(find.byKey(const ValueKey('allergy-block-dialog')), findsOneWidget);
    expect(find.textContaining('AMPICILLIN belongs to'), findsOneWidget);
    expect(find.textContaining('anaphylaxis'), findsOneWidget);
    expect(find.byKey(const ValueKey('rx-line-save')), findsNothing);

    // Backing out adds nothing.
    await tester.tap(find.byKey(const ValueKey('allergy-override-cancel')));
    await settle(tester);
    expect(find.byKey(const ValueKey('rx-line-1')), findsNothing);
    expect(enabled(tester, 'rx-save'), isFalse);

    // With a reason the line opens, and is issued with the override.
    await searchThenTypeByHand(tester, 'Ampicillin');
    await typeMedicine(tester, strength: '500 mg', form: 'Capsule');
    await tester.enterText(
      find.byKey(const ValueKey('allergy-override-reason')),
      'Tolerated ampicillin in 2025; entry is hearsay',
    );
    await settle(tester, frames: 2);
    await tester.tap(find.byKey(const ValueKey('allergy-override-confirm')));
    await settle(tester);
    expect(fieldText(tester, 'rx-dose'), '1 capsule');
    await tapInSheet(tester, find.byKey(const ValueKey('rx-freq-1-1-1-1')));
    for (var i = 0; i < 5; i++) {
      await tapInSheet(tester, find.byKey(const ValueKey('rx-duration-plus')));
    }
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('rx-line-1-override')), findsOneWidget);
    expect(find.byKey(const ValueKey('rx-line-1-typed')), findsOneWidget);

    final rx = await issue(tester);
    expect(rx.lines.single.genericName, 'AMPICILLIN');
    expect(rx.lines.single.drugId, isNull);
    expect(rx.lines.single.quantity, 20);
    final events = await env.repos.audit.forEntity(
      testClinicId,
      'prescription',
      rx.id,
    );
    expect(
      events.any(
        (e) =>
            e.reason ==
            'Allergy override: Tolerated ampicillin in 2025; entry is hearsay',
      ),
      isTrue,
    );
  });

  testWidgets('a listed drug is prescribed in another strength and stays '
      'that drug', (tester) async {
    await openEditor(tester);
    await pickAmoxicillin(tester);
    expect(find.text('AMOXICILLIN 500 mg'), findsOneWidget);
    expect(fieldText(tester, 'rx-strength'), '500 mg');
    expect(fieldText(tester, 'rx-brand'), 'Mox');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('rx-line-facts'))).data,
      'Cap · Sch H',
    );

    // An empty strength cannot go on a prescription.
    await tester.enterText(find.byKey(const ValueKey('rx-strength')), ' ');
    await settle(tester, frames: 2);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('rx-line-save')),
      120,
      scrollable: find
          .descendant(
            of: find.byType(RxLineSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('rx-line-missing'))).data,
      'Still to fill in: strength',
    );
    expect(enabled(tester, 'rx-line-save'), isFalse);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('rx-strength')),
      -120,
      scrollable: find
          .descendant(
            of: find.byType(RxLineSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.enterText(find.byKey(const ValueKey('rx-strength')), '250 mg');
    await settle(tester, frames: 2);
    expect(find.text('AMOXICILLIN 250 mg'), findsOneWidget);
    // The list's brand is a brand of the list's strength.
    expect(fieldText(tester, 'rx-brand'), isEmpty);
    // Dose, frequency and days stay the list's: 1 capsule TDS x 5 d.
    expect(fieldText(tester, 'rx-quantity'), '15');
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);

    expect(find.text('AMOXICILLIN 250 mg'), findsOneWidget);
    expect(find.byKey(const ValueKey('rx-line-1-typed')), findsNothing);

    // Opened again, the line still shows the strength it was given.
    await tester.tap(find.byKey(const ValueKey('rx-line-1')));
    await settle(tester);
    expect(fieldText(tester, 'rx-strength'), '250 mg');
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);

    final line = (await issue(tester)).lines.single;
    expect(line.drugId, _amoxId);
    expect(line.genericName, 'AMOXICILLIN');
    expect(line.brandName, isNull);
    expect(line.strength, '250 mg');
    expect(line.form, DrugForm.capsule);
    expect(line.quantity, 15);
  });

  testWidgets('a brand named for the listed strength is not printed beside '
      'another one, and a brand the dentist types is', (tester) async {
    final paracetamol = seedId('drug', 'PARA-650');
    Future<void> pickParacetamol() async {
      await tester.tap(find.byKey(const ValueKey('rx-add-drug')));
      await settle(tester);
      await tester.enterText(find.byKey(const ValueKey('drug-search')), 'dolo');
      await settle(tester);
      await tester.tap(find.byKey(ValueKey('drug-$paracetamol')));
      await settle(tester);
    }

    await openEditor(tester);
    await pickParacetamol();
    expect(fieldText(tester, 'rx-brand'), 'Dolo 650');
    await tester.enterText(find.byKey(const ValueKey('rx-strength')), '500 mg');
    await settle(tester, frames: 2);
    expect(fieldText(tester, 'rx-brand'), isEmpty);
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);
    expect(find.text('PARACETAMOL 500 mg'), findsOneWidget);

    await pickParacetamol();
    await tester.enterText(find.byKey(const ValueKey('rx-brand')), 'Calpol');
    await tester.enterText(find.byKey(const ValueKey('rx-strength')), '500 mg');
    await settle(tester, frames: 2);
    expect(fieldText(tester, 'rx-brand'), 'Calpol');
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);
    expect(find.text('PARACETAMOL 500 mg (Calpol)'), findsOneWidget);

    final lines = (await issue(tester)).lines;
    expect(lines.map((l) => l.brandName), [null, 'Calpol']);
    expect(lines.map((l) => l.strength), ['500 mg', '500 mg']);
    expect(lines.map((l) => l.drugId), [paracetamol, paracetamol]);
  });

  testWidgets('another form does not keep the dose and route of the old '
      'one', (tester) async {
    await openEditor(tester);
    await pickAmoxicillin(tester);
    expect(fieldText(tester, 'rx-dose'), '1 capsule');
    await tester.enterText(
      find.byKey(const ValueKey('rx-strength')),
      '125 mg/5 mL',
    );
    await tester.tap(find.byKey(const ValueKey('rx-form')));
    await settle(tester);
    await tester.tap(find.text('Syrup').last);
    await settle(tester);

    expect(fieldText(tester, 'rx-dose'), isEmpty);
    expect(fieldText(tester, 'rx-route'), 'oral');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('rx-line-facts'))).data,
      'Syrup · Sch H',
    );
    await tester.enterText(find.byKey(const ValueKey('rx-dose')), '5 mL');
    await settle(tester, frames: 2);
    // A syrup is dispensed as one pack.
    expect(fieldText(tester, 'rx-quantity'), '1');
    await tapInSheet(tester, find.byKey(const ValueKey('rx-line-save')));
    await settle(tester);

    final line = (await issue(tester)).lines.single;
    expect(line.drugId, _amoxId);
    expect(line.strength, '125 mg/5 mL');
    expect(line.form, DrugForm.syrup);
    expect(line.dose, '5 mL');
    expect(line.quantity, 1);
    expect(line.frequency, 'TDS');
    expect(line.durationDays, 5);
  });

  testWidgets('the way to a typed medicine is under every search result, '
      'and backing out of it returns to the search', (tester) async {
    await openEditor(tester);
    await tester.tap(find.byKey(const ValueKey('rx-add-drug')));
    await settle(tester);
    final byHand = find.byKey(const ValueKey('drug-by-hand'));
    expect(byHand.hitTestable(), findsOneWidget);
    expect(tester.getSize(byHand).height, greaterThanOrEqualTo(48));
    await tester.enterText(find.byKey(const ValueKey('drug-search')), 'amox');
    await settle(tester);
    expect(find.byKey(ValueKey('drug-$_amoxId')), findsOneWidget);
    expect(byHand.hitTestable(), findsOneWidget);

    await tester.tap(byHand);
    await settle(tester);
    expect(fieldText(tester, 'by-hand-name'), 'amox');
    // A tap on the dimmed page above the form (and its drag handle) closes
    // it; the search is still open.
    await tester.tapAt(
      tester.getRect(find.byType(DrugByHandSheet)).topCenter -
          const Offset(0, 100),
    );
    await settle(tester);
    expect(find.byKey(const ValueKey('by-hand-name')), findsNothing);
    expect(find.byKey(const ValueKey('drug-search')), findsOneWidget);
    expect(find.byKey(const ValueKey('rx-line-1')), findsNothing);
  });

  for (final (width, height, scale) in const [
    (360.0, 800.0, 1.0),
    (320.0, 568.0, 1.0),
    (360.0, 800.0, 1.3),
  ]) {
    testWidgets('the search, the typed form and the line fit '
        '$width x $height with text at $scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openEditor(tester);
      tester.view.physicalSize = Size(width, height);
      await settle(tester, frames: 4);

      final faults = <String>[];
      void check(String where) {
        expect(tester.takeException(), isNull, reason: where);
        faults.addAll(smallPhoneFaults(tester).map((f) => '$where: $f'));
      }

      await searchThenTypeByHand(tester, 'cefpodoxime proxetil');
      check('typed form');
      await tester.tap(find.byKey(const ValueKey('by-hand-form')));
      await settle(tester);
      check('form menu');
      await tester.tap(find.text('Suspension').last);
      await settle(tester);
      check('typed form, suspension');
      await tester.enterText(
        find.byKey(const ValueKey('by-hand-strength')),
        '100 mg/5 mL',
      );
      await settle(tester, frames: 2);
      await tester.ensureVisible(find.byKey(const ValueKey('by-hand-next')));
      await settle(tester, frames: 2);
      await tester.tap(find.byKey(const ValueKey('by-hand-next')));
      await settle(tester);
      check('line sheet');
      // The whole sheet at once, with what is still empty spelled out.
      tester.view.physicalSize = Size(width, 2400);
      await settle(tester, frames: 4);
      expect(find.byKey(const ValueKey('rx-line-missing')), findsOneWidget);
      check('line sheet, whole');
      expect(faults, isEmpty, reason: faults.join('\n'));
    });
  }
}
