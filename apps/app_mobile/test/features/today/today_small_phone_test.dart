// The Today page on the smallest phone the app is built for (360 wide),
// drawn with the phone's own font: an ordinary widget test draws every
// letter as a square, which is far wider than real text and says nothing
// about what fits.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../export/feature_harness.dart';

/// Loads Roboto from the Flutter SDK that runs the test.
Future<void> loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) fail('FLUTTER_ROOT is not set: run this with flutter test');
  final fonts = '$root/bin/cache/artifacts/material_fonts';
  final roboto = FontLoader('Roboto');
  for (final file in const ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
    roboto.addFont(
      File('$fonts/$file').readAsBytes().then((b) => ByteData.view(b.buffer)),
    );
  }
  await roboto.load();
}

void main() {
  late FeatureTestEnv env;

  setUpAll(loadRoboto);
  setUp(() async => env = await FeatureTestEnv.open(withPatient: true));
  tearDown(() => env.close());

  testWidgets('every number tile shows its whole caption at 360 wide', (
    tester,
  ) async {
    await env.pumpApp(tester);
    await settle(tester, frames: 12);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('kpi-noshow')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    for (final caption in const [
      "Today's production",
      'Collections this month',
      'Overdue recall value',
      'Accepted, not scheduled',
      'No-show rate this month',
      'Appointments today',
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.text(caption),
      );
      expect(
        paragraph.didExceedMaxLines,
        isFalse,
        reason: '"$caption" is cut short',
      );
    }
    expect(tester.takeException(), isNull);
  });
}
