/// Shared pieces of the Figma export: where the files go, the fonts, the
/// phone-sized view, and [shot], which saves the screen on show as a picture
/// and as layers.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ampdent_chart_engine/ampdent_chart_engine.dart'
    show ChartTextCache;
import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/helpers/test_env.dart' show settle;
import 'dump.dart';

/// Logger of the export. [startExport] sends it, and any warning the app
/// logs while it is driven, to the console and to `capture.log`.
const Logger log = Logger('figma_export');

/// Folder the export is written to: `FIGMA_EXPORT_OUT`, or
/// `build/figma_export` at the repo root (`flutter test` runs in the app's
/// package folder).
final String outDir = Directory(
  Platform.environment['FIGMA_EXPORT_OUT'] ??
      Directory.current.uri.resolve('../../build/figma_export').toFilePath(),
).absolute.path;

/// Width of the phone the screens are drawn for, in logical pixels.
const double phoneWidth = 360;

/// Height of that phone: the first screenful of a page.
const double phoneHeight = 800;

/// Pixels per logical pixel in the pictures.
const double pixelRatio = 2;

/// A page taller than this is cut off rather than captured whole.
const double maxPageHeight = 4000;

final List<Map<String, Object?>> _manifest = [];
final Set<int> _icons = {};
int _counter = 0;
Set<String> _appWidgets = const {};

String _flutterRoot() =>
    Platform.environment['FLUTTER_ROOT'] ??
    (throw StateError('FLUTTER_ROOT is not set: run this with flutter test'));

/// Prepares a run: clears the last export, starts the log and loads the
/// fonts a phone would draw with (a test otherwise draws boxes for text).
Future<void> startExport() async {
  for (final sub in const ['screens', 'tree']) {
    final dir = Directory('$outDir/$sub');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
  }
  final logFile = File('$outDir/capture.log')..writeAsStringSync('');
  Logger.install((level, tag, message, {error, stackTrace}) {
    if (tag != log.tag && level.index < LogLevel.warning.index) return;
    final detail = error == null ? '' : ': ${'$error'.split('\n').first}';
    final line = '${level.name.toUpperCase().padRight(8)}$tag: $message$detail';
    stdout.writeln(line);
    logFile.writeAsStringSync('$line\n', mode: FileMode.append);
  });

  final fonts = '${_flutterRoot()}/bin/cache/artifacts/material_fonts';
  Future<ByteData> bytes(String name) async =>
      ByteData.view((await File('$fonts/$name').readAsBytes()).buffer);
  final roboto = FontLoader('Roboto');
  for (final file in const [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Light.ttf',
    'Roboto-Italic.ttf',
  ]) {
    roboto.addFont(bytes(file));
  }
  await roboto.load();
  const iconFont = 'MaterialIcons-Regular.otf';
  await (FontLoader('MaterialIcons')..addFont(bytes(iconFont))).load();
  // The chart draws its tooth numbers with no font family named.
  ChartTextCache.fallbackFontFamily = 'Roboto';
  // A tap that lands on something else (a sheet left open over the button)
  // must fail, not go on to capture the wrong screen under the right name.
  WidgetController.hitTestWarningShouldBeFatal = true;
  // glyphs.swift reads the icons' outlines from the same font file.
  File('$fonts/$iconFont').copySync('$outDir/$iconFont');
  _appWidgets = _scanWidgetNames();
}

/// Ends a run: writes the list of screens and the icons they use.
void finishExport() {
  ChartTextCache.fallbackFontFamily = null;
  WidgetController.hitTestWarningShouldBeFatal = false;
  const pretty = JsonEncoder.withIndent(' ');
  File('$outDir/manifest.json').writeAsStringSync(pretty.convert(_manifest));
  final used = _icons.toList()..sort();
  File('$outDir/icon_codepoints.json').writeAsStringSync(jsonEncode(used));
  final names = _iconNames();
  File('$outDir/icon_names.json').writeAsStringSync(
    jsonEncode({
      for (final cp in used) '$cp': names[cp] ?? 'u${cp.toRadixString(16)}',
    }),
  );
  log.info('${_manifest.length} screens, ${used.length} icons in $outDir');
}

/// Names of the app's own widgets, whose boxes become named frames: every
/// widget class of the app, the shared widgets and the chart engine, less
/// the wrappers that sit around every screen.
Set<String> _scanWidgetNames() {
  final widget = RegExp(
    r'^class ([A-Z]\w*) extends '
    r'(?:StatelessWidget|StatefulWidget|ConsumerWidget|ConsumerStatefulWidget)\b',
    multiLine: true,
  );
  final names = <String>{};
  for (final dir in const [
    'lib',
    '../../packages/ui/lib',
    '../../packages/chart_engine/lib',
  ]) {
    for (final file in Directory(dir).listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final m in widget.allMatches(file.readAsStringSync())) {
        names.add(m.group(1)!);
      }
    }
  }
  return names..removeAll(const [
    'AmpDentApp',
    'AppShell',
    'AdaptiveScaffold',
    'CloudLifecycle',
  ]);
}

/// Code point to name, read from the `Icons` class of the Flutter SDK in use.
Map<int, String> _iconNames() {
  final source = File(
    '${_flutterRoot()}/packages/flutter/lib/src/material/icons.dart',
  ).readAsStringSync();
  final constant = RegExp(
    r'static const IconData (\w+)\s*=\s*IconData\(\s*0x([0-9a-fA-F]+)',
  );
  final names = <int, String>{};
  for (final m in constant.allMatches(source)) {
    names.putIfAbsent(int.parse(m.group(2)!, radix: 16), () => m.group(1)!);
  }
  return names;
}

/// Shows [app] on a 360 x 800 phone.
Future<void> pumpPhone(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(phoneWidth, phoneHeight) * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(app);
  await settle(tester, frames: 10);
}

/// Grows the screen until the page's own scrolling has nothing left to
/// scroll, so the capture holds the whole page; returns the height.
Future<double> fitHeight(WidgetTester tester) async {
  var height = phoneHeight;
  for (var i = 0; i < 4; i++) {
    var extra = 0.0;
    for (final el in find.byType(Scrollable).evaluate()) {
      final pos = ((el as StatefulElement).state as ScrollableState).position;
      if (pos.axis != Axis.vertical || !pos.hasContentDimensions) continue;
      if (!pos.maxScrollExtent.isFinite) continue;
      extra = math.max(extra, pos.maxScrollExtent);
    }
    if (extra < 1) break;
    height = math.min(height + extra, maxPageHeight);
    tester.view.physicalSize = Size(phoneWidth, height) * pixelRatio;
    await settle(tester, frames: 6);
    if (height >= maxPageHeight) break;
  }
  return height;
}

String _firstLines(Object error) => '$error'.split('\n').take(4).join(' | ');

/// Saves the screen on show as `screens/NN_<id>.png` and `tree/NN_<id>.json`
/// and lists it in the manifest. A page is captured at its full scroll
/// height unless [tall] is false (a sheet or dialog over a page).
Future<void> shot(
  WidgetTester tester, {
  required String section,
  required String id,
  required String title,
  String? route,
  String? note,
  bool tall = true,
}) async {
  await settle(tester, frames: 8);
  // A screen that threw while building shows Flutter's red error box; say
  // so, since the picture alone would pass for a design.
  final early = tester.takeException();
  if (early != null) log.warning('$id threw', error: _firstLines(early));
  final height = tall ? await fitHeight(tester) : phoneHeight;
  final late = tester.takeException();
  if (late != null) log.warning('$id threw at full height', error: late);
  _counter++;
  final name = '${_counter.toString().padLeft(2, '0')}_$id';
  await expectLater(
    find.byType(AmpDentApp),
    matchesGoldenFile(Uri.file('$outDir/screens/$name.png')),
  );
  final dumper = ScreenDumper(name, '$outDir/tree', _appWidgets);
  try {
    await dumper.dump(
      tester,
      tester.binding.renderViews.first,
      tester.view.physicalSize / tester.view.devicePixelRatio,
    );
    _icons.addAll(dumper.iconCodepoints);
  } on Object catch (e) {
    log.error('$id: layers not written', error: e);
  }
  if (height != phoneHeight) {
    tester.view.physicalSize = const Size(phoneWidth, phoneHeight) * pixelRatio;
    await settle(tester, frames: 4);
  }
  _manifest.add({
    'file': '$name.png',
    'h': height,
    'section': section,
    'id': id,
    'title': title,
    'route': route,
    'note': note,
  });
  log.info('captured $name');
}

/// Runs [body]; a failure is logged and the export carries on without that
/// screen or record.
Future<void> attempt(String what, Future<void> Function() body) async {
  try {
    await body();
  } on Object catch (e) {
    log.warning('skipped $what', error: e);
  }
}
