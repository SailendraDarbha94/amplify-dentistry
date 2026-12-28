import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// What one month's hand-over to the accountant holds.
void main() {
  late TestEnv env;
  final november = DateTime(2026, 11);
  final december = DateTime(2026, 12);
  final january = DateTime(2027);

  setUp(() async => env = await TestEnv.open());
  tearDown(() => env.close());

  Future<Invoice> issue(String id, DateTime at) => env.repos.billing.issueDraft(
    ctx,
    draftInvoice(
      id: id,
      issuedAt: at.toUtc(),
      lines: [
        InvoiceLine(
          id: 'line-$id',
          description: 'Consultation',
          unitPrice: const Money.rupees(500),
          gstClass: GstClass.exemptHealthcare,
          sacHsnCode: '999312',
        ),
      ],
    ),
    at: at,
  );

  test(
    'a cancelled bill stays in its month and comes back in the later one',
    () async {
      final billing = env.repos.billing;
      final nov = await issue('nov', DateTime(2026, 11, 28, 11));
      await issue('dec', DateTime(2026, 12, 1));
      await issue('jan', january);
      await billing.voidInvoice(
        ctx,
        nov.id,
        reason: 'Wrong patient',
        at: DateTime(2026, 12, 5, 9),
      );

      final first = await env.repos.export.exportAccounts(
        ctx,
        from: november,
        to: december,
      );
      expect(first.issued.map((i) => i.id), ['nov']);
      expect(first.cancelled, isEmpty);

      final second = await env.repos.export.exportAccounts(
        ctx,
        from: december,
        to: january,
      );
      expect(second.issued.map((i) => i.id), ['dec']);
      expect(second.cancelled.single.invoice.id, 'nov');
      expect(second.cancelled.single.at, DateTime(2026, 12, 5, 9).toUtc());
      expect(second.patientNumbers.keys, [patientId]);

      final third = await env.repos.export.exportAccounts(
        ctx,
        from: january,
        to: DateTime(2027, 2),
      );
      expect(third.issued.map((i) => i.id), ['jan']);
      expect(third.cancelled, isEmpty);
    },
  );

  test('drafts are left out, voided or not', () async {
    final billing = env.repos.billing;
    final at = DateTime(2026, 12, 3).toUtc();
    await billing.saveDraft(ctx, draftInvoice(id: 'open', issuedAt: at));
    await billing.saveDraft(ctx, draftInvoice(id: 'dropped', issuedAt: at));
    await billing.voidInvoice(ctx, 'dropped', reason: 'Mistake', at: at);

    final accounts = await env.repos.export.exportAccounts(
      ctx,
      from: december,
      to: january,
    );
    expect(accounts.isEmpty, isTrue);
  });

  test('a payment names its bill from an earlier month', () async {
    final bill = await issue('nov', DateTime(2026, 11, 28));
    await env.repos.billing.recordPayment(
      ctx,
      Payment(
        id: 'pay',
        clinicId: clinicId,
        patientId: patientId,
        invoiceId: bill.id,
        amount: const Money.rupees(100),
        method: PaymentMethod.upi,
        receivedAt: DateTime(2026, 12, 2).toUtc(),
        receivedBy: dentistId,
        createdAt: DateTime(2026, 12, 2).toUtc(),
      ),
    );
    final accounts = await env.repos.export.exportAccounts(
      ctx,
      from: december,
      to: january,
    );
    expect(accounts.issued, isEmpty);
    expect(accounts.payments.single.id, 'pay');
    expect(accounts.invoiceNumbers, {bill.id: bill.number});
  });

  test('the hand-over is written to the audit log with its days', () async {
    await env.repos.export.exportAccounts(ctx, from: december, to: january);
    final events = await env.repos.audit.inRange(
      clinicId,
      DateTime(2020),
      DateTime(2100),
    );
    final event = events.firstWhere((e) => e.action == AuditAction.export);
    expect(event.entityType, 'Clinic');
    expect(event.reason, endsWith('2026-12-01 to 2026-12-31'));
  });
}
