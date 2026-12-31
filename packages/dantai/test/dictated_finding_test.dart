import 'dart:convert';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:test/test.dart';

Map<String, Object?> _finding(Map<String, Object?> fields) => {
  'tooth': '36',
  'kind': 'caries',
  'said': 'caries',
  'surfaces': <String>[],
  'grade': null,
  ...fields,
};

void main() {
  group('DictatedFinding.fromJson', () {
    test('keeps the tooth, the kind and the words said', () {
      final f = DictatedFinding.fromJson(
        _finding({
          'said': '  deep caries ',
          'surfaces': ['mesial', 'occlusal'],
        }),
      )!;
      expect(f.tooth, ToothId.parse('36'));
      expect(f.kind, DictatedFindingKind.caries);
      expect(f.said, 'deep caries');
      expect(f.surfaces.code, 'MO');
      expect(f.mobilityGrade, isNull);
    });

    test('a primary tooth is its own tooth', () {
      final f = DictatedFinding.fromJson(_finding({'tooth': '75'}))!;
      expect(f.tooth.isPrimary, isTrue);
      expect(f.tooth.fdi, '75');
    });

    test('refuses a tooth that is not a two-digit FDI number', () {
      for (final tooth in [
        '19', // Universal
        '96',
        '56', // primary quadrants have five teeth
        '3 6x',
        'lower left first molar',
        '36+1', // dictation never names a supernumerary
        '',
        36,
        null,
      ]) {
        expect(
          DictatedFinding.fromJson(_finding({'tooth': tooth})),
          isNull,
          reason: '$tooth',
        );
      }
    });

    test('refuses a kind the chart has no mark for', () {
      for (final kind in ['abscess', 'pulpitis', 'Caries', '', null, 3]) {
        expect(
          DictatedFinding.fromJson(_finding({'kind': kind})),
          isNull,
          reason: '$kind',
        );
      }
    });

    test('folds the names of one face together', () {
      final front = DictatedFinding.fromJson(
        _finding({
          'tooth': '11',
          'kind': 'fracture',
          'surfaces': ['incisal', 'labial', 'palatal', 'distal'],
        }),
      )!;
      expect(front.surfaces.code, 'ODFL');
      final back = DictatedFinding.fromJson(
        _finding({
          'surfaces': ['buccal', 'cervical', 'occlusal', 'occlusal', 'root', 7],
        }),
      )!;
      // An unknown name is left out, never guessed.
      expect(back.surfaces.code, 'OFV');
    });

    test('surfaces only where the chart records them, a grade only for '
        'mobility and only 1 to 3', () {
      DictatedFinding parse(Map<String, Object?> fields) =>
          DictatedFinding.fromJson(_finding(fields))!;
      expect(
        parse({
          'kind': 'mobility',
          'surfaces': ['mesial'],
          'grade': 2,
        }).surfaces.isEmpty,
        isTrue,
      );
      expect(
        parse({
          'kind': 'missing',
          'surfaces': ['occlusal'],
        }).surfaces.isEmpty,
        isTrue,
      );
      expect(parse({'kind': 'mobility', 'grade': 2}).mobilityGrade, 2);
      for (final grade in [0, 4, 2.5, '2', null]) {
        expect(
          parse({'kind': 'mobility', 'grade': grade}).mobilityGrade,
          isNull,
          reason: '$grade',
        );
      }
      expect(parse({'grade': 2}).mobilityGrade, isNull);
    });

    test('cuts overlong words and round-trips', () {
      final long = DictatedFinding.fromJson(_finding({'said': 'x' * 300}))!;
      expect(long.said.length, maxDictatedSaidLength);

      for (final fields in [
        {
          'said': 'deep caries',
          'surfaces': ['mesial', 'incisal', 'palatal', 'cervical'],
        },
        {'tooth': '31', 'kind': 'mobility', 'said': 'grade 2', 'grade': 2},
        {'tooth': '85', 'kind': 'missing', 'said': ''},
      ]) {
        final f = DictatedFinding.fromJson(_finding(fields))!;
        final again = DictatedFinding.fromJson(
          jsonDecode(jsonEncode(f.toJson())) as Map<String, Object?>,
        );
        expect(again, f);
      }
    });

    test('onTooth moves the finding and keeps what was said', () {
      final f = DictatedFinding.fromJson(
        _finding({
          'said': 'deep caries',
          'surfaces': ['distal'],
        }),
      )!;
      final moved = f.onTooth(ToothId.parse('46'));
      expect(moved.tooth.fdi, '46');
      expect(moved.said, 'deep caries');
      expect(moved.surfaces, f.surfaces);
      expect(moved, isNot(f));
    });
  });

  group('CaseDraft findings', () {
    test('a draft with only findings is not empty and round-trips', () {
      final draft = CaseDraft.fromJson({
        'findings': [
          _finding({'said': 'deep caries'}),
          _finding({'tooth': '31', 'kind': 'mobility', 'grade': 1}),
        ],
      });
      expect(draft.isEmpty, isFalse);
      expect(draft.findings, hasLength(2));
      final again = CaseDraft.fromJson(
        jsonDecode(jsonEncode(draft.toJson())) as Map<String, Object?>,
      );
      expect(again.findings, draft.findings);
    });

    test('a reply from before the tooth chart has no findings', () {
      final draft = CaseDraft.fromJson({
        'note': {'chiefComplaint': 'Pain in 36'},
      });
      expect(draft.findings, isEmpty);
      expect(CaseDraft.fromJson({'findings': 'none'}).findings, isEmpty);
    });

    test('drops what it does not understand, keeps the later entry for one '
        'tooth and kind, and caps the list', () {
      final draft = CaseDraft.fromJson({
        'findings': [
          _finding({'said': 'caries'}),
          _finding({'tooth': '99'}),
          'not a map',
          _finding({'tooth': '37'}),
          _finding({'said': 'deep caries'}),
          _finding({'kind': 'fracture', 'said': 'fractured cusp'}),
        ],
      });
      expect(
        [for (final f in draft.findings) '${f.tooth.fdi} ${f.said}'],
        ['37 caries', '36 deep caries', '36 fractured cusp'],
      );

      final many = CaseDraft.fromJson({
        'findings': [
          for (final tooth in ToothId.permanentTeeth()) ...[
            _finding({'tooth': tooth.fdi}),
            _finding({'tooth': tooth.fdi, 'kind': 'mobility'}),
          ],
        ],
      });
      expect(many.findings, hasLength(maxDictatedFindings));
    });
  });
}
