/// The copy of an unapproved dictation on the phone: what is stored, where,
/// and when it goes.
library;

import 'dart:convert';
import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/features/dantai/dictation_store.dart';
import 'package:ampdent_mobile/features/dantai/kept_dictation.dart';
import 'package:flutter_test/flutter_test.dart';

final _at = DateTime.utc(2026, 12, 29, 10, 42);

KeptDictation _dictation({
  String? patientId = 'patient-1',
  DateTime? dictatedAt,
  String complaint = 'Pain in 36 for 3 days',
}) => KeptDictation(
  patientId: patientId,
  sessionId: 'session-1',
  sequence: 3,
  dictatedAt: dictatedAt ?? _at,
  transcript: const ['pain in thirty six', 'since three days'],
  draft: CaseDraft(
    note: {'chiefComplaint': complaint, 'treatmentPlan': 'RCT 36'},
    history: const HistoryPatch(
      answers: [HistoryAnswer(key: 'diabetes', yes: true, detail: 'HbA1c 7')],
      allergies: [DictatedAllergy(substance: 'Penicillin', reaction: 'rash')],
      medications: ['Metformin 500 mg'],
    ),
    prescription: const [
      DictatedRxLine(
        drug: 'Ibuprofen',
        strength: '400 mg',
        dose: '1 tablet',
        frequency: '1-0-1',
        durationDays: 3,
        instructions: 'after food',
      ),
    ],
  ),
  spoken: const SpokenIdentity(
    name: 'Meera Nair',
    ageYears: 36,
    sex: Sex.female,
  ),
  serverQuestions: const [DraftQuestion(id: 'tooth', text: 'Which tooth?')],
  skipped: const {'pregnancy'},
  hasDraft: true,
  draftedClips: 2,
  speech: const Duration(seconds: 14, milliseconds: 250),
  drafts: 2,
  unsent: const Duration(seconds: 6),
  review: const ReviewEdits(
    text: {'chiefComplaint': 'Pain in 46 for 3 days'},
    editedFrom: {'chiefComplaint': 'Pain in 36 for 3 days'},
    untickedSections: {'treatmentPlan'},
    historyTicks: {'answer:diabetes': false},
    untickedRx: {'ibuprofen|400 mg'},
    findingTeeth: {'36|caries': '37'},
    findingTicks: {'31|mobility': false},
    untickedVisit: '1|weeks|||',
  ),
);

void main() {
  group('the stored form', () {
    test('brings back everything that was kept', () {
      final kept = _dictation();
      final read = KeptDictation.fromJson(
        jsonDecode(jsonEncode(kept.toJson())),
      )!;
      expect(read.toJson(), kept.toJson());
      expect(read.patientId, 'patient-1');
      expect(read.sessionId, 'session-1');
      expect(read.sequence, 3);
      expect(read.dictatedAt, _at);
      expect(read.transcript, kept.transcript);
      expect(read.draft.note, kept.draft.note);
      expect(read.draft.history.answerTo('diabetes')!.detail, 'HbA1c 7');
      expect(read.draft.history.allergies.single.reaction, 'rash');
      expect(read.draft.prescription.single.durationDays, 3);
      expect(read.spoken, kept.spoken);
      expect(read.serverQuestions.single.id, 'tooth');
      expect(read.skipped, {'pregnancy'});
      expect(read.hasDraft, isTrue);
      expect(read.draftedClips, 2);
      expect(read.speech, kept.speech);
      expect(read.drafts, 2);
      expect(read.unsent, const Duration(seconds: 6));
      expect(read.review, kept.review);
    });

    test('a dictation without a patient reads back without one', () {
      final read = KeptDictation.fromJson(
        jsonDecode(jsonEncode(_dictation(patientId: null).toJson())),
      )!;
      expect(read.patientId, isNull);
    });

    test('what is not a dictation of this build is not read', () {
      final json = _dictation().toJson();
      expect(KeptDictation.fromJson('text'), isNull);
      expect(KeptDictation.fromJson(const <String, Object?>{}), isNull);
      expect(KeptDictation.fromJson({...json, 'version': 2}), isNull);
      expect(KeptDictation.fromJson({...json, 'sessionId': ''}), isNull);
      expect(KeptDictation.fromJson({...json, 'dictatedAt': 'soon'}), isNull);
      expect(KeptDictation.fromJson({...json, 'patientId': 7}), isNull);
    });

    test('damaged parts are dropped, the rest is kept', () {
      final read = KeptDictation.fromJson({
        ..._dictation().toJson(),
        'transcript': ['pain', 7, ''],
        'draftedClips': 99,
        'speechMs': -5,
        'review': {
          'text': {'chiefComplaint': 4},
          'untickedSections': 'all',
        },
      })!;
      expect(read.transcript, ['pain']);
      // Never more clips drafted than were heard.
      expect(read.draftedClips, 1);
      expect(read.speech, Duration.zero);
      expect(read.review.isEmpty, isTrue);
    });

    test('a dictation waits seven days and no longer', () {
      final kept = _dictation();
      expect(
        kept.isExpired(_at.add(const Duration(days: 6, hours: 23))),
        false,
      );
      expect(
        kept.isExpired(_at.add(const Duration(days: 7, minutes: 1))),
        true,
      );
      // A phone whose clock was set back does not lose it.
      expect(kept.isExpired(_at.subtract(const Duration(days: 30))), false);
    });
  });

  group('the files', () {
    late Directory root;
    late FileDictationStore store;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('ampdent-dictation-');
      store = FileDictationStore(() async => root);
    });
    tearDown(() => root.delete(recursive: true));

    List<String> files() => [
      for (final entry in root.listSync(recursive: true))
        if (entry is File) entry.path.substring(root.path.length + 1),
    ]..sort();

    test("a dictation is one file in the clinic's own folder", () async {
      await store.write('clinic-1', _dictation());
      await store.write('clinic-1', _dictation(patientId: null));
      // Under clinics/<clinic>/: the folder that leaves the phone with the
      // clinic when the local store is discarded.
      expect(files(), [
        'clinics/clinic-1/dantai/no-patient.json',
        'clinics/clinic-1/dantai/patient-patient-1.json',
      ]);
      expect(
        (await store.read('clinic-1', 'patient-1'))!.sessionId,
        'session-1',
      );
      expect((await store.read('clinic-1', null))!.patientId, isNull);
      expect(await store.read('clinic-1', 'patient-2'), isNull);
      expect(await store.read('clinic-2', 'patient-1'), isNull);
      expect(await store.all('clinic-1'), hasLength(2));
      expect(await store.all('clinic-2'), isEmpty);
    });

    test('a newer copy replaces the older one', () async {
      await store.write('clinic-1', _dictation());
      await store.write('clinic-1', _dictation(complaint: 'Swelling'));
      final read = await store.read('clinic-1', 'patient-1');
      expect(read!.draft.note['chiefComplaint'], 'Swelling');
      expect(files(), hasLength(1));
    });

    test('delete leaves nothing, and may be asked twice', () async {
      await store.write('clinic-1', _dictation());
      await store.delete('clinic-1', 'patient-1');
      await store.delete('clinic-1', 'patient-1');
      expect(await store.read('clinic-1', 'patient-1'), isNull);
      expect(files(), isEmpty);
    });

    test('a file that cannot be read is removed, not left for good', () async {
      final file = File('${root.path}/clinics/clinic-1/dantai/patient-p.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"version":1,"transcript":[');
      expect(await store.read('clinic-1', 'p'), isNull);
      expect(file.existsSync(), isFalse);
    });

    test("a file under another patient's name is not theirs", () async {
      await store.write('clinic-1', _dictation());
      final dir = '${root.path}/clinics/clinic-1/dantai';
      File('$dir/patient-patient-1.json').renameSync('$dir/patient-other.json');
      expect(await store.read('clinic-1', 'other'), isNull);
    });

    test('an id that is not an id is never made into a path', () async {
      await store.write('clinic-1', _dictation(patientId: '../../escape'));
      await store.write('../clinic', _dictation());
      expect(files(), isEmpty);
      expect(await store.read('clinic-1', '../../escape'), isNull);
      expect(await store.all('..'), isEmpty);
    });

    test('old dictations and half-written files are cleared', () async {
      await store.write('clinic-1', _dictation());
      await store.write(
        'clinic-1',
        _dictation(
          patientId: 'patient-old',
          dictatedAt: _at.subtract(const Duration(days: 8)),
        ),
      );
      await store.write(
        'clinic-2',
        _dictation(dictatedAt: _at.subtract(const Duration(days: 30))),
      );
      File('${root.path}/clinics/clinic-1/dantai/patient-x.json.next')
          .writeAsStringSync('{');
      // Not the store's: never touched.
      File('${root.path}/clinics/clinic-1/patients/p/images/1.jpg')
        ..createSync(recursive: true)
        ..writeAsStringSync('photo');

      await store.removeExpired(_at);
      expect(files(), [
        'clinics/clinic-1/dantai/patient-patient-1.json',
        'clinics/clinic-1/patients/p/images/1.jpg',
      ]);
    });

    test(
      'a phone with no store folder keeps nothing and breaks nothing',
      () async {
        final none = FileDictationStore(
          () async => throw const FileSystemException('no folder'),
        );
        expect(await none.read('clinic-1', 'patient-1'), isNull);
        expect(await none.all('clinic-1'), isEmpty);
        await none.removeExpired(_at);
      },
    );
  });

  group('the keeper', () {
    test(
      'writes the latest state last and skips what did not change',
      () async {
        final store = MemoryDictationStore();
        final keeper = DictationKeeper(store, 'clinic-1', 'patient-1');
        keeper.keep(_dictation(complaint: 'one'));
        keeper.keep(_dictation(complaint: 'two'));
        keeper.keep(_dictation(complaint: 'three'));
        await keeper.settled;
        expect(
          store.kept[('clinic-1', 'patient-1')]!.draft.note['chiefComplaint'],
          'three',
        );
        // The first, then the latest; the one in between was never written.
        expect(store.writes, 2);

        keeper.keep(_dictation(complaint: 'three'));
        await keeper.settled;
        expect(store.writes, 2);
      },
    );

    test('a removal asked after a write wins', () async {
      final store = MemoryDictationStore();
      final keeper = DictationKeeper(store, 'clinic-1', 'patient-1');
      keeper.keep(_dictation());
      keeper.keep(null);
      await keeper.settled;
      expect(store.kept, isEmpty);

      // And the same dictation can be kept again afterwards.
      keeper.keep(_dictation());
      await keeper.settled;
      expect(store.kept, hasLength(1));
    });

    test('an old or empty copy is not read back, and is removed', () async {
      final store = MemoryDictationStore();
      await store.write('clinic-1', _dictation());
      final keeper = DictationKeeper(store, 'clinic-1', 'patient-1');
      expect(await keeper.read(_at.add(const Duration(days: 6))), isNotNull);
      expect(await keeper.read(_at.add(const Duration(days: 8))), isNull);
      await keeper.settled;
      expect(store.kept, isEmpty);
    });

    test('a write that fails is not an error to the dictation', () async {
      final keeper = DictationKeeper(_FailingStore(), 'clinic-1', 'patient-1');
      keeper.keep(_dictation());
      await keeper.settled;
      keeper.keep(null);
      await keeper.settled;
    });
  });
}

class _FailingStore extends MemoryDictationStore {
  @override
  Future<void> write(String clinicId, KeptDictation dictation) =>
      throw const FileSystemException('disk full');

  @override
  Future<void> delete(String clinicId, String? patientId) =>
      throw const FileSystemException('disk full');
}
