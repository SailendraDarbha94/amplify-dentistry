import 'dart:typed_data';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_messaging/ampdent_messaging.dart';
import 'package:ampdent_mobile/core/app_strings.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/patient_links.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/consent/document_preview_page.dart';
import 'package:ampdent_mobile/features/recall/patient_messenger.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'plan_dialogs.dart';
import 'plan_model.dart';
import 'plan_providers.dart';

/// Issues the next estimate version for [editor]'s plan, asking for a
/// justification from version 2 on (prefilled with the reason when GST rose
/// since the latest one). Returns null when cancelled or refused.
Future<Estimate?> runEstimateFlow(
  BuildContext context,
  WidgetRef ref, {
  required PlanEditor editor,
}) async {
  final service = ref.read(planServiceProvider);
  final now = ref.read(clockProvider)();
  final version = await service.nextEstimateVersion(editor.plan.id);
  final suggested = version > 1
      ? await service.suggestedRevisionReason(editor.plan.id, at: now)
      : null;
  String? justification;
  if (!context.mounted) return null;
  if (version > 1) {
    justification = await EstimateJustificationSheet.show(
      context,
      version: version,
      initialText: suggested,
    );
    if (justification == null) return null;
    if (justification.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A revised estimate needs a justification'),
          ),
        );
      }
      return null;
    }
  }
  try {
    final estimate = await service.issueEstimate(
      editor.plan.id,
      justification: justification,
      now: now,
    );
    ref.invalidate(planEstimatesProvider(editor.plan.id));
    return estimate;
  } on ArgumentError catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message?.toString() ?? e.toString())),
      );
    }
    return null;
  }
}

/// The PDF of [estimate] as the preview prints it. [plan] and [planLines]
/// are the plan as it is now: `EstimatePdf` prints them, grouped by phase
/// with alternatives, only while they are still the lines the estimate was
/// issued from. Once the plan has changed the estimate prints its own
/// lines, so an older version never shows a later version's plan.
/// [planEstimates] are every estimate of the plan: with them the PDF tells
/// which version the patient accepted, the only one that prints the signer.
EstimatePdf estimatePdf({
  required Patient patient,
  required Clinic clinic,
  required ClinicMember dentist,
  required Estimate estimate,
  required DocumentFonts fonts,
  TreatmentPlan? plan,
  List<TreatmentPlanLine> planLines = const [],
  List<Estimate> planEstimates = const [],
}) => EstimatePdf(
  clinic: clinic,
  dentist: dentist,
  patient: patient,
  estimate: estimate,
  plan: plan,
  planLines: planLines,
  planEstimates: planEstimates,
  theme: DocumentTheme(fonts: fonts),
);

/// Opens the estimate PDF ([estimatePdf]) with print/share and a button that
/// sends it to the patient ([EstimateSendBar]).
Future<void> showEstimatePreview(
  BuildContext context,
  WidgetRef ref, {
  required Patient patient,
  required Clinic clinic,
  required ClinicMember dentist,
  required Estimate estimate,
  TreatmentPlan? plan,
  List<TreatmentPlanLine> planLines = const [],
  List<Estimate> planEstimates = const [],
}) {
  final fileName = 'Estimate_${estimate.number}_v${estimate.version}.pdf';
  Future<Uint8List> render(DocumentFonts fonts) => estimatePdf(
    patient: patient,
    clinic: clinic,
    dentist: dentist,
    estimate: estimate,
    fonts: fonts,
    plan: plan,
    planLines: planLines,
    planEstimates: planEstimates,
  ).build();
  return DocumentPreviewPage.show(
    context,
    title: 'Estimate ${estimate.number} v${estimate.version}',
    fileName: fileName,
    render: render,
    footer: EstimateSendBar(
      patient: patient,
      clinic: clinic,
      estimate: estimate,
      fileName: fileName,
      render: render,
    ),
  );
}

/// The bar under the estimate preview: sends the PDF, or the ESTIMATE_LINK
/// message once patient pages exist ([patientLinksLiveProvider]).
class EstimateSendBar extends ConsumerWidget {
  /// Creates the bar.
  const EstimateSendBar({
    super.key,
    required this.patient,
    required this.clinic,
    required this.estimate,
    required this.fileName,
    required this.render,
  });

  /// Patient the estimate is for.
  final Patient patient;

  /// Issuing clinic.
  final Clinic clinic;

  /// Estimate shown above the bar.
  final Estimate estimate;

  /// Name of the shared file.
  final String fileName;

  /// Builds the same PDF the preview shows.
  final Future<Uint8List> Function(DocumentFonts fonts) render;

  Future<void> _sharePdf(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.strings.somethingWentWrong;
    try {
      final bytes = await render(await ref.read(documentFontsProvider.future));
      await ref.read(pdfSharerProvider)(bytes, fileName: fileName);
    } on Object catch (e) {
      const Logger('plan').warning('sharing an estimate failed', error: e);
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  /// Sends the ESTIMATE_LINK through the shared [PatientMessenger]: opt-in
  /// check, guardian routing for minors, and the message-log row closed as
  /// `sent` or `cancelled` depending on whether WhatsApp opened.
  Future<void> _send(BuildContext context, WidgetRef ref) async {
    final template = templateByCode('ESTIMATE_LINK');
    if (template == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await ref
          .read(patientMessengerProvider)
          .send(
            patient: patient,
            clinic: clinic,
            template: template,
            variables: {
              'document_number': '${estimate.number} v${estimate.version}',
              'link': pendingPortalLink,
              'clinic_phone': clinic.whatsappPhone ?? clinic.phone,
            },
            decide: documentSendDecision,
          );
      if (!result.decision.allowed) {
        messenger.showSnackBar(
          SnackBar(content: Text(sendDenialText(result.decision.reason))),
        );
      } else if (result.queued) {
        messenger.showSnackBar(
          const SnackBar(content: Text(MobileStrings.queuedForDelivery)),
        );
      } else if (result.launchFailed) {
        messenger.showSnackBar(
          const SnackBar(content: Text('WhatsApp could not be opened')),
        );
      }
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final linksLive = ref.watch(patientLinksLiveProvider);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: BigActionButton(
          key: ValueKey(linksLive ? 'estimate-whatsapp' : 'estimate-share-pdf'),
          label: linksLive ? 'Send link on WhatsApp' : sendPdfLabel,
          icon: linksLive ? Icons.send_outlined : Icons.share_outlined,
          tonal: true,
          onPressed: () =>
              linksLive ? _send(context, ref) : _sharePdf(context, ref),
        ),
      ),
    );
  }
}

/// Lists the estimates issued for a plan; tapping one opens its PDF.
Future<void> showEstimatesSheet(
  BuildContext context,
  WidgetRef ref, {
  required List<Estimate> estimates,
  required ValueChanged<Estimate> onOpen,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  builder: (ctx) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    children: [
      Padding(
        padding: AppSpacing.horizontalGutter,
        child: Text(
          '${ctx.strings.estimate}s',
          style: Theme.of(ctx).textTheme.titleLarge,
        ),
      ),
      if (estimates.isEmpty)
        Padding(
          padding: AppSpacing.screenPadding,
          child: Text(ctx.strings.nothingHere),
        ),
      for (final e in estimates.reversed)
        ListTile(
          key: ValueKey('estimate-row-${e.id}'),
          leading: const Icon(Icons.request_quote_outlined),
          title: Text('v${e.version}  ${e.number}'),
          subtitle: Text(
            '${AppFormat.date(e.issuedAt)}  |  ${AppFormat.enumLabel(e.status)}'
            '${e.justification == null ? '' : '\n${e.justification}'}',
          ),
          isThreeLine: e.justification != null,
          trailing: MoneyText(AppFormat.money(e.grandTotal, showPaise: false)),
          onTap: () {
            Navigator.of(ctx).pop();
            onOpen(e);
          },
        ),
    ],
  ),
);
