/// User-facing strings of dantAI, kept in one English table like
/// `MobileStrings` so a translation hook can replace it. The wording never
/// says the assistant decides or detects anything: it writes down what the
/// dentist dictated.
library;

import 'package:ampdent_core/ampdent_core.dart' show ToothState;
import 'package:ampdent_dantai/ampdent_dantai.dart';

import 'chart_proposal.dart';

/// dantAI strings.
abstract final class DantaiStrings {
  /// Feature name, on the button and the page title.
  static const String name = 'dantAI';

  /// Under the name on an empty session.
  static const String intro =
      'Tap the microphone and dictate the visit: complaint, history, '
      'findings, diagnosis, plan and prescription. dantAI writes a draft '
      'from your dictation. Nothing is saved until you approve it.';

  /// Under the name on an empty session started from the home screen.
  static const String introHome =
      'Tap the microphone, say the patient\'s name and dictate the visit. '
      'You then choose the patient\'s file, and nothing is saved until you '
      'approve the draft.';

  /// Heading of the card that asks for the file.
  static const String pickTitle = 'Whose file is this?';

  /// Under [pickTitle]: what was said and what was found for it.
  static String pickSummary(
    SpokenIdentity spoken, {
    required int matches,
    required bool similarOnly,
  }) {
    final name = spoken.name;
    if (name == null) {
      return 'No patient name was heard. Say the name, or find the patient.';
    }
    final said = 'You said "${spoken.label}".';
    if (matches == 0) {
      return '$said No patient of that name is on file. Find the patient, '
          'or add them as a new patient.';
    }
    if (similarOnly) {
      return '$said No patient of that name is on file. Similar names:';
    }
    return '$said Tap the patient.';
  }

  /// Under the matches when more fit than are listed.
  static String pickMore(int count) =>
      '$count more with this name. Find the patient to see them.';

  /// Opens the patient search.
  static const String pickSearch = 'Find the patient';

  /// Opens the new-patient form, filled in from what was said.
  static const String pickNew = 'New patient';

  /// Asked when the chosen patient already has an unsaved dictation.
  static String replaceTitle(String patientName) =>
      'Replace the dictation for $patientName?';

  /// Under [replaceTitle].
  static const String replaceBody =
      'This patient has a dictation that was not approved yet. It will be '
      'thrown away and this one takes its place.';

  /// Confirms [replaceTitle].
  static const String replaceConfirm = 'Replace it';

  /// Declines [replaceTitle].
  static const String replaceCancel = 'Keep it';

  /// Microphone button states.
  static const String tapToDictate = 'Tap to dictate';

  /// While the microphone is on.
  static const String listening = 'Listening. Tap when done';

  /// While clips are transcribed and the draft is written.
  static const String writingDraft = 'Writing the draft';

  /// Heading over the open questions.
  static const String questionsTitle = 'Still needed';

  /// Under the questions heading.
  static const String questionsHint = 'Tap the microphone and answer aloud.';

  /// Button that dismisses one question.
  static const String skip = 'Skip';

  /// Heading over the transcript.
  static const String heardTitle = 'What dantAI heard';

  /// Heading over the draft summary.
  static const String draftTitle = 'Draft from your dictation';

  /// Button to the review page.
  static const String reviewDraft = 'Review draft';

  /// App bar action that throws the dictation away.
  static const String discard = 'Discard dictation';

  /// Confirmation body for [discard].
  static const String discardBody =
      'The dictation and its draft are removed from this phone. Nothing '
      'was saved to the case file.';

  /// Above a dictation that was read back after the app had closed;
  /// [when] is when speech was last added to it.
  static String restored(String when) =>
      'This dictation from $when was kept when the app closed. Nothing is '
      'saved to the case file until you approve it.';

  /// Shown when the app closed with speech not yet turned into text: the
  /// audio is not kept, so that part is gone.
  static String lostSpeech(Duration unsent) {
    final seconds = unsent.inSeconds < 1 ? 1 : unsent.inSeconds;
    final length = seconds < 90
        ? count(seconds, 'second', 'seconds')
        : count((seconds / 60).round(), 'minute', 'minutes');
    return 'The app closed before the last part of this dictation, about '
        '$length, was turned into text. That part is lost. Dictate it again.';
  }

  /// Heading over the dictations still waiting on this phone.
  static const String keptTitle = 'Waiting for your approval';

  /// Under [keptTitle].
  static const String keptHint =
      'Kept on this phone, not in the case file yet. Tap one to review it.';

  /// Under a patient's name in that list.
  static String keptWhen(String when) => 'Dictated $when';

  /// Shown when the microphone heard no speech.
  static const String nothingHeard =
      'Nothing was heard. Hold the phone closer and try again.';

  /// Shown when microphone access is refused.
  static const String micDenied =
      'dantAI needs the microphone. Allow it for this app in the phone '
      'settings, then try again.';

  /// Shown when the dictation has reached its length limit.
  static const String dictationFull =
      'This dictation is full. Review the draft, or discard it to start '
      'again.';

  /// Review page title.
  static const String reviewTitle = 'Review draft';

  /// The dictation names someone other than the patient whose file is
  /// open: what was said against what the file says.
  static String patientCheck(PatientMismatch m) =>
      'Check the patient. You said "${m.spoken.label}". '
      'This file is ${m.fileLabel}.';

  /// Under [patientCheck].
  static const String patientCheckHint =
      'If this is the wrong file, go back and open the right patient. '
      'Nothing is saved until you approve.';

  /// Asked on approval while the dictation names someone else.
  static String patientCheckConfirmTitle(String fileName) =>
      'Save to $fileName?';

  /// Continues past the question.
  static const String patientCheckConfirm = 'Save to this file';

  /// Declines it.
  static const String patientCheckCancel = 'Not this patient';

  /// Under the review title.
  static const String reviewHint =
      'Drafted from your dictation. Edit anything, untick what you do not '
      'want, then approve.';

  /// Under a section the dentist corrected, when a later dictation made
  /// dantAI write that section differently: the correction stays in the
  /// field and the new text is offered.
  static const String newerDraft =
      'Your correction is kept. From your latest dictation:';

  /// Puts the new text in the field.
  static const String useNewer = 'Use this';

  /// Keeps the correction and stops offering the new text.
  static const String keepMine = 'Keep mine';

  /// Section headings on the review page.
  static const String noteSection = 'Clinical note';

  /// Medical history section heading.
  static const String historySection = 'Medical history';

  /// Tooth chart section heading.
  static const String chartSection = 'Tooth chart';

  /// Under the tooth chart heading.
  static const String chartHint =
      'Findings you dictated for a tooth. Ticked ones are marked on the '
      'tooth chart when you approve.';

  /// A finding's row: the tooth in the clinic's notation, then the finding.
  static String chartFinding(String tooth, String finding, String? surfaces) =>
      surfaces == null
      ? 'Tooth $tooth: $finding'
      : 'Tooth $tooth: $finding ($surfaces)';

  /// Under a finding: the dentist's own words for it.
  static String youSaid(String words) => 'You said "$words".';

  /// Why a finding arrives unticked: what the chart says about the tooth.
  static String chartCaution(ChartProposal proposal) {
    final again = proposal.dictated.kind == DictatedFindingKind.missing;
    return switch (proposal.caution) {
      null => '',
      ChartCaution.toothAbsent =>
        'The chart ${again ? 'already has' : 'has'} this tooth as '
            '${_absent(proposal.state)}. $_tickAnyway',
      ChartCaution.toothUnerupted =>
        'The chart has this tooth as not erupted. $_tickAnyway',
      ChartCaution.implant => 'The chart has an implant here. $_tickAnyway',
      ChartCaution.alreadyOnChart =>
        'The chart already has this on the tooth. Tick to add it again.',
    };
  }

  static const String _tickAnyway = 'Tick to add it anyway.';

  static String _absent(ToothState? state) => switch (state) {
    ToothState.extracted => 'extracted',
    ToothState.exfoliated => 'shed',
    _ => 'missing',
  };

  /// Button on a finding that corrects its tooth number.
  static const String changeTooth = 'Change the tooth';

  /// Title of the prompt for the corrected number.
  static const String changeToothTitle = 'Which tooth is it?';

  /// Label of its field.
  static const String toothNumber = 'Tooth number';

  /// On a finding whose tooth was corrected: the tooth as dictated.
  static String toothCorrected(String from) => 'Changed from tooth $from.';

  /// The same while the note still names the old tooth, which it writes in
  /// FDI ([fdi]) whatever the clinic's notation.
  static String toothCorrectedNote(String from, String fdi, String sections) =>
      'Changed from tooth $from on the chart only. The note still says $fdi '
      '($sections). Change it there if it means this tooth.';

  /// Asked on approval while the note still names a corrected tooth.
  static String noteTeethTitle(List<String> fdi) =>
      'The note still says ${fdi.join(' and ')}';

  /// Under that question: which sections, and what saving does.
  static String noteTeeth(String sections) =>
      'You changed that tooth number on the chart, but not in the note '
      '($sections). The note is saved exactly as it reads.';

  /// Goes back to the note.
  static const String noteTeethCheck = 'Check the note';

  /// Saves the note as it reads.
  static const String noteTeethSave = 'Save as it is';

  /// Shown when what was typed is not a tooth in the clinic's notation.
  static String notATooth(String typed) =>
      '"$typed" is not a tooth number. The tooth was not changed.';

  /// Prescription section heading.
  static const String rxSection = 'Prescription';

  /// Under the prescription heading.
  static const String rxHint =
      'Not saved here. Approved lines open in a new prescription for you '
      'to check and issue.';

  /// Next visit section heading.
  static const String nextVisitSection = 'Next visit';

  /// Under the next visit heading.
  static const String nextVisitHint =
      'Not booked here. After you approve, the booking form opens with '
      'this day for you to check and book.';

  /// Under the next visit heading when the prescription page opens first.
  static const String nextVisitHintAfterRx =
      'Not booked here. After you approve, the prescription opens first. '
      'Go back from it and the booking form is there with this day.';

  /// Under the day: the dentist's own words for when.
  static String nextVisitSaid(String words) => 'You said "$words".';

  /// Under the day: what the visit is for, when the dentist said it.
  static String nextVisitReason(String reason) => 'For: $reason';

  /// Approve button when only the booking form follows.
  static const String approveThenBook = 'Approve, then booking';

  /// Approve button without prescription lines.
  static const String approve = 'Approve and save';

  /// Approve button when lines go on to a prescription.
  static const String approveThenRx = 'Approve, then prescription';

  /// Snackbar after approval.
  static const String saved = 'Saved to the case file';

  /// Shown when nothing is ticked.
  static const String nothingToSave = 'Nothing is ticked to save.';

  /// Settings entry subtitle and page text.
  static const String addOn = 'Add-on, charged by use';

  /// Settings page: what the add-on is.
  static const String aboutAddOn =
      'dantAI turns your dictation into a draft of the case file. It is an '
      'add-on charged by use: each dictation is metered by the speech sent '
      'for recognition and the drafts written.';

  /// Settings page: where data goes.
  static const String aboutData =
      'Your speech goes to a speech recognition service and its text to a '
      'language model, through the clinic account. The app adds no patient '
      'name, phone number or address; what you say aloud is sent as you '
      'say it. Our server keeps neither the audio nor the text. The draft '
      'stays on this phone until you approve or discard it; one left '
      'unapproved is removed after 7 days. The audio is never stored.';

  /// Status line when the add-on is on.
  static const String switchedOn = 'Switched on';

  /// Status line when it is off.
  static const String switchedOff = 'Not switched on';

  /// How to get it switched on.
  static const String askToSwitchOn =
      'Ask your Amplify Dentistry contact to switch dantAI on for the clinic.';

  /// Why dantAI cannot start on this phone right now.
  static const String needsAccount =
      'dantAI needs the clinic account. Sign in and link this phone to the '
      'clinic under Settings, Account & sync.';

  /// Message for a failed request.
  static String failure(DantaiFailure kind) => switch (kind) {
    DantaiFailure.notEnabled =>
      'dantAI is not switched on for this clinic. $askToSwitchOn',
    DantaiFailure.notAllowed =>
      "dantAI is for the clinic's dentists. Sign in with a dentist's "
          'account of this clinic.',
    DantaiFailure.offline =>
      'No connection. Your dictation is kept on this phone; try again '
          'when you are online.',
    DantaiFailure.busy =>
      'The service is busy. Your dictation is kept; try again in a moment.',
    DantaiFailure.rejected =>
      'That could not be processed. Try dictating it again.',
    DantaiFailure.failed =>
      'Something went wrong. Your dictation is kept; try again.',
  };

  /// `3 sections`.
  static String count(int n, String one, String many) =>
      n == 1 ? '1 $one' : '$n $many';
}
