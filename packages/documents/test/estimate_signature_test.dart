import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_documents/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'fixtures_clinical.dart';

/// When the patient signed [acceptedPlan]: twenty minutes after
/// [sampleEstimate] was issued.
final DateTime signedAt = now.add(const Duration(minutes: 20));

/// [samplePlan] accepted on [samplePlanLines].
final TreatmentPlan acceptedPlan = samplePlan.copyWith(
  status: TreatmentPlanStatus.accepted,
  acceptedAt: signedAt,
  acceptedBySignerName: 'Ravi Kumar (Self)',
  acceptedSignatureHash: 'signature-hash',
  snapshotHash: computePlanSnapshotHash(samplePlan, samplePlanLines),
);

/// The blank line under the patient's signature box of an estimate nobody
/// signed.
const String blankLine = 'Name, relationship and date';

/// What the signed version prints there instead.
final List<String> signerLines = [
  'Signed by Ravi Kumar (Self)',
  'on ${formatDateTime(signedAt)}',
];

/// [sampleEstimate] as version [version], issued at [issuedAt], with the
/// changed fields of [json] (status, planId, planSnapshotHash).
Estimate estimateV(
  int version, {
  DateTime? issuedAt,
  Map<String, Object?> json = const {},
}) => Estimate.fromJson({
  ...sampleEstimate(version: version).toJson(),
  'id': 'est-$version',
  'issuedAt': (issuedAt ?? now).toUtc().toIso8601String(),
  ...json,
});

const Map<String, Object?> superseded = {'status': 'superseded'};

void main() {
  EstimatePdf pdf(
    Estimate estimate, {
    TreatmentPlan? plan,
    bool noPlan = false,
    List<Estimate> all = const [],
  }) => EstimatePdf(
    clinic: clinic,
    dentist: dentist,
    patient: patient,
    estimate: estimate,
    plan: noPlan ? null : plan ?? acceptedPlan,
    planLines: noPlan ? const [] : samplePlanLines,
    planEstimates: all,
    theme: testTheme(),
  );

  void printsTheSigner(EstimatePdf builder) {
    expect(builder.signedByPatient, isTrue);
    final text = bodyText(builder);
    expect(text, containsAllInOrder(signerLines));
    expect(text, isNot(contains(blankLine)));
  }

  void printsTheBlankLine(EstimatePdf builder) {
    expect(builder.signedByPatient, isFalse);
    final text = bodyText(builder);
    expect(text, contains(blankLine));
    expect(
      text,
      everyElement(
        isNot(anyOf(contains('Signed by'), contains('Ravi Kumar (Self)'))),
      ),
    );
  }

  test('an estimate of a plan nobody has signed prints the blank line', () {
    printsTheBlankLine(pdf(estimateV(1), plan: samplePlan));
  });

  test('the estimate the plan was signed on prints the signer', () {
    final only = estimateV(1);
    printsTheSigner(pdf(only, all: [only]));
    printsTheSigner(pdf(only));
  });

  test('a version replaced before the signature prints the blank line; the '
      'version that replaced it prints the signer', () {
    final v1 = estimateV(1, json: superseded);
    final v2 = estimateV(2, issuedAt: now.add(const Duration(minutes: 10)));
    printsTheBlankLine(pdf(v1, all: [v1, v2]));
    printsTheSigner(pdf(v2, all: [v1, v2]));
    // The watermark and the lines of the older version are untouched.
    expect(pdf(v1, all: [v1, v2]).watermark, 'SUPERSEDED');
  });

  test('also when the older version was issued from other plan lines', () {
    final v1 = estimateV(
      1,
      json: {...superseded, 'planSnapshotHash': 'the-plan-before-it-changed'},
    );
    final v2 = estimateV(2, issuedAt: now.add(const Duration(minutes: 10)));
    printsTheBlankLine(pdf(v1, all: [v1, v2]));
    printsTheSigner(pdf(v2, all: [v1, v2]));
  });

  test('a superseded version is never shown as signed without the version '
      'that replaced it', () {
    printsTheBlankLine(pdf(estimateV(1, json: superseded)));
    final v1 = estimateV(1, json: superseded);
    printsTheBlankLine(pdf(v1, all: [v1]));
  });

  test('a version issued after the signature prints the blank line; the one '
      'the patient signed keeps the signer although it is superseded', () {
    final v1 = estimateV(1, json: superseded);
    final v2 = estimateV(2, issuedAt: signedAt.add(const Duration(days: 2)));
    printsTheSigner(pdf(v1, all: [v1, v2]));
    printsTheBlankLine(pdf(v2, all: [v1, v2]));
  });

  test('an estimate issued after a plan was accepted without one prints '
      'the blank line', () {
    final declined = acceptedPlan.copyWith(
      estimateDeclinedReason: 'Did not want a written estimate',
    );
    final later = estimateV(
      1,
      issuedAt: signedAt.add(const Duration(hours: 1)),
    );
    printsTheBlankLine(pdf(later, plan: declined, all: [later]));
  });

  test('another plan\'s signature is not this estimate\'s', () {
    final other = TreatmentPlan.fromJson({
      ...acceptedPlan.toJson(),
      'id': 'plan-2',
    });
    final only = estimateV(1);
    printsTheBlankLine(pdf(only, plan: other, all: [only]));
  });

  test('an estimate issued from other lines than the ones signed for prints '
      'the blank line', () {
    final only = estimateV(1, json: {'planSnapshotHash': 'other-lines'});
    printsTheBlankLine(pdf(only, all: [only]));
  });

  test('a draft prints the blank line', () {
    final draft = estimateV(1, json: {'status': 'draft'});
    printsTheBlankLine(pdf(draft, all: [draft]));
  });

  test('with no plan at hand: the blank line, or nothing under the box of '
      'an estimate marked accepted', () {
    printsTheBlankLine(pdf(estimateV(1), noPlan: true));
    final marked = pdf(
      estimateV(1, json: {'status': 'accepted'}),
      noPlan: true,
    );
    expect(marked.signedByPatient, isFalse);
    expect(
      bodyText(marked),
      everyElement(isNot(anyOf(contains('Signed by'), contains(blankLine)))),
    );
  });

  test('the signer changes nothing else on the page', () {
    final v1 = estimateV(1);
    final signed = bodyText(pdf(v1, all: [v1]));
    final unsigned = bodyText(pdf(v1, plan: samplePlan));
    expect(
      signed.where((t) => !signerLines.contains(t)).toList(),
      unsigned.where((t) => t != blankLine).toList(),
    );
  });
}
