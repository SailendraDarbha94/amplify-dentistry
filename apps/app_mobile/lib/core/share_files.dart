/// Hands files the app generates (CSV, the sterilisation register, PDFs) to
/// the system share sheet without leaving a copy behind: each share is
/// written into its own staging folder (`temp_files.dart`), shared by path
/// and deleted when the sheet closes.
///
/// Never `XFile.fromData` (share_plus writes those to `<temp>/<uuid>/` and
/// never deletes them) and never printing's `sharePdf` (it returns before
/// the sheet closes and leaves `tmp/<name>` on iOS, `cache/share/<name>` on
/// Android); `test/platform/temp_copies_policy_test.dart` checks both.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import 'temp_files.dart';

/// A file generated in memory for the share sheet.
@immutable
class GeneratedFile {
  /// Creates the file.
  const GeneratedFile({
    required this.name,
    required this.bytes,
    required this.mimeType,
  });

  /// File name the receiver sees (made safe with [safeFileName]).
  final String name;

  /// Content.
  final List<int> bytes;

  /// MIME type.
  final String mimeType;
}

/// Shares files that are on disk; [sharePathsWithSharePlus] in production.
typedef PathSharer = Future<void> Function(
  List<XFile> files, {
  String? subject,
  String? text,
});

/// The system share sheet through share_plus. It completes when the sheet
/// closes. iOS reads the files where they are; Android copies them into
/// `cache/share_plus/` before the sheet opens, and the launch sweep removes
/// that copy.
Future<void> sharePathsWithSharePlus(
  List<XFile> files, {
  String? subject,
  String? text,
}) async {
  await SharePlus.instance.share(
    ShareParams(files: files, subject: subject, text: text),
  );
}

/// Writes [files] into a new staging folder under [root], shares them
/// through [share] and deletes the folder once the share sheet has closed
/// or the share failed.
Future<void> shareGeneratedFiles(
  List<GeneratedFile> files, {
  String? subject,
  String? text,
  PathSharer share = sharePathsWithSharePlus,
  Future<Directory> Function() root = shareStagingRoot,
}) => withStagingFolder((folder) async {
  final used = <String>{};
  final shared = <XFile>[];
  for (final file in files) {
    var name = safeFileName(file.name);
    for (var n = 2; !used.add(name); n++) {
      name = '$n-${safeFileName(file.name)}';
    }
    final path = '${folder.path}/$name';
    await File(path).writeAsBytes(file.bytes, flush: true);
    shared.add(XFile(path, mimeType: file.mimeType));
  }
  await share(shared, subject: subject, text: text);
}, root: root);

/// Shares rendered PDF [bytes] as [fileName], the same way.
Future<void> sharePdfBytes(
  Uint8List bytes, {
  required String fileName,
  String? subject,
  String? text,
  PathSharer share = sharePathsWithSharePlus,
  Future<Directory> Function() root = shareStagingRoot,
}) => shareGeneratedFiles(
  [GeneratedFile(name: fileName, bytes: bytes, mimeType: 'application/pdf')],
  subject: subject,
  text: text,
  share: share,
  root: root,
);
