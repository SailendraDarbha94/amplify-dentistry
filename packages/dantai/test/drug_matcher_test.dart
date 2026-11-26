import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:test/test.dart';

/// The seed drug master as drug-list entries.
final List<Drug> _drugs = [
  for (final s in dentalDrugMaster)
    Drug(
      id: s.code,
      genericName: s.genericName,
      brandNames: s.brandNames,
      strength: s.strength,
      form: DrugForm.values.firstWhere(
        (f) => f.name == s.form,
        orElse: () => DrugForm.other,
      ),
      schedule: s.schedule,
      category: s.category,
      defaultDose: s.defaultDose,
      defaultFrequency: s.defaultFrequency,
      defaultDurationDays: s.defaultDurationDays,
      route: s.route,
      allergyGroup: s.allergyGroup,
    ),
];

DrugMatch? _match(String drug, {String? strength, List<Drug>? drugs}) =>
    matchDictatedDrug(
      DictatedRxLine(drug: drug, strength: strength),
      drugs ?? _drugs,
    );

void main() {
  test('a generic name matches its entry, whatever the case', () {
    expect(_match('amoxicillin')!.drug.genericName, 'Amoxicillin');
    expect(_match('  IBUPROFEN ')!.drug.genericName, 'Ibuprofen');
    expect(_match('Amoxicillin')!.strengthDiffers, isFalse);
  });

  test('a single drug is not mistaken for its combination', () {
    expect(_match('Paracetamol')!.drug.genericName, 'Paracetamol');
    expect(_match('Tramadol')!.drug.genericName, 'Tramadol');
  });

  test('a combination is found by its parts', () {
    expect(
      _match('amoxicillin clavulanate')!.drug.genericName,
      'Amoxicillin + Clavulanic acid',
    );
    expect(
      _match('Amoxicillin and clavulanic acid')!.drug.genericName,
      'Amoxicillin + Clavulanic acid',
    );
    expect(
      _match('aceclofenac paracetamol')!.drug.genericName,
      'Aceclofenac + Paracetamol',
    );
  });

  test('a brand name matches its entry', () {
    expect(
      _match('Augmentin')!.drug.genericName,
      'Amoxicillin + Clavulanic acid',
    );
    expect(_match('dolo')!.drug.genericName, 'Paracetamol');
    expect(_match('Dolo 650')!.drug.genericName, 'Paracetamol');
    expect(_match('zerodol p')!.drug.genericName, 'Aceclofenac + Paracetamol');
  });

  test('a brand that two drugs share matches neither', () {
    // Ultracet is listed under both Tramadol and Tramadol + Paracetamol.
    expect(_match('Ultracet'), isNull);
  });

  test('an unknown drug matches nothing', () {
    expect(_match('Gabapentin'), isNull);
    expect(_match(''), isNull);
    expect(_match('mg'), isNull);
  });

  test('a dictated strength must be the entry\'s, or the match says so', () {
    expect(_match('Amoxicillin', strength: '500mg')!.strengthDiffers, isFalse);
    expect(_match('Amoxicillin', strength: '500 MG')!.strengthDiffers, isFalse);
    expect(_match('Amoxicillin', strength: '250 mg')!.strengthDiffers, isTrue);
    expect(_match('Dolo', strength: '650 mg')!.strengthDiffers, isFalse);
    expect(_match('Dolo', strength: '500 mg')!.strengthDiffers, isTrue);
  });

  test('among strengths of one generic the dictated one wins', () {
    final two = [
      ..._drugs,
      Drug(
        id: 'amox-250',
        genericName: 'Amoxicillin',
        strength: '250 mg',
        form: DrugForm.capsule,
        category: 'antibiotic',
        defaultDose: '1 capsule',
        defaultFrequency: '1-1-1',
        defaultDurationDays: 5,
        route: 'oral',
      ),
    ];
    final match = _match('Amoxicillin', strength: '250 mg', drugs: two)!;
    expect(match.drug.id, 'amox-250');
    expect(match.strengthDiffers, isFalse);
  });

  test('inactive entries are ignored', () {
    final off = [
      for (final d in _drugs)
        if (d.genericName == 'Metronidazole')
          Drug(
            id: d.id,
            genericName: d.genericName,
            strength: d.strength,
            form: d.form,
            category: d.category,
            defaultDose: d.defaultDose,
            defaultFrequency: d.defaultFrequency,
            defaultDurationDays: d.defaultDurationDays,
            route: d.route,
            isActive: false,
          )
        else
          d,
    ];
    expect(_match('Metronidazole', drugs: off), isNull);
    expect(_match('Metronidazole'), isNotNull);
  });
}
