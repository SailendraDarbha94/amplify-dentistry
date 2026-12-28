/// One build, one number: what the phone reports about itself is the version
/// the build was made with, and `tool/next_build.dart` raises both.
library;

import 'dart:io';

import 'package:ampdent_mobile/core/cloud_config.dart' show appBuildVersion;
import 'package:ampdent_mobile/features/settings/about_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app reports the version in pubspec.yaml', () {
    expect(
      File('pubspec.yaml').readAsLinesSync(),
      contains('version: $appBuildVersion'),
      reason: 'raise both with: dart run tool/next_build.dart',
    );
  });

  testWidgets('the About page shows it', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    expect(find.text('Version $appBuildVersion'), findsOneWidget);
  });
}
