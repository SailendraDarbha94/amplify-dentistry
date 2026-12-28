import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
// ignore: implementation_imports
import 'package:ampdent_data/src/db/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sync_helpers.dart';

/// The plan an estimate freezes at issue (`estimates.plan_snapshot`, server
/// migration 0016) crosses the wire as a JSON object.
void main() {
  late SyncTestEnv s;

  setUp(() async => s = await SyncTestEnv.open());
  tearDown(() => s.close());

  Future<Estimate> issue(SyncTestEnv env) async {
    final plans = env.repos.treatmentPlans;
    await plans.savePlan(ctx, plan(), [
      planLine(),
      planLine(id: 'line-2', code: 'ALT', sequence: 1, isAlternative: true),
    ]);
    return plans.estimateFromPlan(ctx, 'plan-1', at: t0);
  }

  Object? asJson(EstimatePlanSnapshot snapshot) =>
      jsonDecode(jsonEncode(snapshot.toJson()));

  test('push sends the frozen plan as a JSON object, not as text', () async {
    final issued = await issue(s);
    await s.engine().pushPending();

    final row = s.fake.row('estimates', issued.id)!;
    expect(row['plan_snapshot'], isA<Map<String, Object?>>());
    expect(row['plan_snapshot'], equals(asJson(issued.planSnapshot!)));
    expect((row['plan_snapshot']! as Map)['planTitle'], plan().title);
    expect(row['plan_snapshot_hash'], issued.planSnapshotHash);
  });

  test('pull brings the frozen plan to another phone', () async {
    final issued = await issue(s);
    final other = await SyncTestEnv.open();
    addTearDown(other.close);
    other.fake.seed(
      'estimates',
      s.serverRow('estimates', issued.toInsertable()),
    );
    await other.engine().pullSince(null);

    final pulled = (await other.repos.treatmentPlans.getEstimate(issued.id))!;
    expect(
      pulled.planSnapshot!.toJson(),
      equals(issued.planSnapshot!.toJson()),
    );
    expect(pulled.toJson(), equals(issued.toJson()));
  });

  test('an estimate that reaches the phone with no frozen plan is kept '
      'without one', () async {
    final issued = await issue(s);
    final withoutColumn = s.serverRow('estimates', issued.toInsertable())
      ..remove('plan_snapshot');
    final withNull = {
      ...s.serverRow('estimates', issued.toInsertable()),
      'id': 'est-null',
      'number': 'DRAFT-EST-NULL',
      'plan_snapshot': null,
    };
    final other = await SyncTestEnv.open();
    addTearDown(other.close);
    other.fake
      ..seed('estimates', withoutColumn)
      ..seed('estimates', withNull);
    await other.engine().pullSince(null);

    final plans = other.repos.treatmentPlans;
    final first = (await plans.getEstimate(issued.id))!;
    expect(first.planSnapshot, isNull);
    expect(first.planSnapshotHash, issued.planSnapshotHash);
    expect(
      first.lines.map((l) => l.toJson()),
      issued.lines.map((l) => l.toJson()),
    );
    expect((await plans.getEstimate('est-null'))!.planSnapshot, isNull);
  });

  test('a phone that pulled the estimate before it had the column gets the '
      'frozen plan on its next pull after the upgrade', () async {
    final issued = await issue(s);
    final other = await SyncTestEnv.open();
    addTearDown(other.close);
    other.fake.seed(
      'estimates',
      s.serverRow('estimates', issued.toInsertable()),
    );
    await other.engine().pullSince(null);
    final plans = other.repos.treatmentPlans;

    // As the older build left the row: pulled, with nowhere to keep the
    // plan. While the watermark stands, the row is not fetched again.
    await other.db.customStatement('UPDATE estimates SET plan_snapshot = NULL');
    await other.settleWatermarks();
    await other.engine().pullSince(null);
    expect((await plans.getEstimate(issued.id))!.planSnapshot, isNull);

    // The upgrade to v8 clears it (estimate_plan_snapshot_test.dart).
    await other.state.setWatermark('estimates', null);
    await other.engine().pullSince(null);
    expect((await plans.getEstimate(issued.id))!.toJson(), issued.toJson());
  });

  test('the estimate signed with a plan crosses the wire, and reaches a '
      'phone that pulled the plan before it had the column', () async {
    final issued = await issue(s);
    final plans = s.repos.treatmentPlans;
    await plans.acceptPlan(ctx, 'plan-1', signerName: 'Asha', at: t1);
    await s.engine().pushPending();
    final row = s.fake.row('treatment_plans', 'plan-1')!;
    expect(row['accepted_estimate_id'], issued.id);

    final other = await SyncTestEnv.open();
    addTearDown(other.close);
    other.fake.seed(
      'treatment_plans',
      {...row},
      // Real server times are finer than the milliseconds a phone keeps.
      updatedAt: '2026-10-20T08:00:00.000456+00:00',
    );
    await other.engine().pullSince(null);
    Future<String?> signedOnOther() async =>
        (await other.repos.treatmentPlans.getPlan('plan-1'))!
            .acceptedEstimateId;
    expect(await signedOnOther(), issued.id);

    // As an older build left the row; the upgrade to v9 clears the
    // watermark (estimate_plan_snapshot_test.dart).
    await other.db.customStatement(
      'UPDATE treatment_plans SET accepted_estimate_id = NULL',
    );
    await other.state.setWatermark('treatment_plans', null);
    await other.engine().pullSince(null);
    expect(await signedOnOther(), issued.id);
  });
}
