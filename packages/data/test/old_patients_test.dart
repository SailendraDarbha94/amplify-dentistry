import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Patients brought in from a clinic's old records.
void main() {
  late TestEnv env;

  setUp(() async => env = await TestEnv.open());
  tearDown(() => env.close());

  OldPatient old(String id, {int owes = 0, String? inClinic}) => (
    patient: Patient(
      id: id,
      clinicId: inClinic ?? clinicId,
      patientNumber: '',
      firstName: id,
      phone: '+919876543210',
      createdAt: t0,
      updatedAt: t0,
    ),
    dues: Money.rupees(owes),
  );

  test(
    'each gets a number, dues on the account, audit and sync rows',
    () async {
      final repos = env.repos;
      await repos.patients.addOldPatients(ctx, [
        old('a', owes: 700),
        old('b'),
      ], duesReason: 'Owed before');
      final a = (await repos.patients.getById('a'))!;
      final b = (await repos.patients.getById('b'))!;
      expect(a.patientNumber, isNotEmpty);
      expect(b.patientNumber, isNot(a.patientNumber));
      expect(await repos.billing.patientBalance('a'), const Money.rupees(700));
      expect(await repos.billing.ledger('b'), isEmpty);
      final owing = await repos.billing.watchOwingBalances(clinicId).first;
      expect(owing, {'a': const Money.rupees(700)});
      final pending = await repos.outbox.pending(clinicId);
      expect(
        pending.map((o) => o.rowId),
        containsAll(['a', 'b']),
        reason: 'they reach the server like any other patient',
      );
    },
  );

  test('all of a batch or none of it', () async {
    await expectLater(
      env.repos.patients.addOldPatients(ctx, [
        old('a', owes: 700),
        old('b', inClinic: 'someone-else'),
      ], duesReason: 'Owed before'),
      throwsA(anything),
    );
    expect(await env.repos.patients.getById('a'), isNull);
    expect(await env.repos.billing.watchOwingBalances(clinicId).first, isEmpty);
  });
}
