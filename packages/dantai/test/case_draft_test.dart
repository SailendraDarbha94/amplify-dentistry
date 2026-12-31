import 'dart:convert';
import 'dart:io';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:test/test.dart';

void main() {
  group('keys', () {
    test('note sections are case-sheet sections, in case-sheet order', () {
      final all = [for (final s in caseSheetSections) s.key];
      expect(all, containsAll(dictatedNoteSectionKeys));
      final positions = [
        for (final k in dictatedNoteSectionKeys) all.indexOf(k),
      ];
      expect(positions, orderedEquals([...positions]..sort()));
    });

    test('history keys are medical-history questions, without allergies', () {
      expect(medicalHistoryFieldKeys, containsAll(dictatedHistoryKeys));
      expect(dictatedHistoryKeys, isNot(contains('allergies')));
      expect(
        medicalHistoryFieldKeys.toSet().difference(dictatedHistoryKeys.toSet()),
        {'allergies'},
      );
    });

    test('the Edge Functions use the same keys and limits', () {
      // The server's copy of the contract; the Dart constants are the source.
      final file = File(
        '../../supabase/functions/_shared/dantai_contract.json',
      );
      final contract =
          jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      expect(contract['noteSectionKeys'], dictatedNoteSectionKeys);
      expect(contract['historyKeys'], dictatedHistoryKeys);
      expect(contract['requiredQuestionIds'], [
        QuestionIds.chiefComplaint,
        QuestionIds.allergies,
        QuestionIds.pregnancy,
      ]);
      expect(contract['spokenKeys'], spokenIdentityKeys);
      expect(contract['findingKinds'], dictatedFindingKinds);
      expect(contract['findingSurfaces'], dictatedSurfaces.keys.toList());
      expect(contract['maxFindings'], maxDictatedFindings);
      expect(contract['maxTranscriptLength'], DraftRequest.maxTranscriptLength);
      expect(contract['maxClipSeconds'], SpeechClip.maxClipDuration.inSeconds);
    });
  });

  group('CaseDraft.fromJson', () {
    test('keeps what was dictated and round-trips', () {
      final json = {
        'note': {
          'chiefComplaint': ' Pain in lower left back tooth for 3 days ',
          'provisionalDiagnosis': 'Irreversible pulpitis 36',
          'followUp': null,
        },
        'history': {
          'answers': [
            {'key': 'diabetes', 'yes': true, 'detail': 'HbA1c 7.2'},
            {'key': 'hypertension', 'yes': false, 'detail': null},
          ],
          'allergies': [
            {'substance': 'Penicillin', 'reaction': 'rash'},
          ],
          'noKnownAllergies': false,
          'medications': ['Metformin 500 mg'],
        },
        'prescription': [
          {
            'drug': 'Ibuprofen',
            'strength': '400 mg',
            'form': 'tablet',
            'dose': '1 tablet',
            'frequency': '1-0-1',
            'durationDays': 3,
            'instructions': 'after food',
          },
        ],
      };
      final draft = CaseDraft.fromJson(json);
      expect(draft.note, {
        'chiefComplaint': 'Pain in lower left back tooth for 3 days',
        'provisionalDiagnosis': 'Irreversible pulpitis 36',
      });
      expect(draft.history.answerTo('diabetes')!.detail, 'HbA1c 7.2');
      expect(draft.history.answerTo('hypertension')!.yes, isFalse);
      expect(draft.history.answerTo('asthma'), isNull);
      expect(draft.history.allergies.single.substance, 'Penicillin');
      expect(draft.history.medications, ['Metformin 500 mg']);
      expect(draft.prescription.single.missingParts, isEmpty);
      expect(draft.isEmpty, isFalse);

      final again = CaseDraft.fromJson(
        jsonDecode(jsonEncode(draft.toJson())) as Map<String, Object?>,
      );
      expect(again.toJson(), draft.toJson());
    });

    test('drops what this build does not understand', () {
      final draft = CaseDraft.fromJson({
        'note': {'chiefComplaint': '   ', 'madeUpSection': 'x', 'advice': 7},
        'history': {
          'answers': [
            {'key': 'allergies', 'yes': true},
            {'key': 'unknown', 'yes': true},
            {'key': 'asthma', 'yes': 'maybe'},
            {'key': 'asthma', 'yes': false},
            {'key': 'asthma', 'yes': true, 'detail': 'uses an inhaler'},
            'not a map',
          ],
          'allergies': [
            {'substance': '  '},
            {'reaction': 'rash'},
          ],
          'medications': ['', 5, ' Aspirin 75 mg '],
        },
        'prescription': [
          {'drug': ''},
          {'strength': '500 mg'},
          {'drug': 'Amoxicillin', 'durationDays': 400},
          {'drug': 'Paracetamol', 'durationDays': 0},
          {'drug': 'Metronidazole', 'durationDays': '5'},
        ],
      });
      expect(draft.note, isEmpty);
      // The last answer to a question wins.
      expect(draft.history.answers, hasLength(1));
      expect(draft.history.answerTo('asthma')!.yes, isTrue);
      expect(draft.history.allergies, isEmpty);
      expect(draft.history.medications, ['Aspirin 75 mg']);
      expect(
        [for (final l in draft.prescription) l.drug],
        ['Amoxicillin', 'Paracetamol', 'Metronidazole'],
      );
      expect(draft.prescription.every((l) => l.durationDays == null), isTrue);
      expect(draft.prescription.first.missingParts, [
        'dose',
        'frequency',
        'days',
      ]);
    });

    test('"no allergies" does not stand beside a named allergy', () {
      final patch = HistoryPatch.fromJson({
        'allergies': [
          {'substance': 'Sulfa'},
        ],
        'noKnownAllergies': true,
      });
      expect(patch.noKnownAllergies, isFalse);
      expect(patch.allergies, hasLength(1));
    });

    test('an empty or malformed body is an empty draft', () {
      expect(CaseDraft.fromJson(const {}).isEmpty, isTrue);
      expect(
        CaseDraft.fromJson(const {
          'note': 'text',
          'history': [],
          'prescription': {},
        }).isEmpty,
        isTrue,
      );
      expect(const HistoryPatch(noKnownAllergies: true).isEmpty, isFalse);
    });
  });

  group('DraftResult.fromJson', () {
    test('reads the draft and well-formed questions', () {
      final result = DraftResult.fromJson({
        'draft': {
          'note': {'chiefComplaint': 'Swelling'},
        },
        'questions': [
          {'id': 'tooth', 'text': 'Which tooth?'},
          {'id': '', 'text': 'no id'},
          {'id': 'x'},
          'nope',
        ],
      });
      expect(result.draft.note['chiefComplaint'], 'Swelling');
      expect(result.questions.single.id, 'tooth');
      expect(DraftResult.fromJson(const {}).draft.isEmpty, isTrue);
    });
  });

  test('the request carries no patient identity', () {
    const request = DraftRequest(
      clinicId: 'clinic',
      sessionId: 'session',
      transcript: 'pain in 36',
      context: PatientContext(
        ageYears: 42,
        historyOnFile: true,
        conditions: ['diabetes'],
        allergies: ['Penicillin'],
      ),
      skippedQuestionIds: ['tooth'],
      drugNames: ['Amoxicillin'],
    );
    final json = request.toJson();
    expect(json.keys, {
      'clinicId',
      'sessionId',
      'transcript',
      'context',
      'skippedQuestionIds',
      'drugNames',
    });
    expect((json['context']! as Map).keys, {
      'ageYears',
      'sex',
      'historyOnFile',
      'conditions',
      'allergies',
      'medications',
    });
    expect(const PatientContext(ageYears: 17).isMinor, isTrue);
    expect(const PatientContext(ageYears: 18).isMinor, isFalse);
    expect(const PatientContext().isMinor, isFalse);
  });

  test('DantaiStatus sums usage', () {
    final status = DantaiStatus.fromJson({
      'enabled': true,
      'month': '2026-11',
      'members': [
        {
          'memberId': 'm1',
          'name': 'Dr. A',
          'sessions': 4,
          'speechSeconds': 310,
          'drafts': 9,
          'inputTokens': 21000,
          'outputTokens': 6400,
        },
        {'memberId': 'm2', 'name': 'Dr. B', 'sessions': 1, 'speechSeconds': 45},
        'junk',
      ],
    });
    expect(status.enabled, isTrue);
    expect(status.members, hasLength(2));
    expect(status.sessions, 5);
    expect(status.speechSeconds, 355);
    expect(status.drafts, 9);
    expect(DantaiStatus.fromJson(const {}).enabled, isFalse);
    expect(DantaiStatus.off.members, isEmpty);
  });
}
