import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/prescriptions/prescription_providers.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'dantai_review_model.dart';
import 'dantai_review_next_visit.dart';
import 'dantai_review_sections.dart';
import 'dantai_session.dart';
import 'dantai_strings.dart';
import 'dantai_widgets.dart';
import 'history_changes.dart';
import 'patient_check_provider.dart';

/// The review page: the draft section by section, every part editable and
/// every part optional. Approving saves the ticked note sections and
/// medical-history changes through the usual repositories and hands the
/// ticked prescription lines to the prescription page. Until then nothing
/// of the dictation is in the case file.
class DantaiReviewPage extends ConsumerStatefulWidget {
  /// Creates the page for [patientId].
  const DantaiReviewPage({super.key, required this.patientId});

  /// The patient.
  final String patientId;

  @override
  ConsumerState<DantaiReviewPage> createState() => _DantaiReviewPageState();
}

class _DantaiReviewPageState extends ConsumerState<DantaiReviewPage> {
  CaseDraft _draft = const CaseDraft();
  final Map<String, TextEditingController> _text = {};
  final Set<String> _untickedSections = {};
  List<HistoryChange> _changes = const [];
  List<String> _warnings = const [];
  final Set<String> _tickedChanges = {};
  final Set<int> _untickedRx = {};
  MedicalHistory? _onFile;
  List<Drug> _drugs = const [];
  bool _loading = true;
  bool _saving = false;
  // The next visit the dentist dictated, and whether the booking form
  // opens for it after approval.
  NextVisitOffer? _visit;
  bool _bookVisit = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final draft = ref.read(dantaiSessionProvider(widget.patientId)).draft;
    final onFile = await ref
        .read(clinicalRepositoryProvider)
        .latestMedicalHistory(widget.patientId);
    final drugs = await ref.read(drugsProvider.future);
    if (!mounted) return;
    final changes = historyChanges(draft.history, onFile);
    setState(() {
      _draft = draft;
      _onFile = onFile;
      _drugs = drugs;
      for (final entry in draft.note.entries) {
        _text[entry.key] = TextEditingController(text: entry.value);
      }
      _changes = changes;
      _warnings = historyWarnings(draft.history, onFile);
      _visit = NextVisitOffer.of(
        draft.nextVisit,
        now: ref.read(clockProvider)(),
      );
      _tickedChanges.addAll([
        for (final c in changes)
          if (!c.removes) c.id,
      ]);
      _loading = false;
    });
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<HistoryChange> get _ticked => [
    for (final c in _changes)
      if (_tickedChanges.contains(c.id)) c,
  ];

  /// The history as it will stand after approval, for the prescription
  /// checks shown on this page.
  MedicalHistory? _historyAfter(DateTime now) => _ticked.isEmpty
      ? _onFile
      : applyHistoryChanges(_onFile, _ticked).preview(now);

  DantaiReview _review() {
    final note = <String, String>{};
    final edited = <String>{};
    for (final key in dictatedNoteSectionKeys) {
      final controller = _text[key];
      if (controller == null || _untickedSections.contains(key)) continue;
      final text = controller.text.trim();
      if (text.isEmpty) continue;
      note[key] = text;
      if (text != _draft.note[key]) edited.add(key);
    }
    return DantaiReview(
      note: note,
      historyChanges: _ticked,
      prescription: [
        for (var i = 0; i < _draft.prescription.length; i++)
          if (!_untickedRx.contains(i)) _draft.prescription[i],
      ],
      editedSections: edited,
    );
  }

  Future<void> _approve() async {
    if (_saving) return;
    final review = _review();
    final messenger = ScaffoldMessenger.of(context);
    if (review.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text(DantaiStrings.nothingToSave)),
      );
      return;
    }
    // The dictation names someone else: saving to this file needs a yes.
    final wrongFile = await ref.read(
      patientCheckProvider(widget.patientId).future,
    );
    if (!mounted) return;
    if (wrongFile != null) {
      final yes = await ConfirmSheet.show(
        context,
        title: DantaiStrings.patientCheckConfirmTitle(wrongFile.fileName),
        message: DantaiStrings.patientCheck(wrongFile),
        confirmLabel: DantaiStrings.patientCheckConfirm,
        cancelLabel: DantaiStrings.patientCheckCancel,
        icon: Icons.person_search_outlined,
      );
      if (!yes || !mounted) return;
    }
    setState(() => _saving = true);
    final session = ref.read(dantaiSessionProvider(widget.patientId).notifier);
    final state = ref.read(dantaiSessionProvider(widget.patientId));
    try {
      final approval =
          await DantaiApprover(
            clinical: ref.read(clinicalRepositoryProvider),
            appointments: ref.read(appointmentRepositoryProvider),
            audit: ref.read(auditRepositoryProvider),
            ctx: ref.read(actorContextProvider),
          ).approve(
            patientId: widget.patientId,
            review: review,
            drugs: _drugs,
            usage: (
              sessionId: session.sessionId,
              speech: state.speech,
              drafts: state.drafts,
            ),
            patientCheck: wrongFile?.partNames ?? const [],
            now: ref.read(clockProvider)(),
          );
      await session.discard();
      if (!mounted) return;
      if (approval.note != null || approval.history != null) {
        messenger.showSnackBar(
          const SnackBar(content: Text(DantaiStrings.saved)),
        );
      }
      final rx = approval.rxDraft;
      final booking = _bookVisit ? _visit?.location(widget.patientId) : null;
      final prescribe = '/patients/${widget.patientId}/prescriptions/new';
      if (rx != null && booking != null) {
        // The prescription first; the booking form waits behind it.
        await openOver(
          GoRouter.of(context),
          under: booking,
          over: prescribe,
          extra: rx,
        );
      } else if (rx != null) {
        context.pushReplacement(prescribe, extra: rx);
      } else if (booking != null) {
        context.pushReplacement(booking);
      } else if (context.canPop()) {
        context.pop();
      } else {
        context.pushReplacement('/patients/${widget.patientId}');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return LoadingScaffold(
        appBar: AppBar(title: const Text(DantaiStrings.reviewTitle)),
      );
    }
    final now = ref.watch(clockProvider)();
    final history = _historyAfter(now);
    final proposals = [
      for (final line in _draft.prescription)
        RxProposal.of(line, drugs: _drugs, history: history, now: now),
    ];
    final carries = [
      for (var i = 0; i < proposals.length; i++)
        if (proposals[i].carried && !_untickedRx.contains(i)) i,
    ].isNotEmpty;
    final transcript = ref
        .watch(dantaiSessionProvider(widget.patientId))
        .transcriptText;
    final wrongFile = ref.watch(patientCheckProvider(widget.patientId)).value;
    return Scaffold(
      appBar: AppBar(
        title: const Text(DantaiStrings.reviewTitle),
        actions: [
          IconButton(
            key: const ValueKey('dantai-dictate-more'),
            tooltip: 'Dictate more',
            icon: const Icon(Icons.mic_none),
            onPressed: _saving
                ? null
                : () => context.pushReplacement(
                    '/patients/${widget.patientId}/dantai',
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          if (wrongFile != null) PatientCheckCard(mismatch: wrongFile),
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.md),
            child: Text(DantaiStrings.reviewHint),
          ),
          if (_text.isNotEmpty)
            SectionCard(
              title: DantaiStrings.noteSection,
              child: Column(
                children: [
                  for (final key in dictatedNoteSectionKeys)
                    if (_text[key] != null)
                      NoteSectionField(
                        sectionKey: key,
                        title: caseSheetSectionByKey(key)?.title ?? key,
                        controller: _text[key]!,
                        included: !_untickedSections.contains(key),
                        onIncluded: (v) => setState(
                          () => v
                              ? _untickedSections.remove(key)
                              : _untickedSections.add(key),
                        ),
                      ),
                ],
              ),
            ),
          if (_text.isNotEmpty) const SizedBox(height: AppSpacing.md),
          if (_changes.isNotEmpty || _warnings.isNotEmpty)
            SectionCard(
              title: DantaiStrings.historySection,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final w in _warnings) NoticeCard(text: w),
                  for (final c in _changes)
                    HistoryChangeTile(
                      change: c,
                      included: _tickedChanges.contains(c.id),
                      onChanged: (v) => setState(
                        () => v
                            ? _tickedChanges.add(c.id)
                            : _tickedChanges.remove(c.id),
                      ),
                    ),
                ],
              ),
            ),
          if (_changes.isNotEmpty || _warnings.isNotEmpty)
            const SizedBox(height: AppSpacing.md),
          // Under the note, whose last section is the follow-up it was said in.
          if (_visit != null) ...[
            NextVisitCard(
              offer: _visit!,
              included: _bookVisit,
              afterPrescription: carries,
              onChanged: (v) => setState(() => _bookVisit = v),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (proposals.isNotEmpty)
            SectionCard(
              title: DantaiStrings.rxSection,
              subtitle: DantaiStrings.rxHint,
              child: Column(
                children: [
                  for (var i = 0; i < proposals.length; i++)
                    RxProposalTile(
                      index: i,
                      proposal: proposals[i],
                      included: !_untickedRx.contains(i),
                      onChanged: (v) => setState(
                        () => v ? _untickedRx.remove(i) : _untickedRx.add(i),
                      ),
                    ),
                ],
              ),
            ),
          if (transcript.isNotEmpty)
            ExpansionTile(
              key: const ValueKey('dantai-review-transcript'),
              tilePadding: EdgeInsets.zero,
              title: const Text(DantaiStrings.heardTitle),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: Text(transcript),
                  ),
                ),
              ],
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: AppSpacing.screenPadding,
        child: BigActionButton(
          key: const ValueKey('dantai-approve'),
          label: carries
              ? DantaiStrings.approveThenRx
              : _visit != null && _bookVisit
              ? DantaiStrings.approveThenBook
              : DantaiStrings.approve,
          icon: Icons.check,
          loading: _saving,
          onPressed: _saving ? null : _approve,
        ),
      ),
    );
  }
}
