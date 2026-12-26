import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// A plan in two phases: a root canal, a zirconia crown, and a PFM crown
/// offered as the alternative.
TreatmentPlan molarPlan() => plan().copyWith(
  title: 'Lower left molar',
  phases: const [
    PlanPhase(index: 0, name: 'Pain relief', note: 'urgent'),
    PlanPhase(index: 1, name: 'Restoration'),
  ],
);

List<TreatmentPlanLine> molarLines() => [
  planLine(),
  planLine(
    id: 'line-2',
    code: 'CRN-ZIR',
    sequence: 1,
    unitFee: const Money.rupees(12000),
  ).copyWith(phaseIndex: 1),
  planLine(
    id: 'line-3',
    code: 'CRN-PFM',
    sequence: 2,
    isAlternative: true,
  ).copyWith(phaseIndex: 1),
];

void main() {
  group('the plan an estimate freezes at issue', () {
    late TestEnv env;

    setUp(() async => env = await TestEnv.open());
    tearDown(() => env.close());

    test('holds the title, the phases and every line, alternatives '
        'included', () async {
      final plans = env.repos.treatmentPlans;
      await plans.savePlan(ctx, molarPlan(), molarLines());
      final issued = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);

      final frozen = issued.planSnapshot!;
      expect(frozen.planTitle, 'Lower left molar');
      expect(frozen.phases.map((p) => p.toJson()), [
        {'index': 0, 'name': 'Pain relief', 'note': 'urgent'},
        {'index': 1, 'name': 'Restoration', 'note': null},
      ]);
      expect(
        frozen.lines.map((l) => l.toJson()),
        (await plans.linesForPlan('plan-1')).map((l) => l.toJson()),
      );
      expect(frozen.lines.map((l) => l.id), ['line-1', 'line-2', 'line-3']);
      expect(frozen.lines.last.isAlternative, isTrue);
      expect(frozen.clinicGstRegistered, isTrue);
      // The frozen lines are the ones the estimate is bound to, and the
      // priced lines are the frozen ones that are not alternatives.
      expect(
        computePlanSnapshotHash((await plans.getPlan('plan-1'))!, frozen.lines),
        issued.planSnapshotHash,
      );
      expect(issued.lines.map((l) => l.unitFee), const [
        Money.rupees(6000),
        Money.rupees(12000),
      ]);

      // It is stored with the estimate and read back as it was written.
      final stored = (await plans.getEstimate(issued.id))!;
      expect(stored.toJson(), equals(issued.toJson()));
      expect(stored.planSnapshot!.toJson(), equals(frozen.toJson()));
    });

    test('stays as issued when the plan changes; the next version freezes '
        'the changed plan', () async {
      final plans = env.repos.treatmentPlans;
      await plans.savePlan(ctx, molarPlan(), molarLines());
      final v1 = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);

      // The dentist renames the plan and a phase, raises a fee, drops the
      // zirconia crown and makes the alternative the plan.
      final lines = molarLines();
      await plans.savePlan(
        ctx,
        molarPlan().copyWith(
          title: 'Lower left molar, revised',
          phases: const [
            PlanPhase(index: 0, name: 'Emergency'),
            PlanPhase(index: 1, name: 'Crown'),
          ],
        ),
        [
          lines[0].copyWith(unitFee: const Money.rupees(7500)),
          TreatmentPlanLine.fromJson(
            lines[2].toJson()
              ..['isAlternative'] = false
              ..['alternativeGroup'] = null,
          ),
        ],
      );
      final v2 = await plans.estimateFromPlan(
        ctx,
        'plan-1',
        justification: 'Patient chose the PFM crown',
        at: t1,
      );

      final all = await plans.estimatesForPlan('plan-1');
      final storedV1 = all.first;
      expect(storedV1.status, EstimateStatus.superseded);
      expect(
        storedV1.planSnapshot!.toJson(),
        equals(v1.planSnapshot!.toJson()),
      );
      expect(storedV1.planSnapshot!.planTitle, 'Lower left molar');
      expect(
        storedV1.planSnapshot!.lines.first.unitFee,
        const Money.rupees(6000),
      );
      expect(
        storedV1.lines.map((l) => l.toJson()),
        v1.lines.map((l) => l.toJson()),
      );

      final frozenV2 = all.last.planSnapshot!;
      expect(all.last.id, v2.id);
      expect(frozenV2.planTitle, 'Lower left molar, revised');
      expect(frozenV2.phases.map((p) => p.name), ['Emergency', 'Crown']);
      expect(frozenV2.lines.map((l) => l.id), ['line-1', 'line-3']);
      expect(frozenV2.lines.first.unitFee, const Money.rupees(7500));
      expect(frozenV2.lines.any((l) => l.isAlternative), isFalse);
    });

    test('records that the clinic had no GSTIN at issue', () async {
      await env.close();
      env = await TestEnv.open(gstRegistered: false);
      final plans = env.repos.treatmentPlans;
      await plans.savePlan(ctx, molarPlan(), molarLines());
      final issued = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);
      expect(issued.planSnapshot!.clinicGstRegistered, isFalse);
      expect(
        (await plans.getEstimate(issued.id))!.planSnapshot!.clinicGstRegistered,
        isFalse,
      );
    });
  });

  group('upgrade from schema v6', () {
    late Directory folder;

    setUp(() => folder = Directory.systemTemp.createTempSync('ampdent_v6_'));
    tearDown(() => folder.deleteSync(recursive: true));

    TestEnv openStore() => TestEnv(
      AppDatabase.fromExecutor(
        NativeDatabase(File('${folder.path}/clinic.sqlite')),
        seedOnOpen: false,
      ),
    );

    test('adds the column, leaves the estimates already issued as they '
        'were, and the next estimate freezes its plan', () async {
      // A store as a v6 build left it: an issued estimate, no plan_snapshot
      // column.
      var env = openStore();
      await env.repos.clinics.createClinic(ctx, clinic());
      await env.repos.clinics.upsertMember(ctx, dentist());
      await env.repos.patients.upsert(ctx, patient());
      await env.repos.treatmentPlans.savePlan(ctx, molarPlan(), molarLines());
      final issued = await env.repos.treatmentPlans.estimateFromPlan(
        ctx,
        'plan-1',
        at: t0,
      );
      await env.db.customStatement(
        'ALTER TABLE estimates DROP COLUMN plan_snapshot',
      );
      await env.db.customStatement(
        'ALTER TABLE treatment_plans DROP COLUMN accepted_estimate_id',
      );
      await env.db.customStatement('PRAGMA user_version = 6');
      // It had synced: how far each table was pulled is on record.
      final before = DriftSyncStateRepository(env.db);
      const pulled = SyncWatermark('2026-10-18T09:00:00.000000+00:00');
      await before.setWatermark('estimates', pulled);
      await before.setWatermark('treatment_plans', pulled);
      await before.setWatermark('patients', pulled);
      await env.close();

      env = openStore();
      addTearDown(env.close);
      final columns =
          (await env.db.customSelect('PRAGMA table_info(estimates)').get())
              .map((r) => r.read<String>('name'))
              .toSet();
      expect(columns, contains('plan_snapshot'));
      final version = await env.db
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(version.read<int>('user_version'), 9);

      // The estimate issued before the upgrade is the same row, with no
      // frozen plan.
      final plans = env.repos.treatmentPlans;
      final kept = (await plans.getEstimate(issued.id))!;
      expect(kept.planSnapshot, isNull);
      expect(kept.toJson(), equals(issued.toJson()..remove('planSnapshot')));
      expect(kept.planSnapshotHash, issued.planSnapshotHash);

      // Estimates and plans are pulled again from the start, so what the
      // v6 build had no column for arrives; no other table is.
      final state = DriftSyncStateRepository(env.db);
      expect(await state.watermark('estimates'), isNull);
      expect(await state.watermark('treatment_plans'), isNull);
      expect(await state.watermark('patients'), isNotNull);

      final next = await plans.estimateFromPlan(
        ctx,
        'plan-1',
        justification: 'Re-issued',
        at: t1,
      );
      expect(next.planSnapshot!.planTitle, 'Lower left molar');
      expect((await plans.getEstimate(next.id))!.planSnapshot, isNotNull);
      final accepted = await plans.acceptPlan(
        ctx,
        'plan-1',
        signerName: 'Asha',
        at: t2,
      );
      expect(accepted.acceptedEstimateId, next.id);
    });

    test(
      'from v8 adds the estimate signed with a plan and fetches plans again',
      () async {
        var env = openStore();
        await env.repos.clinics.createClinic(ctx, clinic());
        await env.repos.clinics.upsertMember(ctx, dentist());
        await env.repos.patients.upsert(ctx, patient());
        final plans = env.repos.treatmentPlans;
        await plans.savePlan(ctx, molarPlan(), molarLines());
        final issued = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);
        final accepted = await plans.acceptPlan(
          ctx,
          'plan-1',
          signerName: 'Asha',
          at: t1,
        );
        await env.db.customStatement(
          'ALTER TABLE treatment_plans DROP COLUMN accepted_estimate_id',
        );
        await env.db.customStatement('PRAGMA user_version = 8');
        const pulled = SyncWatermark('2026-10-18T09:00:00.000000+00:00');
        for (final table in ['estimates', 'treatment_plans']) {
          await DriftSyncStateRepository(env.db).setWatermark(table, pulled);
        }
        await env.close();

        env = openStore();
        addTearDown(env.close);
        // Signed before it was recorded: worked out from the times.
        final plan = (await env.repos.treatmentPlans.getPlan('plan-1'))!;
        expect(plan.acceptedEstimateId, isNull);
        expect(
          plan.toJson(),
          equals(accepted.toJson()..remove('acceptedEstimateId')),
        );
        final all = await env.repos.treatmentPlans.estimatesForPlan('plan-1');
        expect(acceptedEstimateOf(plan, all)?.id, issued.id);
        expect(
          await DriftSyncStateRepository(env.db).watermark('estimates'),
          isNotNull,
        );
        expect(
          await DriftSyncStateRepository(env.db).watermark('treatment_plans'),
          isNull,
        );
      },
    );
  });
}
