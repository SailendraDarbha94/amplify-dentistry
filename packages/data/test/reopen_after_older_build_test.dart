import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// Going back to an older build and updating again. Drift opens a file of a
/// newer schema, runs no step and writes the older build's version into it,
/// so the next update runs its steps on a file that already has them.
void main() {
  // Each test opens the same file twice, one after the other, on purpose.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('ampdent_back_'));
  tearDown(() => folder.deleteSync(recursive: true));

  TestEnv openStore() => TestEnv(
    AppDatabase.fromExecutor(
      NativeDatabase(File('${folder.path}/clinic.sqlite')),
      seedOnOpen: false,
    ),
  );

  Future<List<String>> columns(AppDatabase db) async => [
    for (final t in db.allTables)
      for (final c
          in await db
              .customSelect('PRAGMA table_info("${t.actualTableName}")')
              .get())
        '${t.actualTableName}.${c.read<String>('name')}',
  ]..sort();

  final current = AppDatabase.inMemory(seedOnOpen: false);
  tearDownAll(current.close);

  for (var older = 1; older < current.schemaVersion; older++) {
    test('a file an older build (schema v$older) wrote its version into opens '
        'again with every record', () async {
      var env = openStore();
      await env.repos.clinics.createClinic(ctx, clinic());
      await env.repos.clinics.upsertMember(ctx, dentist());
      await env.repos.patients.upsert(ctx, patient());
      await env.repos.perio.saveExam(ctx, perioExam());
      await env.repos.messages.enqueue(ctx, message());
      final plans = env.repos.treatmentPlans;
      await plans.savePlan(ctx, plan(), [planLine()]);
      final issued = await plans.estimateFromPlan(ctx, 'plan-1', at: t0);
      final accepted = await plans.acceptPlan(
        ctx,
        'plan-1',
        signerName: 'Asha',
        at: t1,
      );
      final invoice = await env.repos.billing.issueDraft(
        ctx,
        draftInvoice(),
        at: t1,
      );
      final exam = await env.repos.perio.getExam('perio-1');
      final log = await env.repos.messages.getById('msg-1');
      final waiting = await env.repos.outbox.pendingCount(clinicId);
      final before = await columns(env.db);
      await env.db.customStatement('PRAGMA user_version = $older');
      await env.close();

      env = openStore();
      addTearDown(env.close);
      final version = await env.db
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(version.read<int>('user_version'), current.schemaVersion);
      expect(await columns(env.db), before);

      final again = env.repos.treatmentPlans;
      expect((await again.getPlan('plan-1'))!.toJson(), accepted.toJson());
      final estimate = (await again.getEstimate(issued.id))!;
      expect(estimate.toJson(), issued.toJson());
      expect(estimate.planSnapshot, isNotNull);
      expect(
        (await env.repos.billing.getInvoice(invoice.id))!.toJson(),
        invoice.toJson(),
      );
      expect(
        (await env.repos.perio.getExam('perio-1'))!.toJson(),
        exam!.toJson(),
      );
      expect(
        (await env.repos.messages.getById('msg-1'))!.toJson(),
        log!.toJson(),
      );
      expect(await env.repos.outbox.pendingCount(clinicId), waiting);
    });
  }
}
