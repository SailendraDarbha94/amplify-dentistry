/// What an error report may carry, and nothing else (README.md, "Error
/// reports").
///
/// A report never holds text the app or a library wrote at run time: no
/// exception message, no log message, no Flutter error description. Those
/// can quote what was on the screen or in a row (a name in a format error, a
/// widget's text in a layout error). What is left is made of names from the
/// code and of numbers:
///
/// - the error's class name ([safeErrorType], [errorTypeNamedIn]),
/// - a short code some errors carry ([safeErrorCode]): a SQLite or Postgres
///   result code, a platform channel code, an errno,
/// - the stack trace reduced to the frames the Dart runtime prints
///   ([safeStack]): function names, source files and line numbers.
///
/// Every function here takes whatever it is given and returns either a value
/// in its own narrow shape or nothing, so the rule holds for code that does
/// not exist yet.
library;

import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart' show RepositoryException;
import 'package:flutter/services.dart' show PlatformException;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;

/// Reported when a class name is not in the shape of one.
const String unknownErrorType = 'Unknown';

/// Reported for a logged error whose message names no error class.
const String loggedErrorType = 'LoggedError';

/// Most frames kept of one stack trace.
const int maxStackFrames = 40;

/// Longest stack text kept, in characters.
const int maxStackLength = 6000;

final RegExp _typeName = RegExp(r'^[A-Za-z_$](?:[A-Za-z0-9_$<>.?]|, ){0,79}$');

/// A class name as [Object.runtimeType] prints it (`_Map<String, int>`: a
/// space only after a comma, so never a phrase), or [unknownErrorType].
String safeTypeName(String name) =>
    _typeName.hasMatch(name) ? name : unknownErrorType;

/// The class name of [error]; never its text.
String safeErrorType(Object? error) =>
    error == null ? unknownErrorType : safeTypeName('${error.runtimeType}');

final RegExp _namedType = RegExp(
  r'(?<![A-Za-z0-9_$])_?[A-Z][A-Za-z0-9]*(?:Exception|Error|Failure)\b',
);

/// The first error class a log message names (`sign-in failed:
/// AuthApiException`), or null. The app's log lines carry the class of what
/// they caught in the message, and this is the only part of a message a
/// report keeps: a word in the shape of a class name that ends in
/// `Exception`, `Error` or `Failure`.
String? errorTypeNamedIn(String message) {
  final name = _namedType.firstMatch(message)?.group(0);
  return name == null || name.length > 80 ? null : name;
}

final RegExp _token = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.\-]{0,39}$');

/// [value] when it is one short word of letters, digits, `_`, `.` and `-`
/// (a logger tag, a result code), otherwise null.
String? safeToken(String? value) =>
    value != null && _token.hasMatch(value) ? value : null;

/// What Flutter's own libraries write in `FlutterErrorDetails.library`.
const Set<String> flutterLibraries = {
  'Flutter framework',
  'Flutter test framework',
  'animation library',
  'foundation',
  'foundation library',
  'gesture',
  'gesture library',
  'gestures library',
  'image resource service',
  'material library',
  'painting library',
  'rendering library',
  'scheduler library',
  'semantics library',
  'services library',
  'widget inspector',
  'widget inspector library',
  'widget library',
  'widgets',
  'widgets library',
};

/// The Flutter library an error was caught in (`widgets library`) when it
/// is one of [flutterLibraries], otherwise null: a package can write what
/// it likes there, so only known names pass.
String? safeLibrary(String? value) =>
    flutterLibraries.contains(value) ? value : null;

/// The code [error] carries when its class is known to keep one apart from
/// its message, as one or two [safeToken] words; otherwise null.
///
/// - a SQLite failure: the result code's name and the table of the failing
///   statement (`SQLITE_CONSTRAINT_UNIQUE patients`), through
///   [RepositoryException], which exists to keep bound values out,
/// - a refused server call: the Postgres or PostgREST code (`42501`),
/// - a refused sign-in: GoTrue's code or the HTTP status,
/// - a platform channel error: its code (`channel-error`),
/// - a file or socket error: the errno (`errno 28`).
String? safeErrorCode(Object? error) {
  if (error == null) return null;
  final List<String?> words;
  final storage = _storageFailure(error);
  if (storage != null) {
    words = [storage.codeName, storage.table];
  } else {
    words = switch (error) {
      final PostgrestException e => [e.code],
      final AuthException e => [e.code ?? e.statusCode],
      final PlatformException e => [e.code],
      final FileSystemException e => _errno(e.osError),
      final SocketException e => _errno(e.osError),
      _ => const [],
    };
  }
  final safe = [
    for (final word in words)
      if (safeToken(word) != null) word!,
  ];
  if (safe.isEmpty || safeToken(words.first) == null) return null;
  return safe.join(' ');
}

RepositoryException? _storageFailure(Object error) {
  if (error is RepositoryException) return error;
  try {
    return RepositoryException.sanitise(error);
  } on Object {
    return null;
  }
}

List<String?> _errno(OSError? error) =>
    error == null ? const [] : ['errno', '${error.errorCode}'];

const String _function = r'[A-Za-z0-9_$#<>.,\[\]=+\-*/%~&|^! ]{1,200}';
const String _source =
    r'(?:package|dart|file|org-dartlang-[a-z\-]+):[^\s()]{1,255}';

/// One frame as the Dart runtime prints it: `#3      Foo.bar
/// (package:x/y.dart:12:5)`. The function part is names and punctuation of
/// the language; the location is a `package:`, `dart:` or `file:` URI with
/// its line and column.
final RegExp _runtimeFrame = RegExp(
  '^#\\d{1,4}\\s+($_function) \\(($_source)\\)\$',
);

/// The same frame as a report keeps it, without its number.
final RegExp _keptFrame = RegExp('^($_function) \\(($_source)\\)\$');

const String _asyncGap = '<asynchronous suspension>';

/// The frames of the reporter and of the logger, which sit on top of a
/// stack taken where an error was logged and say nothing about it.
final RegExp _ownFrame = RegExp(
  r'\((?:package:ampdent_mobile/core/error_reports/|'
  r'package:ampdent_mobile/core/logging\.dart|'
  r'package:ampdent_core/src/util/logger\.dart)',
);

/// [stack] reduced to runtime frames and asynchronous gaps, at most
/// [maxStackFrames] lines and [maxStackLength] characters, each frame as
/// `function (location)`. Any other line (a header, a message some wrapper
/// put in the trace, a frame in another format) is dropped. A `file:`
/// location keeps only its last three path segments, so a debug build never
/// reports where a checkout lives on a developer's machine. With
/// [dropOwnFrames] the reporter's and the logger's own frames at the top
/// are left out (a stack taken at a log call).
String safeStack(Object? stack, {bool dropOwnFrames = false}) {
  if (stack == null) return '';
  final String text;
  try {
    text = '$stack';
  } on Object {
    return '';
  }
  return _frames(text, _runtimeFrame, dropOwnFrames: dropOwnFrames);
}

/// A stack a report already holds (a [safeStack] result read back from a
/// file), checked line by line in the same way.
String checkedStack(String stack) => _frames(stack, _keptFrame);

String _frames(String text, RegExp frame, {bool dropOwnFrames = false}) {
  final lines = <String>[];
  var length = 0;
  var top = dropOwnFrames;
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    final String kept;
    if (line == _asyncGap) {
      if (lines.isEmpty || lines.last == _asyncGap) continue;
      kept = line;
    } else {
      final match = frame.firstMatch(line);
      if (match == null) continue;
      if (top && _ownFrame.hasMatch(line)) continue;
      top = false;
      kept = '${match.group(1)!.trim()} (${_location(match.group(2)!)})';
    }
    if (length + kept.length + 1 > maxStackLength) break;
    lines.add(kept);
    length += kept.length + 1;
    if (lines.length >= maxStackFrames) break;
  }
  if (lines.isNotEmpty && lines.last == _asyncGap) lines.removeLast();
  return lines.join('\n');
}

String _location(String uri) {
  if (!uri.startsWith('file:')) return uri;
  final segments = uri.substring('file:'.length).split('/')
    ..removeWhere((s) => s.isEmpty);
  final tail = segments.length <= 3
      ? segments
      : segments.sublist(segments.length - 3);
  return 'file:${tail.join('/')}';
}

/// Frames that say where an error is: the first [frames] lines of a
/// [safeStack] result that are not asynchronous gaps, without their column
/// numbers.
List<String> leadingFrames(String stack, {int frames = 5}) => [
  for (final line in stack.split('\n'))
    if (line.isNotEmpty && line != _asyncGap)
      line.replaceFirst(RegExp(r':\d+\)$'), ')'),
].take(frames).toList();

/// A stable 16-digit hex name for the same error in the same place: the
/// kind, the class name and the [leadingFrames] of the stack. Two phones on
/// one build give the same error the same fingerprint.
String errorFingerprint({
  required String kind,
  required String errorType,
  required String stack,
  String? tag,
}) {
  final text = [kind, errorType, tag ?? '', ...leadingFrames(stack)].join('\n');
  return '${_fnv1a(text, 0x811c9dc5)}${_fnv1a(text, 0x01000193)}';
}

/// 32-bit FNV-1a of [text] from [seed], as 8 hex digits.
String _fnv1a(String text, int seed) {
  var hash = seed;
  for (final unit in text.codeUnits) {
    hash ^= unit & 0xFF;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
    hash ^= unit >> 8;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

final RegExp _notPlain = RegExp(r'[^A-Za-z0-9 ._:+#()\-/,]');
final RegExp _hasDigit = RegExp('[0-9]');

/// The words without a digit an operating system puts in its version text.
const Set<String> _systemWords = {
  'Linux', 'Darwin', 'Android', 'iOS', 'iPhone', 'OS', 'Version', '(Build',
  'Build', 'SMP', 'PREEMPT', 'PREEMPT_DYNAMIC', 'PREEMPT_RT', 'UTC', //
  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', 'Jan', 'Feb', 'Mar', 'Apr',
  'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
};

/// The operating system's own version text ([Platform.operatingSystemVersion])
/// reduced to its numbers and the few words systems use around them
/// (`Linux 6.1.0 #1 SMP PREEMPT`, `Version 18.1 (Build 22B83)`), at most 120
/// characters. Any other word is dropped, so this field too has a shape and
/// cannot carry a sentence.
String safeOsVersion(String value) {
  final words = [
    for (final word in value.replaceAll(_notPlain, ' ').split(' '))
      if (word.isNotEmpty &&
          (_hasDigit.hasMatch(word) || _systemWords.contains(word)))
        word,
  ];
  final plain = words.join(' ');
  return plain.length <= 120 ? plain : plain.substring(0, 120).trimRight();
}

final RegExp _version = RegExp(r'^[0-9A-Za-z][0-9A-Za-z.+\-]{0,31}$');

/// An app version (`0.1.0`, `1.2.0+14`), or `unknown`.
String safeAppVersion(String value) =>
    _version.hasMatch(value) ? value : 'unknown';

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Whether [value] is a lower-case UUID (a report's id).
bool isReportId(String? value) => value != null && _uuid.hasMatch(value);

final RegExp _fingerprint = RegExp(r'^[0-9a-f]{16}$');

/// Whether [value] is an [errorFingerprint].
bool isFingerprint(String? value) =>
    value != null && _fingerprint.hasMatch(value);
