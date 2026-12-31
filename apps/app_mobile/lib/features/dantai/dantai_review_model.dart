import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/features/chart/chart_service.dart';
import 'package:ampdent_mobile/features/notes/note_editor_model.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:flutter/foundation.dart';

import 'chart_proposal.dart';
import 'history_changes.dart';

/// One dictated prescription line on the review page: the drug-list entry
/// it was matched to, the line that would open in the prescription, and
/// why it will not if it will not. Nothing here is saved; a prescription
/// is only ever issued from the prescription page.
@immutable
class RxProposal {
  /// Creates a proposal.
  const RxProposal({
    required this.dictated,
    this.line,
    this.fromDrugList = const [],
    this.blocked,
  });

  /// Works out the proposal for [dictated] against the clinic's [drugs]
  /// and the medical [history] as it will stand after approval.
  ///
  /// A line is carried into the prescription only when the drug is in the
  /// drug list, the dictated strength is the list's, and no recorded
  /// allergy matches it. Anything else the dentist adds by hand there, so
  /// an allergy can only be overridden through the prescription page's own
  /// dialog, with its reason.
  factory RxProposal.of(
    DictatedRxLine dictated, {
    required List<Drug> drugs,
    required MedicalHistory? history,
    required DateTime now,
  }) {
    final match = matchDictatedDrug(dictated, drugs);
    if (match == null) {
      return RxProposal(
        dictated: dictated,
        blocked: 'Not in the drug list. Add it in the prescription.',
      );
    }
    final drug = match.drug;
    if (match.strengthDiffers) {
      return RxProposal(
        dictated: dictated,
        blocked:
            'Dictated ${dictated.strength}; the drug list has '
            '${drug.genericName} ${drug.strength}. Add it in the prescription.',
      );
    }
    final allergies = matchingAllergies(history, drug);
    if (allergies.isNotEmpty) {
      return RxProposal(
        dictated: dictated,
        blocked:
            'Allergy on file: ${allergies.map((a) => a.substance).join(', ')}. '
            'Not carried over; add it in the prescription to override.',
      );
    }
    final defaults = RxLineDraft.fromDrug(drug, at: now);
    return RxProposal(
      dictated: dictated,
      line: defaults.copyWith(
        dose: dictated.dose,
        frequency: dictated.frequency,
        durationDays: dictated.durationDays,
        instructions: dictated.instructions,
      ),
      fromDrugList: dictated.missingParts,
    );
  }

  /// The line as dictated.
  final DictatedRxLine dictated;

  /// The prescription line, or null when it is not carried ([blocked]).
  final RxLineDraft? line;

  /// Parts the dentist did not say, filled from the drug list's defaults
  /// (`dose`, `frequency`, `days`). The review page marks them.
  final List<String> fromDrugList;

  /// Why the line is not carried into the prescription, or null.
  final String? blocked;

  /// Whether the line goes on to the prescription page.
  bool get carried => line != null;
}

/// What the dentist approved on the review page.
@immutable
class DantaiReview {
  /// Creates a review.
  const DantaiReview({
    this.note = const {},
    this.historyChanges = const [],
    this.prescription = const [],
    this.editedSections = const {},
    this.findings = const [],
    this.correctedTeeth = 0,
  });

  /// Text of the ticked case-sheet sections, as edited, by section key.
  final Map<String, String> note;

  /// Ticked medical-history changes.
  final List<HistoryChange> historyChanges;

  /// Ticked findings for the tooth chart, each on the tooth as the dentist
  /// left it.
  final List<DictatedFinding> findings;

  /// How many of [findings] had their tooth number corrected on the review
  /// page.
  final int correctedTeeth;

  /// Dictated prescription lines the dentist left ticked.
  final List<DictatedRxLine> prescription;

  /// Sections whose text the dentist changed on the review page.
  final Set<String> editedSections;

  /// Whether there is anything to save or carry.
  bool get isEmpty =>
      note.isEmpty &&
      historyChanges.isEmpty &&
      findings.isEmpty &&
      prescription.isEmpty;
}

/// What an approval wrote and what goes on to the prescription page.
@immutable
class DantaiApproval {
  /// Creates the result.
  const DantaiApproval({
    this.note,
    this.history,
    this.findings = const [],
    this.rxDraft,
    this.rxProposals = const [],
  });

  /// The saved note (unsigned, like any note until the dentist signs it).
  final ClinicalNote? note;

  /// The medical history snapshot appended, if any change was ticked.
  final MedicalHistory? history;

  /// The findings written to the tooth chart.
  final List<Finding> findings;

  /// Whether anything was written to the case file.
  bool get savedAnything =>
      note != null || history != null || findings.isNotEmpty;

  /// Lines to open in a new prescription, or null when none is carried.
  final RxDraft? rxDraft;

  /// Every ticked prescription line with its outcome.
  final List<RxProposal> rxProposals;

  /// Lines that were not carried into the prescription.
  List<RxProposal> get notCarried => [
    for (final p in rxProposals)
      if (!p.carried) p,
  ];
}

/// Usage of a dictation, for the audit entry.
typedef DantaiSessionUsage = ({String sessionId, Duration speech, int drafts});

/// Saves an approved review through the same repositories the forms use:
/// the medical history first (so the prescription is checked against it),
/// then the note, then the findings for the tooth chart, then an audit
/// entry saying the record was drafted from dictation and approved by the
/// actor. The prescription is not saved: its lines are handed on for the
/// dentist to issue.
class DantaiApprover {
  /// Creates the approver.
  const DantaiApprover({
    required this.clinical,
    required this.appointments,
    required this.patients,
    required this.chart,
    required this.audit,
    required this.ctx,
  });

  /// Notes and history.
  final ClinicalRepository clinical;

  /// Visits (a note belongs to one).
  final AppointmentRepository appointments;

  /// The patient, whose age the chart's defaults depend on.
  final PatientRepository patients;

  /// Tooth chart writes, the same ones the chart's finding tab makes.
  final ChartService chart;

  /// Audit log.
  final AuditRepository audit;

  /// Actor: the dentist approving.
  final ActorContext ctx;

  /// Saves [review] for [patientId]. Throws [ArgumentError] when it is
  /// empty. [patientCheck] names what the wrong-file check found to differ
  /// (`name`, `age`) when the dentist was asked and chose to save here; it
  /// goes into the audit entry, without the name that was said.
  Future<DantaiApproval> approve({
    required String patientId,
    required DantaiReview review,
    required List<Drug> drugs,
    required DantaiSessionUsage usage,
    required DateTime now,
    List<String> patientCheck = const [],
  }) async {
    if (review.isEmpty) throw ArgumentError('Nothing was approved');
    // Read before anything is written: the chart's defaults depend on the
    // patient's age.
    final patient = review.findings.isEmpty
        ? null
        : await patients.getById(patientId);
    if (review.findings.isNotEmpty && patient == null) {
      throw StateError('The patient is not on file');
    }
    final at = now.toUtc();
    final onFile = await clinical.latestMedicalHistory(patientId);

    MedicalHistory? history;
    if (review.historyChanges.isNotEmpty) {
      history = await clinical.recordMedicalHistory(
        ctx,
        applyHistoryChanges(onFile, review.historyChanges).toHistory(
          id: newId(),
          clinicId: ctx.clinicId,
          patientId: patientId,
          recordedBy: ctx.actorId,
          now: at,
        ),
      );
    }

    ClinicalNote? note;
    if (review.note.isNotEmpty) {
      note =
          await NoteSaver(
            clinical: clinical,
            appointments: appointments,
            ctx: ctx,
          ).save(
            patientId: patientId,
            draft: NoteDraft(sections: review.note),
            now: at,
          );
    }

    final findings = patient == null
        ? const <Finding>[]
        : await _markChart(patient, review.findings, visitId: note?.visitId);

    final proposals = [
      for (final line in review.prescription)
        RxProposal.of(line, drugs: drugs, history: history ?? onFile, now: at),
    ];
    final carried = [for (final p in proposals) ?p.line];

    final (entityType, entityId) = note != null
        ? ('ClinicalNote', note.id)
        : history != null
        ? ('MedicalHistory', history.id)
        : findings.isNotEmpty
        ? ('Finding', findings.first.id)
        : (null, null);
    if (entityType != null && entityId != null) {
      await audit.append(
        ctx,
        action: AuditAction.create,
        entityType: entityType,
        entityId: entityId,
        after: {
          'dantai': {
            'sessionId': usage.sessionId,
            'patientId': patientId,
            'noteSections': review.note.keys.toList(),
            'editedSections': review.editedSections.toList()..sort(),
            'historyChanges': [for (final c in review.historyChanges) c.id],
            'medicalHistoryId': history?.id,
            'findingIds': [for (final f in findings) f.id],
            'findingTeethCorrected': review.correctedTeeth,
            'prescriptionLinesCarried': carried.length,
            'prescriptionLinesNotCarried': proposals.length - carried.length,
            'speechSeconds': usage.speech.inSeconds,
            'drafts': usage.drafts,
            'patientCheckOverridden': patientCheck,
          },
        },
        reason: 'Drafted from dictation with dantAI; reviewed and approved',
        at: at,
      );
    }

    return DantaiApproval(
      note: note,
      history: history,
      findings: findings,
      rxProposals: proposals,
      rxDraft: carried.isEmpty
          ? null
          : RxDraft(
              diagnosis:
                  review.note['finalDiagnosis'] ??
                  review.note['provisionalDiagnosis'] ??
                  '',
              lines: carried,
            ),
    );
  }

  /// Writes the ticked [dictated] findings to the tooth chart, as the
  /// chart's finding tab would: the finding, and for a missing tooth its
  /// state as well.
  ///
  /// The chart's age defaults are seeded first. They are only written to a
  /// chart with no tooth state yet, so a "missing" recorded on a chart that
  /// was never opened would otherwise keep every other tooth from getting
  /// its default.
  Future<List<Finding>> _markChart(
    Patient patient,
    List<DictatedFinding> dictated, {
    required String? visitId,
  }) async {
    final patientId = patient.id;
    await chart.seedAgeDefaults(patient);
    final states = {...await chart.chart.currentStates(patientId)};
    final saved = <Finding>[];
    for (final finding in dictated) {
      final proposal = ChartProposal.of(
        finding,
        states: states,
        onChart: const [],
      );
      saved.add(
        await chart.addFinding(
          patientId: patientId,
          tooth: finding.tooth,
          surfaces: finding.surfaces,
          description: proposal.description,
          icd10Code: proposal.icd10Code,
          note: proposal.note,
          visitId: visitId,
        ),
      );
      if (proposal.setsMissing) {
        await chart.setToothState(
          patientId: patientId,
          tooth: finding.tooth,
          state: ToothState.missing,
          note: proposal.note,
        );
        states[finding.tooth] = ToothState.missing;
      }
    }
    return saved;
  }
}
