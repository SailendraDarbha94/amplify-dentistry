/// User-facing strings of dantAI, kept in one English table like
/// `MobileStrings` so a translation hook can replace it. The wording never
/// says the assistant decides or detects anything: it writes down what the
/// dentist dictated.
library;

import 'package:ampdent_dantai/ampdent_dantai.dart';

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

  /// Section headings on the review page.
  static const String noteSection = 'Clinical note';

  /// Medical history section heading.
  static const String historySection = 'Medical history';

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
      'stays on this phone until you approve it.';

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
