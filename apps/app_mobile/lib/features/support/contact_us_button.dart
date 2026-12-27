import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'routes.dart' show contactLocation;
import 'support_strings.dart';

/// Help button for the app bar of a page outside the tabs (sign-in,
/// onboarding), where More is not reachable yet.
class ContactUsButton extends StatelessWidget {
  /// Creates the button.
  const ContactUsButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('contact-us-button'),
    icon: const Icon(Icons.help_outline),
    tooltip: SupportStrings.contactUs,
    onPressed: () => context.push(contactLocation),
  );
}
