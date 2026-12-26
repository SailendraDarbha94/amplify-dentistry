/// One error as the app reports it to its maker: which kind, which class,
/// where in the code, how often, on which build and system. It has no field
/// for free text, and every text field passes its check in
/// `error_scrub.dart` on the way in ([ErrorReport.build]) and again when a
/// saved report is read back ([ErrorReport.fromJson]).
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../cloud_config.dart' show appBuildVersion;
import '../device_info.dart' show devicePlatformName;
import 'error_scrub.dart';

/// How an error reached the reporter.
enum ErrorKind {
  /// Caught by the Flutter framework while building, laying out, painting
  /// or handling a gesture (`FlutterError.onError`). In a release build the
  /// screen, or part of it, shows grey.
  flutter,

  /// Thrown and caught by nobody (`PlatformDispatcher.onError`).
  uncaught,

  /// Caught by the app, which told the user and logged it at error level.
  logged;

  /// The kind [name] names, or null.
  static ErrorKind? named(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// The build and system a report comes from.
@immutable
class ErrorEnvironment {
  /// Creates an environment from already plain values.
  const ErrorEnvironment({
    required this.appVersion,
    required this.platform,
    required this.osVersion,
  });

  /// This build on this phone.
  factory ErrorEnvironment.current() => ErrorEnvironment(
    appVersion: appBuildVersion,
    platform: devicePlatformName(),
    osVersion: Platform.operatingSystemVersion,
  );

  /// The app's version.
  final String appVersion;

  /// `android`, `ios` or `other`.
  final String platform;

  /// The operating system's version text.
  final String osVersion;
}

/// One reported error. See the library comment for what it may hold.
@immutable
class ErrorReport {
  const ErrorReport._({
    required this.id,
    required this.kind,
    required this.errorType,
    required this.stack,
    required this.fingerprint,
    required this.firstAt,
    required this.lastAt,
    required this.count,
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    this.code,
    this.library,
    this.tag,
  });

  /// Builds a report from parts, each put through its check: a part that is
  /// not in its shape is dropped or replaced by a fixed word, never kept as
  /// given. [stack] is a `safeStack` result; `checkedStack` drops every
  /// line of it that is not one of that function's frames.
  factory ErrorReport.build({
    required String id,
    required ErrorKind kind,
    required String errorType,
    required String stack,
    required DateTime firstAt,
    required ErrorEnvironment environment,
    DateTime? lastAt,
    int count = 1,
    String? code,
    String? library,
    String? tag,
  }) {
    final type = safeTypeName(errorType);
    final frames = checkedStack(stack);
    final safeTag = safeToken(tag);
    final first = firstAt.toUtc();
    final last = (lastAt ?? firstAt).toUtc();
    return ErrorReport._(
      id: id,
      kind: kind,
      errorType: type,
      stack: frames,
      fingerprint: errorFingerprint(
        kind: kind.name,
        errorType: type,
        stack: frames,
        tag: safeTag,
      ),
      firstAt: first,
      lastAt: last.isBefore(first) ? first : last,
      count: count < 1 ? 1 : count,
      appVersion: safeAppVersion(environment.appVersion),
      platform: safeToken(environment.platform) ?? 'other',
      osVersion: safeOsVersion(environment.osVersion),
      code: _checkedCode(code),
      library: safeLibrary(library),
      tag: safeTag,
    );
  }

  /// A saved report, or null when [json] is not one. Every field is checked
  /// again, so a file from an older build or a damaged one cannot put text
  /// into a report.
  static ErrorReport? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final kind = ErrorKind.named(json['kind']);
    final type = json['errorType'];
    final first = DateTime.tryParse('${json['firstAt']}');
    if (id is! String || !isReportId(id)) return null;
    if (kind == null || type is! String || first == null) return null;
    final stack = json['stack'];
    final count = json['count'];
    return ErrorReport.build(
      id: id,
      kind: kind,
      errorType: type,
      stack: stack is String ? stack : '',
      firstAt: first,
      lastAt: DateTime.tryParse('${json['lastAt']}'),
      count: count is int ? count : 1,
      code: _string(json['code']),
      library: _string(json['library']),
      tag: _string(json['tag']),
      environment: ErrorEnvironment(
        appVersion: _string(json['appVersion']) ?? '',
        platform: _string(json['platform']) ?? '',
        osVersion: _string(json['osVersion']) ?? '',
      ),
    );
  }

  static String? _string(Object? value) => value is String ? value : null;

  static String? _checkedCode(String? code) {
    if (code == null) return null;
    final words = code.split(' ');
    if (words.length > 2 || words.any((w) => safeToken(w) == null)) {
      return null;
    }
    return code;
  }

  /// Client-made UUID; the server keeps one row per id, so a report sent
  /// twice is stored once.
  final String id;

  /// How the error was caught.
  final ErrorKind kind;

  /// The error's class name.
  final String errorType;

  /// Result code of the error, when its class carries one.
  final String? code;

  /// The Flutter library that caught it ([ErrorKind.flutter] only).
  final String? library;

  /// The logger tag ([ErrorKind.logged] only).
  final String? tag;

  /// Stack frames, one per line.
  final String stack;

  /// The same error in the same place has the same fingerprint.
  final String fingerprint;

  /// When it first happened (UTC).
  final DateTime firstAt;

  /// When it last happened before the report was sent (UTC).
  final DateTime lastAt;

  /// How often it happened before the report was sent.
  final int count;

  /// The app's version.
  final String appVersion;

  /// `android`, `ios` or `other`.
  final String platform;

  /// The operating system's version text.
  final String osVersion;

  /// The same report after the error happened once more at [at].
  ErrorReport again(DateTime at) => ErrorReport._(
    id: id,
    kind: kind,
    errorType: errorType,
    stack: stack,
    fingerprint: fingerprint,
    firstAt: firstAt,
    lastAt: at.toUtc().isBefore(lastAt) ? lastAt : at.toUtc(),
    count: count + 1,
    appVersion: appVersion,
    platform: platform,
    osVersion: osVersion,
    code: code,
    library: library,
    tag: tag,
  );

  /// The stored and sent form.
  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'errorType': errorType,
    'code': ?code,
    'library': ?library,
    'tag': ?tag,
    'stack': stack,
    'fingerprint': fingerprint,
    'firstAt': firstAt.toIso8601String(),
    'lastAt': lastAt.toIso8601String(),
    'count': count,
    'appVersion': appVersion,
    'platform': platform,
    'osVersion': osVersion,
  };

  /// The first frame of the stack, for a one-line summary.
  String? get topFrame {
    final frames = leadingFrames(stack, frames: 1);
    return frames.isEmpty ? null : frames.first;
  }

  @override
  String toString() => 'ErrorReport($kind $errorType x$count)';
}
