import 'package:ampdent_core/ampdent_core.dart';
import 'package:pdf/widgets.dart' as pw;

import '../hash/document_hash.dart';
import '../text/formatters.dart';
import '../text/indian_number_words.dart';
import '../theme/document_widgets.dart';
import 'document_builder.dart';

/// Written treatment estimate (DCI Code 5.7.1: issued before treatment,
/// versioned, with a justification on any revision).
///
/// An estimate is the document the patient was given, so every print shows
/// what is frozen on [estimate], whatever has happened to its plan since:
/// its lines, prices and GST and, grouped by phase with the alternatives,
/// the plan it was issued from ([printedPlan]).
class EstimatePdf extends DocumentBuilder {
  /// Creates the builder.
  EstimatePdf({
    required super.clinic,
    required ClinicMember super.dentist,
    required this.patient,
    required this.estimate,
    this.plan,
    this.planLines = const [],
    required super.theme,
  });

  /// The patient.
  final Patient patient;

  /// The estimate being printed.
  final Estimate estimate;

  /// The plan the estimate was produced from, as it is now, when available
  /// (its acceptance is printed in the signature block).
  final TreatmentPlan? plan;

  /// Lines of [plan] as they are now, printed only under the second rule of
  /// [printedPlan].
  final List<TreatmentPlanLine> planLines;

  /// The plan this estimate prints, or null when it lists its own lines
  /// flat:
  ///
  /// 1. the plan frozen on it at issue (`Estimate.planSnapshot`), whatever
  ///    [plan] and [planLines] are now;
  /// 2. for an estimate issued before that was stored, [plan] with
  ///    [planLines], only while they still hash to its `planSnapshotHash`,
  ///    which proves they are the lines the patient was given;
  /// 3. none for such an estimate once its plan has changed (or with no
  ///    hash, or of another plan): it stores no phase and no alternative.
  late final EstimatePlanSnapshot? printedPlan = _printedPlan();

  EstimatePlanSnapshot? _printedPlan() {
    final stored = estimate.planSnapshot;
    if (stored != null) return stored;
    final currentPlan = plan;
    final issuedHash = estimate.planSnapshotHash;
    if (currentPlan == null ||
        issuedHash == null ||
        issuedHash != computePlanSnapshotHash(currentPlan, planLines)) {
      return null;
    }
    return EstimatePlanSnapshot.of(
      currentPlan,
      planLines,
      clinicGstRegistered: clinic.isGstRegistered,
    );
  }

  /// Whether the tables are grouped by phase with alternatives
  /// ([printedPlan] has lines) or the estimate's own lines are listed flat.
  bool get groupedByPlan => printedPlan?.lines.isNotEmpty ?? false;

  /// Whether the estimate's own lines show GST (`estimateShowsGst`): an
  /// estimate with no line at a rate, such as an unregistered clinic's, has
  /// no GST column on them.
  bool get showsGst => estimateShowsGst(estimate);

  /// Whether the alternatives show GST. An alternative is not priced on the
  /// estimate, so this follows whether the clinic had a GSTIN at issue
  /// (today, for an estimate that stores no plan): a registered clinic
  /// marks a taxable alternative even when every planned line is exempt.
  /// Without printed alternatives this is [showsGst].
  bool get alternativesShowGst =>
      showsGst ||
      (groupedByPlan &&
          printedPlan!.clinicGstRegistered &&
          printedPlan!.lines.any(
            (l) => l.isAlternative && l.gstClass != GstClass.exemptHealthcare,
          ));

  @override
  String? get supplierGstin => alternativesShowGst ? super.supplierGstin : null;

  @override
  String get title => 'TREATMENT ESTIMATE';

  @override
  String? get subtitle =>
      'No. ${estimate.number}  |  v${estimate.version}  |  '
      '${formatDate(estimate.issuedAt)}';

  @override
  String get documentHash => documentContentHash(estimate.toJson());

  @override
  String? get watermark => estimate.status == EstimateStatus.superseded
      ? 'SUPERSEDED'
      : estimate.status == EstimateStatus.draft
      ? 'DRAFT'
      : null;

  @override
  String? get footerNote =>
      'Estimate issued before treatment under DCI Code of Ethics 5.7.1; fees '
      'are indicative and may change with clinical findings.';

  @override
  String get suggestedFileName =>
      'Estimate_${estimate.number}_v${estimate.version}.pdf';

  @override
  List<pw.Widget> buildBody(pw.Context context) {
    final asOf = estimate.issuedAt;
    return [
      DocumentWidgets.infoColumns(
        theme,
        left: [
          MapEntry('Patient', patient.displayName),
          MapEntry('Patient No.', patient.patientNumber),
          MapEntry('Age / Sex', formatAgeSex(patient, asOf)),
          MapEntry('Phone', patient.phone),
        ],
        right: [
          MapEntry('Estimate No.', estimate.number),
          MapEntry('Version', '${estimate.version}'),
          MapEntry('Issued', formatDate(estimate.issuedAt)),
          MapEntry(
            'Valid until',
            estimate.validUntil == null
                ? 'Until the next review'
                : formatDate(estimate.validUntil!),
          ),
          MapEntry('Status', humanizeEnumName(estimate.status.name)),
          if (_planTitle != null) MapEntry('Treatment plan', _planTitle!),
        ],
      ),
      if (estimate.version > 1 && estimate.justification != null)
        DocumentWidgets.noteBox(
          theme,
          'Revision ${estimate.version}: ${estimate.justification}',
        ),
      pw.SizedBox(height: 6),
      ..._lineSections(),
      pw.SizedBox(height: 8),
      _totals(),
      pw.SizedBox(height: 4),
      pw.Text(
        'Amount in words: ${rupeesInWords(estimate.grandTotal)}',
        style: theme.boldStyle,
      ),
      pw.SizedBox(height: 10),
      pw.Text(
        'This estimate covers the procedures listed. Laboratory charges, '
        'medicines and any additional procedures found necessary during '
        'treatment are not included unless stated. Multi-sitting procedures '
        'are billed per completed stage.',
        style: theme.mutedStyle,
      ),
      pw.SizedBox(height: 22),
      _acceptanceBlock(),
    ];
  }

  /// The plan title as issued when the estimate stores it, else today's.
  String? get _planTitle => estimate.planSnapshot?.planTitle ?? plan?.title;

  List<pw.Widget> _lineSections() {
    final printed = printedPlan;
    if (printed == null || !groupedByPlan) return [_estimateLinesTable()];
    final widgets = <pw.Widget>[];
    final primary = printed.lines.where((l) => !l.isAlternative).toList()
      ..sort(_byPhaseAndSequence);
    final alternatives = printed.lines.where((l) => l.isAlternative).toList()
      ..sort(_byPhaseAndSequence);
    final phaseIndexes = primary.map((l) => l.phaseIndex).toSet().toList()
      ..sort();
    for (final phaseIndex in phaseIndexes) {
      final phase = printed.phases
          .where((p) => p.index == phaseIndex)
          .firstOrNull;
      final name = phase?.name ?? 'Phase ${phaseIndex + 1}';
      final lines = primary.where((l) => l.phaseIndex == phaseIndex).toList();
      widgets.add(
        DocumentWidgets.section(theme, 'Phase ${phaseIndex + 1}: $name'),
      );
      if (phase?.note != null && phase!.note!.isNotEmpty) {
        widgets.add(pw.Text(phase.note!, style: theme.mutedStyle));
      }
      widgets.add(_planLinesTable(lines, gst: showsGst));
      widgets.add(
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Padding(
            padding: const pw.EdgeInsets.only(top: 2),
            child: pw.Text(
              'Phase subtotal: ${formatMoney(planSubtotal(lines))}',
              style: theme.boldStyle,
            ),
          ),
        ),
      );
    }
    if (alternatives.isNotEmpty) {
      final groups = <String, List<TreatmentPlanLine>>{};
      for (final line in alternatives) {
        groups
            .putIfAbsent(line.alternativeGroup ?? 'Alternative', () => [])
            .add(line);
      }
      widgets.add(DocumentWidgets.section(theme, 'Alternative options'));
      widgets.add(
        pw.Text(
          'Alternatives are offered in place of the corresponding planned '
          'procedure and are not included in the total below.',
          style: theme.mutedStyle,
        ),
      );
      for (final entry in groups.entries) {
        widgets.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4, bottom: 2),
            child: pw.Text(entry.key, style: theme.boldStyle),
          ),
        );
        widgets.add(_planLinesTable(entry.value, gst: alternativesShowGst));
      }
    }
    return widgets;
  }

  int _byPhaseAndSequence(TreatmentPlanLine a, TreatmentPlanLine b) {
    final phase = a.phaseIndex.compareTo(b.phaseIndex);
    return phase != 0 ? phase : a.sequence.compareTo(b.sequence);
  }

  /// Columns of a plan-grouped table; the GST column only when [gst]
  /// ([showsGst] for planned lines, [alternativesShowGst] for alternatives).
  List<DocColumn<TreatmentPlanLine>> planLineColumns({required bool gst}) => [
    DocColumn('Code', (l) => l.code),
    DocColumn(
      'Procedure',
      (l) => l.laymanName == l.name ? l.name : '${l.name}\n${l.laymanName}',
    ),
    DocColumn(
      'Tooth',
      (l) => _teethLabel(l.tooth, l.teeth, l.surfaces),
      align: ColumnAlign.center,
    ),
    DocColumn('Qty', (l) => '${l.quantity}', align: ColumnAlign.right),
    DocColumn(
      'Fee',
      (l) => l.unitFee.format(symbol: false),
      align: ColumnAlign.right,
    ),
    DocColumn(
      'Discount',
      (l) => l.discount.isZero ? '-' : l.discount.format(symbol: false),
      align: ColumnAlign.right,
    ),
    if (gst)
      DocColumn(
        'GST',
        (l) => l.gstClass == GstClass.exemptHealthcare ? 'Exempt' : 'Taxable',
        align: ColumnAlign.center,
      ),
    DocColumn(
      'Net',
      (l) => l.net.format(symbol: false),
      align: ColumnAlign.right,
    ),
  ];

  pw.Widget _planLinesTable(
    List<TreatmentPlanLine> lines, {
    required bool gst,
  }) => DocumentWidgets.columnsTable(
    theme,
    columns: planLineColumns(gst: gst),
    rows: lines,
    columnWidths: const {1: pw.FlexColumnWidth()},
  );

  String _teethLabel(ToothId? tooth, List<ToothId> teeth, SurfaceSet surfaces) {
    if (teeth.isNotEmpty) return formatTeeth(teeth, notation);
    return formatToothSurfaces(tooth, surfaces, notation);
  }

  /// Columns of the flat table of the estimate's own lines; the GST column
  /// only when [showsGst].
  List<DocColumn<(int, EstimateLine)>> get estimateLineColumns => [
    DocColumn('#', (r) => '${r.$1 + 1}', align: ColumnAlign.center),
    DocColumn('Description', (r) => r.$2.description),
    DocColumn(
      'Tooth',
      (r) => r.$2.tooth == null ? '-' : formatTooth(r.$2.tooth!, notation),
      align: ColumnAlign.center,
    ),
    DocColumn('Qty', (r) => '${r.$2.quantity}', align: ColumnAlign.right),
    DocColumn(
      'Fee',
      (r) => r.$2.unitFee.format(symbol: false),
      align: ColumnAlign.right,
    ),
    DocColumn(
      'Discount',
      (r) => r.$2.discount.isZero ? '-' : r.$2.discount.format(symbol: false),
      align: ColumnAlign.right,
    ),
    if (showsGst)
      DocColumn(
        'GST',
        (r) =>
            r.$2.gstClass == GstClass.exemptHealthcare &&
                r.$2.taxRatePercent == 0
            ? 'Exempt'
            : formatPercent(r.$2.taxRatePercent),
        align: ColumnAlign.center,
      ),
    DocColumn(
      'Total',
      (r) => r.$2.lineTotal.format(symbol: false),
      align: ColumnAlign.right,
    ),
  ];

  pw.Widget _estimateLinesTable() => DocumentWidgets.columnsTable(
    theme,
    columns: estimateLineColumns,
    rows: estimate.lines.indexed,
    columnWidths: const {1: pw.FlexColumnWidth()},
  );

  pw.Widget _totals() => DocumentWidgets.totals(
    theme,
    [
      MapEntry('Subtotal', formatMoney(estimate.subtotal)),
      if (!estimate.discountTotal.isZero)
        MapEntry('Discount', '- ${formatMoney(estimate.discountTotal)}'),
      if (!estimate.taxTotal.isZero)
        MapEntry('GST', formatMoney(estimate.taxTotal)),
      MapEntry('Estimated total', formatMoney(estimate.grandTotal)),
    ],
    emphasisLabels: const {'Estimated total'},
  );

  pw.Widget _acceptanceBlock() {
    final accepted =
        plan?.isAccepted ?? estimate.status == EstimateStatus.accepted;
    final signerLines = <String>[
      if (accepted && plan?.acceptedBySignerName != null)
        'Signed by ${plan!.acceptedBySignerName}',
      if (accepted && plan?.acceptedAt != null)
        'on ${formatDateTime(plan!.acceptedAt!)}',
      if (!accepted) 'Name, relationship and date',
    ];
    return pw.Column(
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
                theme.dentistNameLine(dentist!),
                theme.registrationLine(dentist!),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
