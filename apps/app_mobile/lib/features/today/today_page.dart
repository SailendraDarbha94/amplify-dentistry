// Today tab, built around the next patient: who they are, what to know before
// they sit down, and "Start visit". Then the patients after them, then what is
// left before the clinic closes (work without a bill, tomorrow's reminders,
// the day's money). Adding a patient, booking and dictating stay in reach at
// the bottom of the screen. Further down: who is done, the clinic's other
// lists, and the home-screen numbers from docs/research/02-product-spec.md
// ("Reports and KPIs"): today's production, this month's collections,
// overdue recall value, accepted-but-unscheduled treatment value and
// no-show rate. The pending-sync banner belongs to the app shell, not to
// this page.

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/local_day.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/compliance/compliance_providers.dart';
import 'package:ampdent_mobile/features/dantai/dantai_strings.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'minute_ticker.dart';
import 'today_appointments.dart';
import 'today_closing.dart';
import 'today_kpis.dart';
import 'today_providers.dart';
import 'today_sheets.dart';
import 'today_strings.dart';

export 'today_providers.dart'
    show overdueRecallValueProvider, todaysAppointmentsProvider;

/// Today tab: the next patient, the ones after, what is left to do, then the
/// clinic's lists and numbers, with the three quick buttons at the bottom.
class TodayPage extends ConsumerWidget {
  /// Creates the page.
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.strings;
    final theme = Theme.of(context);
    final clinic = ref.watch(currentClinicProvider).value;
    final member = ref.watch(currentMemberProvider).value;
    final day = ref.watch(localDayProvider);
    final appointments = ref.watch(todaysAppointmentsProvider).value;
    final kpis = ref.watch(todayKpisProvider);
    final alerts = ref.watch(complianceAlertCountProvider);
    String money(TodayKpis? k, Money Function(TodayKpis) pick) =>
        k == null ? '-' : AppFormat.money(pick(k), showPaise: false);
    return Scaffold(
      appBar: _TodayBar(
        children: [
          Text(AppFormat.weekdayDate(day), style: theme.textTheme.labelLarge),
          if (member != null)
            Text(
              [?clinic?.name, member.displayName].join('  ·  '),
              style: theme.textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
      bottomNavigationBar: const _QuickButtons(),
      body: ListView(
        padding: AppSpacing.screenPadding.copyWith(top: AppSpacing.xs),
        children: [
          MinuteTicker(builder: (_, now) => TodayPatients(now: now)),
          MinuteTicker(builder: (_, now) => BeforeYouClose(now: now)),
          MinuteTicker(builder: (_, now) => TodayDone(now: now)),
          const SizedBox(height: AppSpacing.xl),
          Text(TodayStrings.clinicLists, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          _TileRow([
            QuickActionTile(
              key: const ValueKey('qa-recall'),
              icon: Icons.notifications_outlined,
              label: s.recall,
              onTap: () => context.push('/recall'),
            ),
            QuickActionTile(
              key: const ValueKey('qa-lab'),
              icon: Icons.science_outlined,
              label: s.lab,
              onTap: () => context.push('/lab'),
            ),
            QuickActionTile(
              key: const ValueKey('qa-compliance'),
              icon: Icons.verified_user_outlined,
              label: 'Compliance',
              badgeCount: alerts == 0 ? null : alerts,
              color: alerts == 0 ? null : AppColors.of(context).warning,
              onTap: () => context.push('/compliance'),
            ),
          ]),
          const SizedBox(height: AppSpacing.xl),
          Text(TodayStrings.numbers, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          Column(
            children: [
              _TileRow([
                KpiTile(
                  key: const ValueKey('kpi-production'),
                  label: "Today's production",
                  value: money(kpis, (k) => k.productionToday),
                  icon: Icons.trending_up,
                  pending: kpis == null,
                  onTap: () =>
                      showTodaySheet(context, const CompletedTodaySheet()),
                ),
                KpiTile(
                  key: const ValueKey('kpi-collections'),
                  label: 'Collections this month',
                  value: money(kpis, (k) => k.collectionsThisMonth),
                  icon: Icons.payments_outlined,
                  pending: kpis == null,
                ),
              ]),
              const SizedBox(height: AppSpacing.sm),
              _TileRow([
                KpiTile(
                  key: const ValueKey('kpi-recall'),
                  label: 'Overdue recall value',
                  value: money(kpis, (k) => k.overdueRecallValue),
                  icon: Icons.notifications_outlined,
                  pending: kpis == null,
                  onTap: () => context.push('/recall'),
                ),
                KpiTile(
                  key: const ValueKey('kpi-unscheduled'),
                  label: 'Accepted, not scheduled',
                  value: money(kpis, (k) => k.acceptedUnscheduledValue),
                  icon: Icons.pending_actions_outlined,
                  pending: kpis == null,
                  onTap: () =>
                      showTodaySheet(context, const UnscheduledPlanSheet()),
                ),
              ]),
              const SizedBox(height: AppSpacing.sm),
              _TileRow([
                KpiTile(
                  key: const ValueKey('kpi-noshow'),
                  label: 'No-show rate this month',
                  value: kpis == null ? '-' : formatRate(kpis.noShowRate),
                  semanticLabel: noShowSemanticLabel(kpis),
                  icon: Icons.person_off_outlined,
                  pending: kpis == null,
                  onTap: () => context.go('/schedule'),
                ),
                KpiTile(
                  key: const ValueKey('kpi-appointments'),
                  label: 'Appointments today',
                  value: appointments == null ? '-' : '${appointments.length}',
                  icon: Icons.calendar_today_outlined,
                  pending: appointments == null,
                  onTap: () => context.go('/schedule'),
                ),
              ]),
            ],
          ),
        ],
      ),
    );
  }
}

/// The page's bar: the date, with the clinic and the member acting under it.
class _TodayBar extends StatelessWidget implements PreferredSizeWidget {
  const _TodayBar({required this.children});

  final List<Widget> children;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    title: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
    actions: [
      IconButton(
        tooltip: context.strings.settings,
        icon: const Icon(Icons.settings_outlined),
        onPressed: () => context.push('/settings'),
      ),
    ],
  );
}

/// What a walk-in or a phone call needs, and dantAI, always at the thumb:
/// they do not scroll with the page.
class _QuickButtons extends StatelessWidget {
  const _QuickButtons();

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.gutter,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            for (final (i, (key, icon, label, spoken, path)) in [
              (
                'qa-new-patient',
                Icons.person_add_alt_1,
                TodayStrings.patientShort,
                s.newPatient,
                '/patients/new',
              ),
              (
                'qa-new-appointment',
                Icons.event_available_outlined,
                TodayStrings.bookShort,
                s.appointment,
                '/schedule/new',
              ),
              (
                'qa-dantai-home',
                Icons.mic_none,
                DantaiStrings.name,
                DantaiStrings.name,
                '/dantai',
              ),
            ].indexed) ...[
              if (i > 0) const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.tonalIcon(
                  key: ValueKey(key),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                  ),
                  onPressed: () => context.push(path),
                  icon: Icon(icon),
                  label: Semantics(
                    label: spoken,
                    excludeSemantics: true,
                    child: OneLine(label),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One row of equally wide tiles, each as tall as the tallest of them. The
/// row takes the height its tiles need, so a caption that wraps to a second
/// line, or larger text set on the phone, makes the row taller instead of
/// being cut.
class _TileRow extends StatelessWidget {
  const _TileRow(this.tiles);

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, tile) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(child: tile),
          ],
        ],
      ),
    );
  }
}

/// One KPI card. [pending] renders the value muted while it loads. The
/// caption shows in full, on two lines where one is too narrow for it.
class KpiTile extends StatelessWidget {
  /// Creates a tile.
  const KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.onTap,
    this.pending = false,
    this.semanticLabel,
  });

  /// Caption.
  final String label;

  /// Headline number or text.
  final String value;

  /// Screen-reader text replacing the visible value and caption when the
  /// value alone (a dash) would not read as anything.
  final String? semanticLabel;

  /// Corner icon.
  final IconData icon;

  /// Tap target.
  final VoidCallback? onTap;

  /// Whether the KPI is still loading.
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final card = Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, color: muted, size: 20),
              const SizedBox(height: AppSpacing.xs),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pending
                    ? theme.textTheme.titleMedium?.copyWith(color: muted)
                    : theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
          ),
        ),
      ),
    );
    final semantic = semanticLabel;
    if (semantic == null) return card;
    return Semantics(
      container: true,
      label: semantic,
      button: onTap != null,
      onTap: onTap,
      child: ExcludeSemantics(child: card),
    );
  }
}
