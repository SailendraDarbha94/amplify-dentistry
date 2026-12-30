// "Before you close": work without a bill, tomorrow's reminders and the
// day's money.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/features/money/money_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../export/feature_harness.dart';
import 'today_day.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _line(String line, String text) =>
    find.descendant(of: _key('today-close-$line'), matching: find.text(text));

String _count(WidgetTester tester) =>
    tester.widget<Text>(_key('today-close-count')).data!;

void main() {
  Future<ClinicDay> open({
    ClinicRole role = ClinicRole.ownerDentist,
    DateTime? now,
  }) async {
    final day = await ClinicDay.open(role: role, now: now ?? at(18));
    addTearDown(day.env.close);
    return day;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(_key(key));
    await settle(tester);
    await tester.tap(_key(key));
    await settle(tester, frames: 12);
  }

  testWidgets('nothing done, booked or paid: the section is not there', (
    tester,
  ) async {
    final day = await open();
    await day.show(tester);
    expect(find.text('Before you close'), findsNothing);
  });

  testWidgets('finished work with no bill names the patient and the amount, '
      'opens the bill, and is ticked once billed', (tester) async {
    final day = await open();
    final anil = await day.book(
      'Anil Kumar',
      at(10),
      status: AppointmentStatus.completed,
    );
    final work = await day.work(anil, 5500);
    await day.show(tester);
    expect(_line('billing', 'Anil Kumar: ₹5,500 not billed'), findsOneWidget);
    expect(_count(tester), '0 of 1 done');
    await tap(tester, 'today-close-billing');
    expect(day.env.location, '/patients/$anil/billing/invoice/new');
    day.env.router.pop();
    await day.bill(anil, 5500, procedureId: work);
    await settle(tester, frames: 12);
    expect(_line('billing', "Today's work is billed"), findsOneWidget);
    expect(_count(tester), '1 of 1 done');
  });

  testWidgets('several patients share a line that opens a list with a bill '
      'button each', (tester) async {
    final day = await open();
    final anil = await day.book('Anil Kumar', at(10));
    final meera = await day.book('Meera Nair', at(11));
    await day.work(anil, 1000);
    await day.work(meera, 2500);
    await day.show(tester);
    expect(_line('billing', '2 patients, ₹3,500 not billed'), findsOneWidget);
    await tap(tester, 'today-close-billing');
    expect(_key('unbilled-sheet'), findsOneWidget);
    expect(
      tester.getTopLeft(_key('unbilled-$meera')).dy,
      lessThan(tester.getTopLeft(_key('unbilled-$anil')).dy),
    );
    await tester.tap(_key('bill-$anil'));
    await settle(tester, frames: 12);
    expect(_key('unbilled-sheet'), findsNothing);
    expect(day.env.location, '/patients/$anil/billing/invoice/new');
  });

  testWidgets('free work asks for no bill', (tester) async {
    final day = await open();
    final anil = await day.book('Anil Kumar', at(10));
    await day.work(anil, 0);
    await day.show(tester);
    expect(find.textContaining('not billed'), findsNothing);
  });

  testWidgets('counts tomorrow\'s patients still to remind', (tester) async {
    final day = await open();
    await day.book('Asha Rao', at(34));
    await day.book('Meera Nair', at(35));
    await day.book('Imran Khan', at(36), reminded: at(17));
    await day.book('Gone Away', at(37), status: AppointmentStatus.cancelled);
    await day.book('Next Week', at(24 * 7 + 10));
    await day.show(tester);
    expect(
      _line('reminders', 'Remind 2 patients for tomorrow'),
      findsOneWidget,
    );
    await tap(tester, 'today-close-reminders');
    expect(day.env.location, '/schedule/reminders');
  });

  testWidgets('everyone reminded is a tick', (tester) async {
    final day = await open();
    await day.book('Imran Khan', at(34), reminded: at(17));
    await day.show(tester);
    expect(
      _line('reminders', "Tomorrow's patients are reminded"),
      findsOneWidget,
    );
    expect(_count(tester), '1 of 1 done');
  });

  testWidgets('the day\'s money is checked by method, recorded, and asked for '
      'again after another payment', (tester) async {
    final day = await open();
    final anil = await day.book('Anil Kumar', at(10));
    await day.bill(anil, 9000);
    await day.pay(anil, 3000);
    await day.pay(anil, 2000, PaymentMethod.upi);
    await day.show(tester);
    expect(_line('takings', "Today's ₹5,000 not checked"), findsOneWidget);

    await tap(tester, 'today-close-takings');
    expect(find.text('Takings of Sun 25 Oct'), findsOneWidget);
    expect(find.text('₹3,000.00'), findsOneWidget);
    expect(find.text('₹2,000.00'), findsOneWidget);
    expect(find.text('₹5,000.00'), findsOneWidget);
    await tap(tester, 'takings-check-ok');
    expect(_key('takings-check-sheet'), findsNothing);
    expect(_line('takings', "Today's ₹5,000 checked"), findsOneWidget);
    expect(_count(tester), '1 of 1 done');

    final stored = MoneyCheck.parse(
      await day.env.repos.clinics.getSetting(
        testClinicId,
        SettingKeys.moneyCheck,
      ),
    )!;
    expect(stored.checkedBy, testDentistId);
    expect(stored.total, const Money.rupees(5000));
    expect(stored.day, '2026-10-25');

    await day.pay(anil, 500);
    await settle(tester, frames: 12);
    expect(_line('takings', "Today's ₹5,500 not checked"), findsOneWidget);
  });

  testWidgets('money that does not match leads to the list of payments', (
    tester,
  ) async {
    final day = await open();
    final anil = await day.book('Anil Kumar', at(10));
    await day.pay(anil, 3000);
    await day.show(tester);
    await tap(tester, 'today-close-takings');
    await tap(tester, 'takings-check-payments');
    expect(day.env.location, '/money');
    expect(
      await day.env.repos.clinics.getSetting(
        testClinicId,
        SettingKeys.moneyCheck,
      ),
      isNull,
    );
  });

  testWidgets('without the ledger only the reminders are listed', (
    tester,
  ) async {
    final day = await open(role: ClinicRole.associateDentist);
    final anil = await day.book('Anil Kumar', at(10));
    await day.work(anil, 1000);
    await day.pay(anil, 500);
    await day.book('Asha Rao', at(34));
    await day.show(tester);
    expect(_count(tester), '0 of 1 done');
    expect(_key('today-close-reminders'), findsOneWidget);
    expect(_key('today-close-billing'), findsNothing);
    expect(_key('today-close-takings'), findsNothing);
  });
}
