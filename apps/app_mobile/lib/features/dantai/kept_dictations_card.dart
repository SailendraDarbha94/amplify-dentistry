/// The dictations on this phone that are still waiting for approval, on
/// the dantAI page of the home screen: after the app was closed, this is
/// where the dentist finds them again without remembering whose they were.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'dantai_strings.dart';
import 'dictation_store.dart';

/// A patient with a dictation that was not approved yet.
typedef WaitingDictation = ({Patient patient, DateTime dictatedAt});

/// The patients with an unapproved dictation on this phone, the latest
/// first. Read from the store, so it also lists what an earlier launch
/// left; a dictation older than `KeptDictation.maxAge` is not listed.
final keptDictationsProvider =
    FutureProvider.autoDispose<List<WaitingDictation>>((ref) async {
      final clinicId = ref.watch(currentClinicIdProvider);
      if (clinicId == null) return const [];
      final store = ref.watch(dictationStoreProvider);
      final patients = ref.watch(patientRepositoryProvider);
      final now = ref.read(clockProvider)();
      final waiting = <WaitingDictation>[];
      for (final kept in await store.all(clinicId)) {
        final id = kept.patientId;
        if (id == null || kept.isEmpty || kept.isExpired(now)) continue;
        final patient = await patients.getById(id);
        if (patient == null) continue;
        waiting.add((patient: patient, dictatedAt: kept.dictatedAt));
      }
      waiting.sort((a, b) => b.dictatedAt.compareTo(a.dictatedAt));
      return waiting;
    });

/// Lists [keptDictationsProvider]; a tap opens that patient's dictation.
/// Draws nothing when no dictation is waiting.
class KeptDictationsCard extends ConsumerWidget {
  /// Creates the card.
  const KeptDictationsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = ref.watch(keptDictationsProvider).value ?? const [];
    if (waiting.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SectionCard(
        key: const ValueKey('dantai-kept'),
        title: DantaiStrings.keptTitle,
        subtitle: DantaiStrings.keptHint,
        child: Column(
          children: [
            for (final (:patient, :dictatedAt) in waiting)
              ListTile(
                key: ValueKey('dantai-kept-${patient.id}'),
                contentPadding: EdgeInsets.zero,
                minTileHeight: 56,
                title: Text(patient.displayName),
                subtitle: Text(
                  DantaiStrings.keptWhen(AppFormat.dateTime(dictatedAt)),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await context.push('/patients/${patient.id}/dantai');
                  // Approved or discarded since: read the list again.
                  if (context.mounted) ref.invalidate(keptDictationsProvider);
                },
              ),
          ],
        ),
      ),
    );
  }
}
