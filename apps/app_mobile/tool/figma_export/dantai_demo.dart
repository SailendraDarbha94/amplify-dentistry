/// The scripted dictation behind the dantAI screens of the board. The pages
/// show a session, so the export runs one: the microphone is a fake the
/// capture speaks into, and the backend answers from this script instead
/// of the speech and language services.
///
/// The first dictation starts from the Today page, so its page shows the
/// files offered for the name that was said. The demo patient has a history on file (an amoxicillin allergy among
/// it), so the review shows the cases worth designing for: a changed
/// answer, a new medicine, a drug held back by the allergy, a drug that
/// goes on to the prescription. The demo chart has 18 as missing, so of the
/// two findings dictated for the tooth chart one arrives ticked and the
/// other waits for the dentist.
library;

import 'package:ampdent_core/ampdent_core.dart' show Sex, SurfaceSet, ToothId;
import 'package:ampdent_dantai/ampdent_dantai.dart';

import '../../test/features/dantai/dantai_test_env.dart'
    show FakeBackend, FakeMicrophone;

export '../../test/features/dantai/dantai_test_env.dart' show sentence;

/// The fakes of one export run.
class DantaiDemo {
  /// Creates the fakes with the script loaded.
  DantaiDemo() {
    backend.heard.addAll(_heard);
    backend.drafts.addAll(_drafts);
  }

  /// The microphone the capture speaks into.
  final FakeMicrophone microphone = FakeMicrophone();

  /// The backend that answers from the script.
  final FakeBackend backend = FakeBackend();

  /// What the settings page shows for the add-on.
  static final DantaiStatus status = DantaiStatus.fromJson(const {
    'enabled': true,
    'month': '2026-10',
    'members': [
      {
        'memberId': 'member-1',
        'name': 'Dr. A. Rao',
        'sessions': 38,
        'speechSeconds': 2954,
        'drafts': 81,
      },
      {
        'memberId': 'member-2',
        'name': 'Dr. S. Iyer',
        'sessions': 12,
        'speechSeconds': 803,
        'drafts': 27,
      },
    ],
  });
}

/// What the dictations are heard as: one started from the Today page, with
/// the patient's name in front; then, in the patient's file, the visit and
/// the answers to the questions it left open.
const List<String> _heard = [
  'Anil Kumar, thirty six, male. Pain in the lower left back tooth since '
      'three days, worse at night.',
  'Pain in the lower left back tooth since three days, worse at night. '
      'Tender on percussion. Irreversible pulpitis. Plan root canal '
      'treatment. Review after one week. Amoxicillin 500 three times a day '
      'for five days and '
      'ibuprofen 400.',
  'Tooth 36. 37 has deep caries, mesial. 18 is missing. Amoxicillin one '
      'capsule. Ibuprofen one tablet twice a day for three days after food. '
      'HbA1c is 8.1 now, and he has started amlodipine 5.',
];

final List<DraftResult> _drafts = [
  // From the Today page: the name said is what the files are offered for.
  const DraftResult(
    draft: CaseDraft(
      note: {
        'chiefComplaint':
            'Pain in lower left back tooth for 3 days, worse at night',
      },
    ),
    spoken: SpokenIdentity(name: 'Anil Kumar', ageYears: 36, sex: Sex.male),
  ),
  // After the first dictation: the tooth and two doses are still open.
  const DraftResult(
    draft: CaseDraft(
      note: {
        'chiefComplaint':
            'Pain in lower left back tooth for 3 days, worse at night',
        'intraoralExamination': 'Tender on percussion',
        'provisionalDiagnosis': 'Irreversible pulpitis',
        'treatmentPlan': 'Root canal treatment',
        'followUp': 'Review after 1 week',
      },
      prescription: [
        DictatedRxLine(
          drug: 'Amoxicillin',
          strength: '500 mg',
          frequency: '1-1-1',
          durationDays: 5,
        ),
        DictatedRxLine(drug: 'Ibuprofen', strength: '400 mg'),
      ],
      nextVisit: _nextVisit,
    ),
    questions: [DraftQuestion(id: 'tooth', text: 'Which tooth is it?')],
  ),
  // After the answers: nothing open.
  DraftResult(
    draft: CaseDraft(
      note: const {
        'chiefComplaint': 'Pain in 36 for 3 days, worse at night',
        'intraoralExamination':
            '36 tender on percussion. 37 deep caries, mesial. 18 missing',
        'provisionalDiagnosis': 'Irreversible pulpitis 36',
        'treatmentPlan': 'Root canal treatment 36',
        'followUp': 'Review after 1 week',
      },
      history: const HistoryPatch(
        answers: [
          HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 8.1'),
        ],
        medications: ['Amlodipine 5 mg'],
      ),
      findings: [
        DictatedFinding(
          tooth: ToothId.parse('37'),
          kind: DictatedFindingKind.caries,
          said: 'deep caries',
          surfaces: SurfaceSet.parse('M'),
        ),
        DictatedFinding(
          tooth: ToothId.parse('18'),
          kind: DictatedFindingKind.missing,
          said: 'missing',
        ),
      ],
      prescription: const [
        DictatedRxLine(
          drug: 'Amoxicillin',
          strength: '500 mg',
          dose: '1 capsule',
          frequency: '1-1-1',
          durationDays: 5,
        ),
        DictatedRxLine(
          drug: 'Ibuprofen',
          strength: '400 mg',
          dose: '1 tablet',
          frequency: '1-0-1',
          durationDays: 3,
          instructions: 'after food',
        ),
      ],
      nextVisit: _nextVisit,
    ),
  ),
];

/// The next visit as dictated: the review page works out the day and, once
/// approved, the booking form opens with it.
const DictatedNextVisit _nextVisit = DictatedNextVisit(
  count: 1,
  unit: NextVisitUnit.weeks,
  said: 'review after one week',
);
