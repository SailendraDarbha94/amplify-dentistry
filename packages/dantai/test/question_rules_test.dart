import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:test/test.dart';

const _rxLine = DictatedRxLine(
  drug: 'Ibuprofen',
  dose: '1 tablet',
  frequency: '1-0-1',
  durationDays: 3,
);

List<String> _ids(List<DraftQuestion> questions) => [
  for (final q in questions) q.id,
];

void main() {
  test('a draft without a chief complaint asks for one', () {
    final questions = requiredQuestions(
      draft: const CaseDraft(),
      context: const PatientContext(),
    );
    expect(_ids(questions), [QuestionIds.chiefComplaint]);
    expect(
      requiredQuestions(
        draft: const CaseDraft(note: {'chiefComplaint': 'Pain'}),
        context: const PatientContext(),
      ),
      isEmpty,
    );
  });

  test('drugs with nothing known about allergies ask about allergies', () {
    const draft = CaseDraft(
      note: {'chiefComplaint': 'Pain'},
      prescription: [_rxLine],
    );
    expect(
      _ids(requiredQuestions(draft: draft, context: const PatientContext())),
      [QuestionIds.allergies],
    );
    // A history on file answers it, with or without allergies in it.
    expect(
      requiredQuestions(
        draft: draft,
        context: const PatientContext(historyOnFile: true),
      ),
      isEmpty,
    );
    // So does the dictation.
    expect(
      requiredQuestions(
        draft: const CaseDraft(
          note: {'chiefComplaint': 'Pain'},
          history: HistoryPatch(noKnownAllergies: true),
          prescription: [_rxLine],
        ),
        context: const PatientContext(),
      ),
      isEmpty,
    );
    expect(
      requiredQuestions(
        draft: const CaseDraft(
          note: {'chiefComplaint': 'Pain'},
          history: HistoryPatch(
            allergies: [DictatedAllergy(substance: 'Sulfa')],
          ),
          prescription: [_rxLine],
        ),
        context: const PatientContext(),
      ),
      isEmpty,
    );
  });

  test('no drugs, no allergy or pregnancy question', () {
    expect(
      requiredQuestions(
        draft: const CaseDraft(note: {'chiefComplaint': 'Pain'}),
        context: const PatientContext(ageYears: 30, sex: Sex.female),
      ),
      isEmpty,
    );
  });

  test('pregnancy is asked before drugs for a woman of 15 to 50', () {
    const draft = CaseDraft(
      note: {'chiefComplaint': 'Pain'},
      history: HistoryPatch(noKnownAllergies: true),
      prescription: [_rxLine],
    );
    List<String> ask(PatientContext context) =>
        _ids(requiredQuestions(draft: draft, context: context));
    expect(ask(const PatientContext(ageYears: 30, sex: Sex.female)), [
      QuestionIds.pregnancy,
    ]);
    expect(ask(const PatientContext(ageYears: 15, sex: Sex.female)), [
      QuestionIds.pregnancy,
    ]);
    expect(ask(const PatientContext(ageYears: 14, sex: Sex.female)), isEmpty);
    expect(ask(const PatientContext(ageYears: 51, sex: Sex.female)), isEmpty);
    expect(ask(const PatientContext(ageYears: 30, sex: Sex.male)), isEmpty);
    expect(ask(const PatientContext(sex: Sex.female)), isEmpty);
    expect(
      ask(
        const PatientContext(
          ageYears: 30,
          sex: Sex.female,
          historyOnFile: true,
        ),
      ),
      isEmpty,
    );
    expect(
      requiredQuestions(
        draft: const CaseDraft(
          note: {'chiefComplaint': 'Pain'},
          history: HistoryPatch(
            noKnownAllergies: true,
            answers: [HistoryAnswer(key: 'pregnancy', yes: false)],
          ),
          prescription: [_rxLine],
        ),
        context: const PatientContext(ageYears: 30, sex: Sex.female),
      ),
      isEmpty,
    );
  });

  test('a drug without dose, frequency or days is asked about by name', () {
    final questions = requiredQuestions(
      draft: const CaseDraft(
        note: {'chiefComplaint': 'Pain'},
        prescription: [
          DictatedRxLine(drug: 'Amoxicillin', strength: '500 mg'),
          DictatedRxLine(drug: 'Ibuprofen', dose: '1 tablet', frequency: 'SOS'),
          _rxLine,
        ],
      ),
      context: const PatientContext(historyOnFile: true),
    );
    expect(_ids(questions), ['rx:amoxicillin', 'rx:ibuprofen']);
    expect(questions[0].text, 'Amoxicillin: dose, frequency and days?');
    expect(questions[1].text, 'Ibuprofen: days?');
  });

  test('skipped questions are not asked again', () {
    expect(
      requiredQuestions(
        draft: const CaseDraft(prescription: [_rxLine]),
        context: const PatientContext(),
        skipped: {QuestionIds.chiefComplaint, QuestionIds.allergies},
      ),
      isEmpty,
    );
  });

  test('open questions: the app\'s first, no repeats, at most four', () {
    const own = [
      DraftQuestion(id: 'chiefComplaint', text: 'What is the chief complaint?'),
      DraftQuestion(id: 'allergies', text: 'Any drug allergies?'),
    ];
    const server = [
      DraftQuestion(id: 'allergies', text: 'Does the patient have allergies?'),
      DraftQuestion(id: 'tooth', text: 'Which tooth?'),
      DraftQuestion(id: 'duration', text: 'Since when?'),
      DraftQuestion(id: 'diagnosis', text: 'What is the diagnosis?'),
    ];
    final open = openQuestions(own: own, fromServer: server);
    expect(_ids(open), ['chiefComplaint', 'allergies', 'tooth', 'duration']);
    expect(open[1].text, 'Any drug allergies?');
    expect(
      _ids(openQuestions(own: own, fromServer: server, skipped: {'tooth'})),
      ['chiefComplaint', 'allergies', 'duration', 'diagnosis'],
    );
    expect(openQuestions(own: const [], fromServer: const []), isEmpty);
  });
}
