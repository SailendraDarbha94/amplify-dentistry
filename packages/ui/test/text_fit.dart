/// Finds text that does not fit where it is drawn: a word broken over two
/// lines ("Appointme" / "nt") or a label cut short ("Age (year…"). For this
/// package's tests and, by a relative import, the app's.
library;

import 'dart:io';

import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads Roboto from the Flutter SDK that runs the test. A test otherwise
/// draws every letter as a square, far wider than real text, which says
/// nothing about what fits on a phone.
Future<void> loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) fail('FLUTTER_ROOT is not set: run this with flutter test');
  final fonts = '$root/bin/cache/artifacts/material_fonts';
  final roboto = FontLoader('Roboto');
  for (final file in const [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    roboto.addFont(
      File('$fonts/$file').readAsBytes().then((b) => ByteData.view(b.buffer)),
    );
  }
  await roboto.load();
}

/// A text on screen that does not fit.
class TextFault {
  /// Creates the finding.
  const TextFault({
    required this.text,
    required this.lines,
    required this.brokenWord,
    required this.cut,
    required this.onControl,
    required this.around,
  });

  /// The whole text.
  final String text;

  /// The text as it is laid out, line by line; a cut text ends early.
  final List<String> lines;

  /// Whether a line ends inside a word.
  final bool brokenWord;

  /// Whether part of the text is not shown: an ellipsis, a fade or a clip.
  final bool cut;

  /// Whether the text is the wording of a control (a button, a tab, a
  /// shortcut tile, a form field's label or hint) rather than data, which a
  /// list may fairly cut short.
  final bool onControl;

  /// The widgets around the text, nearest first.
  final List<String> around;

  @override
  String toString() {
    final what = [if (brokenWord) 'word broken', if (cut) 'cut short'];
    return '"${lines.join(' | ')}" of "$text" (${what.join(', ')}) '
        'in ${around.take(4).join(' < ')}';
  }
}

final RegExp _wordCharacter = RegExp('[A-Za-z0-9]');

bool _isControl(Widget widget) =>
    widget is ButtonStyleButton ||
    widget is Tab ||
    widget is InputDecorator ||
    widget is NavigationDestination ||
    widget is RawChip ||
    widget is QuickActionTile ||
    widget is BigActionButton;

/// Every text on screen that has a word broken over two lines or is cut
/// short. Text that is not on show (another tab, the page under a sheet) is
/// left out, and so are icons.
List<TextFault> textFaults(WidgetTester tester) {
  final faults = <TextFault>[];
  for (final element in find.byType(RichText).evaluate()) {
    final paragraph = element.renderObject;
    if (paragraph is! RenderParagraph || !paragraph.hasSize) continue;
    final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
    if (text.trim().isEmpty) continue;
    // An icon is a letter of an icon font, in the private-use ranges.
    if (text.runes.every((r) => r >= 0xe000 && r <= 0xf8ff || r >= 0xf0000)) {
      continue;
    }
    // The same text laid out again the way the paragraph lays it out, to
    // read where its lines end.
    final constraints = paragraph.constraints;
    final bounded =
        paragraph.softWrap || paragraph.overflow == TextOverflow.ellipsis;
    final painter =
        TextPainter(
          text: paragraph.text,
          textAlign: paragraph.textAlign,
          textDirection: paragraph.textDirection,
          textScaler: paragraph.textScaler,
          maxLines: paragraph.maxLines,
          ellipsis: paragraph.overflow == TextOverflow.ellipsis
              ? '\u2026'
              : null,
          locale: paragraph.locale,
          strutStyle: paragraph.strutStyle,
          textWidthBasis: paragraph.textWidthBasis,
          textHeightBehavior: paragraph.textHeightBehavior,
        )..layout(
          minWidth: constraints.minWidth,
          maxWidth: bounded ? constraints.maxWidth : double.infinity,
        );
    final cut =
        painter.didExceedMaxLines ||
        (!bounded && painter.width > constraints.maxWidth + 0.5) ||
        painter.height > paragraph.size.height + 0.5;
    final lines = <String>[];
    var brokenWord = false;
    var start = 0;
    final lineCount = painter.computeLineMetrics().length;
    for (var i = 0; i < lineCount && start < text.length; i++) {
      final line = painter.getLineBoundary(TextPosition(offset: start));
      if (!line.isValid || line.end <= start) break;
      lines.add(text.substring(line.start, line.end));
      if (line.end < text.length &&
          _wordCharacter.hasMatch(text[line.end - 1]) &&
          _wordCharacter.hasMatch(text[line.end])) {
        brokenWord = true;
      }
      start = line.end;
      while (start < text.length && text[start] == '\n') {
        start++;
      }
    }
    painter.dispose();
    // An ellipsis in the middle of a word is a cut, not a broken word.
    if (cut) brokenWord = false;
    if (!cut && !brokenWord) continue;
    final around = <String>[];
    var onControl = false;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (_isControl(widget)) onControl = true;
      final key = widget.key;
      final name = widget.runtimeType.toString();
      if (key is ValueKey) {
        around.add('$name(${key.value})');
      } else if (_isControl(widget)) {
        around.add(name);
      }
      return true;
    });
    faults.add(
      TextFault(
        text: text,
        lines: lines,
        brokenWord: brokenWord,
        cut: cut,
        onControl: onControl,
        around: around,
      ),
    );
  }
  return faults;
}

/// The faults a small phone must not show: a word broken over two lines
/// anywhere, and wording cut short on a control.
List<TextFault> smallPhoneFaults(WidgetTester tester) => [
  for (final fault in textFaults(tester))
    if (fault.brokenWord || (fault.cut && fault.onControl)) fault,
];
