import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'money_model.dart';

/// Payments and refunds of the clinic inside a [MoneySpan], newest first.
final spanPaymentsProvider = StreamProvider.autoDispose
    .family<List<Payment>, MoneySpan>((ref, span) {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return Stream.value(const []);
      return ref
          .watch(billingRepositoryProvider)
          .watchPaymentsForClinic(clinicId, from: span.from, to: span.to);
    });

final _owingBalancesProvider = StreamProvider.autoDispose<Map<String, Money>>((
  ref,
) {
  final clinicId = ref.watch(currentClinicIdProvider);
  if (clinicId == null) return Stream.value(const {});
  return ref.watch(billingRepositoryProvider).watchOwingBalances(clinicId);
});

final _openInvoicesProvider = StreamProvider.autoDispose<List<Invoice>>((ref) {
  final clinicId = ref.watch(currentClinicIdProvider);
  if (clinicId == null) return Stream.value(const []);
  return ref
      .watch(billingRepositoryProvider)
      .watchOutstandingInvoices(clinicId);
});

/// Who owes the clinic, the largest amount first; live, so a payment taken
/// on a patient's page is gone from the list on the way back.
final clinicDuesProvider = Provider.autoDispose<AsyncValue<List<PatientDue>>>((
  ref,
) {
  final balances = ref.watch(_owingBalancesProvider);
  final invoices = ref.watch(_openInvoicesProvider);
  for (final part in [balances, invoices]) {
    if (part.hasError) return AsyncError(part.error!, part.stackTrace!);
  }
  if (!balances.hasValue || !invoices.hasValue) return const AsyncLoading();
  return AsyncData(
    duesFrom(balances: balances.requireValue, invoices: invoices.requireValue),
  );
});

/// Reads the dues again after an error.
void retryDues(WidgetRef ref) {
  ref
    ..invalidate(_owingBalancesProvider)
    ..invalidate(_openInvoicesProvider);
}
