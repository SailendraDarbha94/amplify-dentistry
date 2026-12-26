import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  late TestEnv env;
  late ClinicOverview overview;
  final from = DateTime.utc(2026, 10, 18);
  final to = DateTime.utc(2026, 10, 19);

  setUp(() async {
    env = await TestEnv.open();
    overview = ClinicOverview(env.db);
  });
  tearDown(() => env.close());

  Future<void> save(ProcedureRecord p) =>
      env.repos.chart.createProcedure(ctx, p);

  ProcedureRecord work(
    String id, {
    String code = 'FIL-COMP',
    ProcedureStatus status = ProcedureStatus.completed,
    DateTime? completedAt,
  }) => procedure(
    id: id,
    code: code,
    status: status,
  ).copyWith(completedAt: completedAt);

  test('completed procedures and payments keep to their span', () async {
    final last = to.subtract(const Duration(milliseconds: 1));
    await save(work('first', completedAt: from));
    await save(work('last', completedAt: last));
    await save(work('next-day', completedAt: to));
    await save(work('open', status: ProcedureStatus.accepted));
    final completed = await overview
        .watchCompletedProcedures(clinicId, from: from, to: to)
        .first;
    expect(completed.map((p) => p.id), unorderedEquals(['first', 'last']));

    for (final (id, at) in [('in', last), ('out', to)]) {
      await env.repos.billing.recordPayment(
        ctx,
        payment(id: id, invoiceId: null, receivedAt: at),
      );
    }
    final payments = await overview
        .watchPayments(clinicId, from: from, to: to)
        .first;
    expect(payments.map((p) => p.id), ['in']);
    expect(
      await overview.watchPayments('other', from: from, to: to).first,
      isEmpty,
    );
  });

  test('accepted work is the open lines of accepted plans, live', () async {
    final plans = env.repos.treatmentPlans;
    TreatmentPlanLine line(
      String id, {
      String planId = 'plan-1',
      String? procedureId,
      bool isAlternative = false,
      int sequence = 0,
    }) => planLine(
      id: id,
      planId: planId,
      isAlternative: isAlternative,
      sequence: sequence,
    ).copyWith(procedureId: procedureId);

    await save(work('p-open', status: ProcedureStatus.accepted));
    for (final s in [
      ProcedureStatus.inProgress,
      ProcedureStatus.completed,
      ProcedureStatus.deleted,
    ]) {
      await save(work('p-${s.name}', status: s));
    }
    await plans.savePlan(ctx, plan(), [
      line('no-procedure', sequence: 1),
      line('open', procedureId: 'p-open'),
      line('started', procedureId: 'p-inProgress', sequence: 2),
      line('done', procedureId: 'p-completed', sequence: 3),
      line('deleted', procedureId: 'p-deleted', sequence: 4),
      line('alternative', isAlternative: true, sequence: 5),
    ]);
    await plans.savePlan(ctx, plan(id: 'plan-2'), [
      line('not-accepted', planId: 'plan-2'),
    ]);

    final seen = <AcceptedWork>[];
    final sub = overview.watchAcceptedWork(clinicId).listen(seen.add);
    await pumpEventQueue();
    expect(seen.single.lines, isEmpty);

    await plans.acceptPlan(ctx, 'plan-1', signerName: 'Anil');
    await pumpEventQueue();
    expect(seen.last.plans.map((p) => p.id), ['plan-1']);
    expect(seen.last.lines.map((l) => l.id), ['open', 'no-procedure']);
    expect(seen.last.procedures.map((p) => p.id), ['p-open']);

    // Doing the work takes the line off without the plan being written.
    await env.repos.chart.setProcedureStatus(
      ctx,
      'p-open',
      ProcedureStatus.completed,
    );
    await pumpEventQueue();
    expect(seen.last.lines.map((l) => l.id), ['no-procedure']);
    await sub.cancel();
  });

  test('follow-up reads work in progress and the codes asked for', () async {
    await save(work('rct', code: 'RCT-MOL'));
    await save(work('filling'));
    await save(work('stalled', status: ProcedureStatus.inProgress));
    await save(
      work('rct-deleted', code: 'RCT-MOL', status: ProcedureStatus.deleted),
    );
    final rows = await overview
        .watchFollowUpProcedures(clinicId, codePrefixes: const ['RCT-'])
        .first;
    expect(rows.map((p) => p.id), unorderedEquals(['rct', 'stalled']));
  });
}
