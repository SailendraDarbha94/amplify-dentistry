import 'package:ampdent_core/ampdent_core.dart';
import 'package:pdf/widgets.dart' as pw;

import '../text/formatters.dart';
import '../theme/document_theme.dart';
import '../theme/document_widgets.dart';

/// Whether [estimate] is the version the patient accepted with [plan], the
/// plan as it is now, and so the only one whose signature block names the
/// signer. The signature is recorded on the plan with the estimate it was
/// given on; on a plan signed before that was recorded, it is worked out
/// from [planEstimates], every estimate issued for the plan ([estimate] may
/// be among them). See `acceptedEstimateOf`.
///
/// When it is worked out, a superseded estimate is told from the accepted
/// one by the version that replaced it; when [planEstimates] holds no later
/// version of it, it is not shown as signed. False with no [plan], and for
/// another plan's.
bool estimateSignedByPatient(
  Estimate estimate, {
  TreatmentPlan? plan,
  List<Estimate> planEstimates = const [],
}) {
  if (plan == null) return false;
  final others = planEstimates.where((e) => e.id != estimate.id).toList();
  if (plan.acceptedEstimateId == null &&
      estimate.status == EstimateStatus.superseded &&
      !others.any(
        (e) => e.planId == estimate.planId && e.version > estimate.version,
      )) {
    return false;
  }
  return acceptedEstimateOf(plan, [estimate, ...others])?.id == estimate.id;
}

/// The lines under the patient's signature box of [estimate]: the signer
/// and the time from [plan] when [signed] ([estimateSignedByPatient]),
/// otherwise the blank line it was issued with.
List<String> estimateSignerLines(
  Estimate estimate, {
  required TreatmentPlan? plan,
  required bool signed,
}) => [
  if (signed && plan?.acceptedBySignerName != null)
    'Signed by ${plan!.acceptedBySignerName}',
  if (signed && plan?.acceptedAt != null)
    'on ${formatDateTime(plan!.acceptedAt!)}',
  // An estimate marked accepted with no plan at hand has no signer to
  // name, and no blank line to invite another signature.
  if (!signed && (plan != null || estimate.status != EstimateStatus.accepted))
    'Name, relationship and date',
];

/// The acceptance statement and the two signature boxes at the foot of an
/// estimate; [signerLines] go under the patient's box.
pw.Widget estimateAcceptanceBlock(
  DocumentTheme theme, {
  required ClinicMember dentist,
  required List<String> signerLines,
}) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  children: [
    pw.Text(
      'I have had the planned treatment, its alternatives and the above '
      'estimate explained to me and accept it.',
    ),
    pw.SizedBox(height: 14),
    pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        DocumentWidgets.signatureBox(
          theme,
          caption: 'Patient / guardian signature',
          lines: signerLines,
        ),
        DocumentWidgets.signatureBox(
          theme,
          caption: 'Dentist',
          lines: [
            theme.dentistNameLine(dentist),
            theme.registrationLine(dentist),
          ],
        ),
      ],
    ),
  ],
);
