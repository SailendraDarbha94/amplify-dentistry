/// The clinic's file storage as the app sees it: put a file there once, get
/// it back. The Supabase implementation uses the private `clinic-media`
/// bucket (`supabase/migrations/0004_storage.sql`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Why a file could not be copied, and with it what to do next.
enum FileTransferFailure {
  /// No network, a timeout or a server error: stop, try again later.
  offline,

  /// The account is signed out or not a member of the clinic: stop.
  noAccess,

  /// The server answers 402: the project used more than its plan allows,
  /// or its bill is unpaid. Supabase then refuses every request of the
  /// project, the record sync included: stop.
  overPlan,

  /// The storage will not take this one file: leave it, go on with others.
  refused,
}

/// A transfer failed.
class FileTransferException implements Exception {
  /// Creates the failure; [code] is a status code or an error class, never
  /// the server's text.
  const FileTransferException(this.failure, this.code);

  /// What kind of failure.
  final FileTransferFailure failure;

  /// Status code or error class, for the log.
  final String code;

  @override
  String toString() => 'FileTransferException(${failure.name}, $code)';
}

/// Puts files into and gets them out of the clinic's file storage.
abstract class RemoteFileStore {
  /// Stores [bytes] as [name]. A file already there under that name is left
  /// as it is and counts as stored: names carry the row's id, so it is the
  /// same file, sent before an answer got lost.
  Future<void> put(String name, Uint8List bytes, {required String contentType});

  /// The bytes stored as [name], or null when nothing is there.
  Future<Uint8List?> get(String name);
}

/// How long one transfer of [bytes] may take: half a minute, plus time for
/// 5 KB a second, so a photo still goes through on a poor connection.
Duration transferTimeout(int bytes) =>
    Duration(seconds: 30 + (bytes / (5 * 1024)).ceil());

/// Longest wait for a download, whose size is not known beforehand.
const Duration downloadTimeout = Duration(minutes: 4);

/// [RemoteFileStore] over Supabase Storage.
class SupabaseFileStore implements RemoteFileStore {
  /// Creates the store.
  const SupabaseFileStore(this.client);

  /// Signed-in client; the bucket's policies decide what it may do.
  final SupabaseClient client;

  /// Bucket of migration 0004.
  static const String bucket = 'clinic-media';

  @override
  Future<void> put(
    String name,
    Uint8List bytes, {
    required String contentType,
  }) async {
    try {
      await client.storage
          .from(bucket)
          .uploadBinary(
            name,
            bytes,
            fileOptions: FileOptions(contentType: contentType),
          )
          .timeout(transferTimeout(bytes.length));
    } on Object catch (e) {
      final failure = _classified(e);
      if (failure.code == '409') return;
      throw failure;
    }
  }

  @override
  Future<Uint8List?> get(String name) async {
    try {
      return await client.storage
          .from(bucket)
          .download(name)
          .timeout(downloadTimeout);
    } on Object catch (e) {
      final failure = _classified(e);
      if (failure.code == '404') return null;
      throw failure;
    }
  }

  static FileTransferException _classified(Object e) {
    if (e is! StorageException) {
      return FileTransferException(
        FileTransferFailure.offline,
        '${e.runtimeType}',
      );
    }
    final status = _statusOf(e);
    final failure = switch (status) {
      null || 408 || 429 || >= 500 => FileTransferFailure.offline,
      401 || 403 => FileTransferFailure.noAccess,
      402 => FileTransferFailure.overPlan,
      _ => FileTransferFailure.refused,
    };
    return FileTransferException(failure, '${status ?? 'unknown'}');
  }

  /// The status that says what happened. Storage servers answer a missing
  /// or an existing file with 400 and put the real status in the body; the
  /// client reads the body of an upload's answer, but hands over that of a
  /// download as it came.
  static int? _statusOf(StorageException e) {
    final outer = int.tryParse(e.statusCode ?? '');
    try {
      final body = jsonDecode(e.message);
      if (body is Map) {
        return int.tryParse('${body['statusCode']}') ?? outer;
      }
    } on FormatException {
      // The message is text, so the client has read the body already.
    }
    return outer;
  }
}
