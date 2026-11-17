import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// [LinkConflict.createOnServer]: this phone's clinic was never linked and
/// the signed-in account belongs to no clinic. Before anything is sent the
/// account is asked whether it creates the clinic on the server as its
/// owner member, or signs out; the clinic stays on this phone either way.
class CreateOnServerView extends ConsumerWidget {
  /// Creates the view for [link], asked of the account labelled [account].
  const CreateOnServerView({
    super.key,
    required this.link,
    required this.account,
  });

  /// The link state holding the question.
  final ClinicLinkState link;

  /// The signed-in account's label (email or phone).
  final String? account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final controller = ref.read(clinicLinkProvider.notifier);
    final owner = link.ownerName;
    final label = account;
    return ListView(
      key: const ValueKey('link-create-on-server'),
      padding: AppSpacing.screenPadding,
      children: [
        if (label != null)
          Text(
            MobileStrings.signedInAs(label),
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: AppSpacing.md),
        SectionCard(
          title: link.localClinicName ?? MobileStrings.onlyOnThisPhone,
          subtitle: link.localClinicName == null
              ? null
              : MobileStrings.onlyOnThisPhone,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                MobileStrings.createOnServerQuestion(
                  link.localClinicName,
                  label,
                  owner,
                ),
                key: const ValueKey('link-create-question'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(MobileStrings.createOnServerBody(owner)),
              const SizedBox(height: AppSpacing.lg),
              BigActionButton(
                key: const ValueKey('link-confirm-create'),
                label: MobileStrings.createOnServerConfirm(owner),
                icon: Icons.cloud_upload_outlined,
                onPressed: controller.confirmCreate,
              ),
              const SizedBox(height: AppSpacing.sm),
              BigActionButton(
                key: const ValueKey('link-keep-local'),
                label: MobileStrings.signOutInstead,
                icon: Icons.logout,
                tonal: true,
                onPressed: controller.keepLocalAndSignOut,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
