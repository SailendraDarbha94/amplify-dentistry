import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/features/dantai/note_teeth.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t36 = ToothId.parse('36');

  test('a tooth is named by its own number only', () {
    for (final text in [
      '36',
      '36 deep caries',
      'Caries in 36.',
      'Caries 35,36',
      '36-37 bridge',
      'RCT #36/37',
      '(36)',
    ]) {
      expect(namesTooth(text, t36), isTrue, reason: text);
    }
    for (final text in [
      '',
      '37 deep caries',
      'since 2036',
      '360 mg',
      'temperature 36.5',
      '12.36 mm',
    ]) {
      expect(namesTooth(text, t36), isFalse, reason: text);
    }
  });

  test('the sections that still name the tooth a finding was moved from', () {
    expect(
      sectionsNaming(const {
        'chiefComplaint': 'Pain in 37',
        'intraoralExamination': '36 deep caries',
        'treatmentPlan': 'RCT 36',
      }, ToothCorrection(from: t36, to: ToothId.parse('37'))),
      ['intraoralExamination', 'treatmentPlan'],
    );
  });
}
