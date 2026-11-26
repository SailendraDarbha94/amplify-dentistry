import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dantai_providers.dart';
import 'dantai_strings.dart';

/// Settings page of the dantAI add-on: whether it is switched on for the
/// clinic, what it sends where, and this month's use (the owner sees every
/// dentist's, a dentist their own). Read from the server; the phone keeps
/// no meter.
class DantaiSettingsPage extends ConsumerWidget {
  /// Creates the page.
  const DantaiSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(dantaiStatusProvider);
    return Scaffold(
      appBar: AppBar(title: const Text(DantaiStrings.name)),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          const Text(DantaiStrings.aboutAddOn),
          const SizedBox(height: AppSpacing.md),
          status.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => ErrorView(
              message: DantaiStrings.failure(DantaiFailure.offline),
              onRetry: () => ref.invalidate(dantaiStatusProvider),
            ),
            data: (s) => s == null
                ? const SectionCard(
                    title: MobileStrings.cloudNotConfigured,
                    child: Text(DantaiStrings.needsAccount),
                  )
                : _Status(status: s),
          ),
          const SizedBox(height: AppSpacing.md),
          const SectionCard(
            title: 'Where your dictation goes',
            child: Text(DantaiStrings.aboutData),
          ),
        ],
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.status});

  final DantaiStatus status;

  static String _minutes(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return m == 0 ? '$s s' : '$m min ${s.toString().padLeft(2, '0')} s';
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionCard(
        title: 'Status',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StatusBadge(
              key: const ValueKey('dantai-status'),
              label: status.enabled
                  ? DantaiStrings.switchedOn
                  : DantaiStrings.switchedOff,
              tone: status.enabled ? BadgeTone.success : BadgeTone.neutral,
            ),
            if (!status.enabled)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: Text(DantaiStrings.askToSwitchOn),
              ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      SectionCard(
        title: 'Use this month',
        subtitle: status.month,
        child: status.members.isEmpty
            ? const Text('No dictations yet this month.')
            : Column(
                children: [
                  for (final m in status.members)
                    ListTile(
                      key: ValueKey('dantai-usage-${m.memberId}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(m.name),
                      subtitle: Text(
                        '${DantaiStrings.count(m.sessions, 'dictation', 'dictations')}'
                        '  |  ${_minutes(m.speechSeconds)} of speech'
                        '  |  ${DantaiStrings.count(m.drafts, 'draft', 'drafts')}',
                      ),
                    ),
                  if (status.members.length > 1)
                    ListTile(
                      key: const ValueKey('dantai-usage-total'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Clinic total'),
                      subtitle: Text(
                        '${DantaiStrings.count(status.sessions, 'dictation', 'dictations')}'
                        '  |  ${_minutes(status.speechSeconds)} of speech'
                        '  |  ${DantaiStrings.count(status.drafts, 'draft', 'drafts')}',
                      ),
                    ),
                ],
              ),
      ),
    ],
  );
}
