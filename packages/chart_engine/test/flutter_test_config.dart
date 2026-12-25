/// Golden pictures are compared only on macOS, where they are made. Other
/// platforms draw text and edges a little differently (0.6 to 3% of the
/// pixels on Linux, measured on CI), so there a picture is still drawn,
/// which catches a crash while painting, but it is not compared. CI
/// compares them in its macOS job.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Runs every test of this package; `flutter test` finds it by its name.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (!Platform.isMacOS) goldenFileComparator = _DrawnNotCompared();
  await testMain();
}

/// Accepts any picture, and never overwrites a golden with one drawn on
/// the wrong platform.
class _DrawnNotCompared extends GoldenFileComparator {
  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async => true;

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) async {}
}
