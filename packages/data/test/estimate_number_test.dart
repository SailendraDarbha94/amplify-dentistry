import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// The number of an estimate (README.md, "Numbering"). An issued estimate
/// is the document the patient is given, so its number is minted on the
/// phone when it is issued, is never a `DRAFT-` number, and never changes
/// afterwards.
void main() {
  late TestEnv env;
  late TreatmentPlanRepository plans;

  setUp(() async {
    env = await TestEnv.open();
    plans = env.repos.treatmentPlans;
    await plans.savePlan(ctx, plan(), [planLine()]);
  });
  tearDown(() => env.close());

  // A phone that adopted the clinic (device code 7F3A).
  const second = ActorContext(
    clinicId: clinicId,
    actorId: dentistId,
    deviceId: '7f3a9c2e-0000-4000-8000-000000000002',
  );

  /// The next version of the plan's estimate, issued on [phone].
  Future<Estimate> issue(ActorContext phone, {DateTime? at}) async {
    final first = (await plans.estimatesForPlan('plan-1')).isEmpty;
    return plans.estimateFromPlan(
      phone,
      'plan-1',
      justification: first ? null : 'Fee revised',
      at: at ?? t0,
    );
  }

  /// An estimate that belongs to no plan, as given to `issueEstimate`.
  Estimate loose(
    String id, {
    String number = '',
    EstimateStatus status = EstimateStatus.issued,
  }) => Estimate(
    id: id,
    clinicId: clinicId,
    patientId: patientId,
    number: number,
    subtotal: const Money.zero(),
    discountTotal: const Money.zero(),
    taxTotal: const Money.zero(),
    grandTotal: const Money.zero(),
    issuedAt: t0,
    issuedBy: dentistId,
    status: status,
    createdAt: t0,
  );

  Future<String> storedNumber(String id) async =>
      (await plans.getEstimate(id))!.number;

  test('an issued estimate is numbered EST-00001 on the primary phone, not '
      'with a draft number, and each version gets the next number', () async {
    final v1 = await issue(ctx);
    expect(v1.status, EstimateStatus.issued);
    expect(v1.number, 'EST-00001');
    expect(isDraftNumber(v1.number), isFalse);

    final v2 = await issue(ctx, at: t1);
    expect(v2.number, 'EST-00002');
    // The version it replaced keeps the number the patient was given.
    final replaced = (await plans.getEstimate(v1.id))!;
    expect(replaced.status, EstimateStatus.superseded);
    expect(replaced.number, 'EST-00001');
    expect(
      (await plans.estimatesForPlan('plan-1')).map((e) => e.number),
      everyElement(isNot(startsWith('DRAFT-'))),
    );
  });

  test('another phone of the clinic numbers with its device code, apart from '
      'the primary device', () async {
    expect((await issue(second)).number, 'EST-7F3A-00001');
    expect((await issue(ctx, at: t1)).number, 'EST-00001');
    expect((await issue(second, at: t2)).number, 'EST-7F3A-00002');
  });

  test('numbers continue above the highest of their form already in the '
      'clinic', () async {
    // Estimates other phones issued, as a pull brings them: the counters
    // of the phones that numbered them do not come along.
    await plans.issueEstimate(ctx, loose('est-a', number: 'EST-00041'));
    await plans.issueEstimate(ctx, loose('est-b', number: 'EST-7F3A-00007'));
    await plans.issueEstimate(ctx, loose('est-c', number: 'EST-7F3B-00300'));
    await plans.issueEstimate(
      ctx,
      loose(
        'est-d',
        number: 'DRAFT-EST-202609-DEVI-0099',
        status: EstimateStatus.draft,
      ),
    );
    expect((await issue(ctx)).number, 'EST-00042');
    expect((await issue(second, at: t1)).number, 'EST-7F3A-00008');
  });

  test('the number stays when the estimate changes status', () async {
    final v1 = await issue(ctx);
    for (final status in [EstimateStatus.accepted, EstimateStatus.superseded]) {
      final changed = await plans.setEstimateStatus(ctx, v1.id, status);
      expect(changed.number, 'EST-00001');
      expect(await storedNumber(v1.id), 'EST-00001');
    }
    // Stored again as it is, it is not numbered again.
    await plans.issueEstimate(ctx, (await plans.getEstimate(v1.id))!);
    expect(await storedNumber(v1.id), 'EST-00001');
    expect((await issue(ctx, at: t1)).number, 'EST-00002');
  });

  test('a draft has a draft number until it is issued; issuing it gives it '
      'its number once', () async {
    final draft = await plans.issueEstimate(
      ctx,
      loose('est-1', status: EstimateStatus.draft),
    );
    expect(draft.number, matches(RegExp(r'^DRAFT-EST-\d{6}-DEVI-0001$')));
    // Saved again while a draft, it keeps the draft number.
    await plans.issueEstimate(ctx, draft);
    expect(await storedNumber('est-1'), draft.number);

    final issued = await plans.setEstimateStatus(
      ctx,
      'est-1',
      EstimateStatus.issued,
    );
    expect(issued.number, 'EST-00001');
    expect(await storedNumber('est-1'), 'EST-00001');
    await plans.setEstimateStatus(ctx, 'est-1', EstimateStatus.accepted);
    expect(await storedNumber('est-1'), 'EST-00001');

    // The same when the caller stores the draft as issued.
    final other = await plans.issueEstimate(
      ctx,
      loose('est-2', status: EstimateStatus.draft),
    );
    expect(other.number, matches(RegExp(r'^DRAFT-EST-\d{6}-DEVI-0002$')));
    final stored = await plans.issueEstimate(
      ctx,
      other.copyWith(status: EstimateStatus.issued),
    );
    expect(stored.number, 'EST-00002');
  });

  test('an estimate handed over as issued never keeps a draft number it was '
      'given', () async {
    final issued = await plans.issueEstimate(
      ctx,
      loose('est-1', number: 'DRAFT-EST-202610-DEVI-0007'),
    );
    expect(issued.number, 'EST-00001');
  });

  test('an estimate an older build issued under a draft number keeps it: '
      'a stored estimate is never rewritten', () async {
    final v1 = await issue(ctx);
    // As a build before this one stored it.
    const old = 'DRAFT-EST-202610-DEVI-0001';
    await env.db.customStatement('UPDATE estimates SET number = ?', [old]);

    final v2 = await issue(ctx, at: t1);
    expect(v2.number, 'EST-00002');
    final replaced = (await plans.getEstimate(v1.id))!;
    expect(replaced.status, EstimateStatus.superseded);
    expect(replaced.number, old);
    await plans.setEstimateStatus(ctx, v1.id, EstimateStatus.accepted);
    expect(await storedNumber(v1.id), old);
    await plans.issueEstimate(ctx, (await plans.getEstimate(v1.id))!);
    expect(await storedNumber(v1.id), old);
  });

  test('the counters behind the numbers stay on the phone', () async {
    await issue(ctx);
    await issue(second, at: t1);
    final clinics = env.repos.clinics;
    expect(
      await clinics.getSetting(clinicId, SettingKeys.estimateNumberCounter),
      counterToJson(1),
    );
    expect(
      await clinics.getSetting(
        clinicId,
        '${SettingKeys.estimateNumberCounter}.7F3A',
      ),
      counterToJson(1),
    );
    final queued = await env.repos.outbox.pending(clinicId);
    expect(
      queued.where(
        (o) => o.targetTable == 'settings' && o.rowId.contains('counter.'),
      ),
      isEmpty,
    );
    // The estimates themselves are queued for the server.
    expect({
      for (final o in queued)
        if (o.targetTable == 'estimates') o.rowId,
    }, hasLength(2));
  });
}
