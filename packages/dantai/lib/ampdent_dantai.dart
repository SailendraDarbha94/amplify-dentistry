/// dantAI: the dentist dictates, the app shows a draft of the case file and
/// the questions still open, and nothing is saved until the dentist approves
/// it.
///
/// This package holds everything that needs no network and no Flutter: the
/// draft a dictation is turned into, the segmenter that cuts microphone
/// audio into clips at pauses, the questions the app itself insists on, the
/// match from a dictated drug to the clinic's drug list, and the
/// [DantaiBackend] interface. The app supplies the backend (two Supabase
/// Edge Functions) and the microphone.
///
/// dantAI structures what the dentist said. It never proposes a diagnosis,
/// a treatment or a drug.
library;

export 'src/case_draft.dart';
export 'src/dantai_backend.dart';
export 'src/dantai_status.dart';
export 'src/dictated_finding.dart';
export 'src/drug_matcher.dart';
export 'src/next_visit.dart';
export 'src/patient_check.dart';
export 'src/patient_match.dart';
export 'src/question_rules.dart';
export 'src/speech/utterance_segmenter.dart';
export 'src/speech/wav.dart';
