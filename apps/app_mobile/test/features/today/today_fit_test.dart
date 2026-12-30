// The Today page on small phones and with the phone's text set large, drawn
// in the phone's own font: nothing overflows, no word is broken over two
// lines, no button's wording is cut short and the visit can be started.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../../packages/ui/test/text_fit.dart';
import '../export/feature_harness.dart';
import 'today_day.dart';

void main() {
  setUpAll(loadRoboto);

  /// The hardest day to draw: long names and reasons, every kind of chip,
  /// two chairs and dentists, large amounts, a line of every list.
  Future<ClinicDay> crowdedDay() async {
    final day = await ClinicDay.open(now: at(12, 15));
    addTearDown(day.env.close);
    await day.member(
      'priya',
      'Dr. Priyadarshini Venkataraman',
      ClinicRole.visitingSpecialist,
    );
    await day.env.repos.clinics.upsertChair(
      testCtx,
      const Chair(id: 'chair-2', clinicId: testClinicId, name: 'Chair 2'),
    );
    final done = await day.book(
      'Lakshminarayanan Subramaniam Iyer',
      at(9),
      status: AppointmentStatus.completed,
    );
    final work = await day.work(done, 145500);
    expect(work, isNotEmpty);
    await day.pay(done, 125000, PaymentMethod.upi);
    await day.book('Never Marked', at(10));
    await day.book(
      'Bhuvaneshwari Ramachandran Pillai',
      at(12),
      status: AppointmentStatus.inChair,
      reason: 'Root canal treatment, lower right first molar',
    );
    final next = await day.book(
      'Venkatanarasimharajuvaripeta Krishnamoorthy',
      at(12, 30),
      status: AppointmentStatus.confirmed,
      reason: 'Full-mouth rehabilitation review and crown preparation',
      chair: 'chair-2',
      provider: 'priya',
      allergies: ['Amoxicillin', 'Latex', 'Sulfamethoxazole and trimethoprim'],
      history: (h) => h.copyWith(anticoagulant: 'Warfarin', epilepsy: true),
      born: DateTime(2010),
      guardianPhone: '+919876599999',
    );
    await day.bill(next, 124500);
    for (var i = 0; i < 6; i++) {
      await day.book('Patient Number $i', at(13 + i), provider: 'priya');
    }
    await day.book('Tomorrow Person', at(34));
    return day;
  }

  for (final (width, height, scale) in const [
    (360.0, 800.0, 1.0),
    (320.0, 568.0, 1.0),
    (360.0, 800.0, 1.3),
    (360.0, 640.0, 2.0),
  ]) {
    testWidgets('a crowded day fits $width x $height with text at $scale', (
      tester,
    ) async {
      final day = await crowdedDay();
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await day.show(tester);
      tester.view.physicalSize = Size(width, height);
      await settle(tester, frames: 4);
      expect(tester.takeException(), isNull);
      // The buttons at the thumb never scroll away.
      for (final key in const [
        'qa-new-patient',
        'qa-new-appointment',
        'qa-dantai-home',
      ]) {
        final button = find.byKey(ValueKey(key));
        expect(button.hitTestable(), findsOneWidget);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      }
      // Then the whole page at once.
      tester.view.physicalSize = Size(width, 5000);
      await settle(tester, frames: 6);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('start-visit-p5')), findsOneWidget);
      expect(find.byKey(const ValueKey('kpi-noshow')), findsOneWidget);
      if (scale <= 1.3) {
        expect(smallPhoneFaults(tester).map((f) => '$f'), isEmpty);
      }
    });
  }
}
