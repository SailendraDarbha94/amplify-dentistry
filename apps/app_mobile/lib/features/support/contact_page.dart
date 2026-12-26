import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart'
    show linkLauncherProvider;
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'support_contact.dart';
import 'support_details.dart';
import 'support_strings.dart';

/// The build and system the page names; tests override it.
final Provider<ErrorEnvironment> appEnvironmentProvider =
    Provider<ErrorEnvironment>((ref) => ErrorEnvironment.current());

/// Contact page: how to write to or call the app's maker, which build this
/// is, and what the app reports about its own errors. Reachable from More
/// and, before a clinic exists, from the sign-in and onboarding pages.
class ContactPage extends ConsumerWidget {
  /// Creates the page.
  const ContactPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final appName = context.strings.appName;
    final contact = ref.watch(supportContactProvider);
    final environment = ref.watch(appEnvironmentProvider);
    final reporter = ref.watch(errorReporterProvider);
    final system = systemName(environment.platform);
    final opening = SupportStrings.messageOpening(
      appName,
      environment.appVersion,
      system,
    );
    return Scaffold(
      appBar: AppBar(title: const Text(SupportStrings.contactUs)),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          Text(SupportStrings.intro, style: theme.textTheme.bodyLarge),
          const SizedBox(height: AppSpacing.lg),
          if (!contact.hasAny)
            const SectionCard(
              key: ValueKey('contact-not-set'),
              title: SupportStrings.notSetTitle,
              child: Text(SupportStrings.notSetBody),
            )
          else
            SectionCard(
              title: SupportStrings.waysToReachUs,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(SupportStrings.noPatientDetails),
                  const SizedBox(height: AppSpacing.sm),
                  if (contact.whatsappNumber case final number?)
                    _ContactOption(
                      id: 'whatsapp',
                      icon: Icons.chat_outlined,
                      label: SupportStrings.whatsapp,
                      address: number,
                      link: contact.whatsappLink(opening),
                    ),
                  if (contact.emailAddress case final address?)
                    _ContactOption(
                      id: 'email',
                      icon: Icons.mail_outline,
                      label: SupportStrings.email,
                      address: address,
                      link: contact.emailLink(
                        subject: SupportStrings.emailSubject(appName),
                        body: opening,
                      ),
                    ),
                  if (contact.phoneNumber case final number?)
                    _ContactOption(
                      id: 'phone',
                      icon: Icons.call_outlined,
                      label: SupportStrings.call,
                      address: number,
                      link: contact.phoneLink,
                    ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          SectionCard(
            title: SupportStrings.aboutThisApp,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(appName, style: theme.textTheme.titleSmall),
                Text(
                  '${SupportStrings.version(environment.appVersion)}'
                  '  ·  $system',
                ),
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(
                  key: const ValueKey('contact-copy-details'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () => _copy(
                    context,
                    what: SupportStrings.appDetails,
                    text: appDetailsText(
                      appName: appName,
                      environment: environment,
                      waiting: reporter.pending.value,
                    ),
                  ),
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text(SupportStrings.copyAppDetails),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          SectionCard(
            title: SupportStrings.errorReports,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(SupportStrings.errorReportsBody),
                const SizedBox(height: AppSpacing.sm),
                if (!reporter.enabled)
                  Text(
                    SupportStrings.errorReportsOff,
                    style: theme.textTheme.bodySmall,
                  )
                else
                  ValueListenableBuilder<List<ErrorReport>>(
                    valueListenable: reporter.pending,
                    builder: (context, waiting, _) => Text(
                      SupportStrings.reportsWaiting(waiting.length),
                      key: const ValueKey('contact-reports-waiting'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _copy(
  BuildContext context, {
  required String what,
  required String text,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(SnackBar(content: Text(SupportStrings.copied(what))));
}

/// One way to reach the maker: tap to open the app for it, or copy the
/// address to use it elsewhere.
class _ContactOption extends ConsumerWidget {
  const _ContactOption({
    required this.id,
    required this.icon,
    required this.label,
    required this.address,
    required this.link,
  });

  final String id;
  final IconData icon;
  final String label;
  final String address;
  final Uri? link;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final target = link;
    if (target == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final opened = await ref.read(linkLauncherProvider)(target);
    if (opened) return;
    messenger.showSnackBar(
      SnackBar(content: Text(SupportStrings.couldNotOpen(label, address))),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    key: ValueKey('contact-$id'),
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    subtitle: Text(address),
    trailing: IconButton(
      key: ValueKey('contact-$id-copy'),
      icon: const Icon(Icons.copy_outlined),
      tooltip: SupportStrings.copy(address),
      onPressed: () => _copy(context, what: label, text: address),
    ),
    onTap: () => _open(context, ref),
  );
}
