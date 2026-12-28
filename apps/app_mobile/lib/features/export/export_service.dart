/// Builds and shares record exports: the DCI-mandated patient record copy
/// (PDF) plus a complete JSON bundle and the patient's image files, or the
/// whole clinic as JSON. The repository call is what writes the `export`
/// audit event; this service only renders and hands files to the share
/// sheet. The generated files live in a staging folder that is deleted as
/// soon as the share sheet closes (`core/temp_files.dart`); the images are
/// shared from the store folder and stay there.
library;

import 'dart:convert';
import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_documents/ampdent_documents.dart';
import 'package:ampdent_mobile/core/temp_files.dart';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

/// One file handed to the share sheet.
@immutable
class ExportFile {
  /// Creates a file reference.
  const ExportFile({
    required this.path,
    required this.name,
    required this.mimeType,
  });

  /// Absolute path on disk. A generated file (PDF, JSON) is named [name]
  /// there, because the share sheet shows the receiver the name on disk.
  final String path;

  /// File name shown to the receiver.
  final String name;

  /// MIME type.
  final String mimeType;
}

/// Hands files to a share target (the system share sheet in production).
typedef ExportSharer = Future<void> Function(
  List<ExportFile> files, {
  required String subject,
  required String text,
});

/// What an export produced.
@immutable
class ExportOutcome {
  /// Creates an outcome.
  const ExportOutcome({
    required this.files,
    required this.summary,
    this.missingImages = const [],
  });

  /// Files shared, in order (PDF, JSON, then images). The generated ones were
  /// deleted when the share sheet closed; the images are the store's own.
  final List<ExportFile> files;

  /// One-line human summary, e.g. `Record PDF, JSON and 3 images`; names
  /// how many referenced images were not on this device.
  final String summary;

  /// Ids of image records whose file was not found on this device.
  final List<String> missingImages;
}

/// Summary line for a patient export.
String patientExportSummary({
  required int imageCount,
  required int missingCount,
}) {
  final base = imageCount == 0
      ? 'Record PDF and JSON'
      : 'Record PDF, JSON and $imageCount image${imageCount == 1 ? '' : 's'}';
  if (missingCount == 0) return base;
  return '$base ($missingCount image${missingCount == 1 ? '' : 's'} missing '
      'on this device)';
}

/// Absolute file for a stored image path (store-relative paths are rooted
/// at the photo store).
typedef ImageResolver = Future<File> Function(String filePath);

/// Shares through `share_plus`; completes when the share sheet closes, so
/// the staged files can be deleted right after (iOS reads them in place,
/// Android copies them first).
Future<void> shareWithSharePlus(
  List<ExportFile> files, {
  required String subject,
  required String text,
}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [
        for (final f in files)
          XFile(f.path, mimeType: f.mimeType, name: f.name),
      ],
      fileNameOverrides: [for (final f in files) f.name],
      subject: subject,
      text: text,
    ),
  );
}

/// MIME type from a file extension (images only; everything else is binary).
String mimeTypeForPath(String path) {
  final ext = path.contains('.')
      ? path.substring(path.lastIndexOf('.') + 1).toLowerCase()
      : '';
  return switch (ext) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'pdf' => 'application/pdf',
    'json' => 'application/json',
    'txt' => 'text/plain',
    _ => 'application/octet-stream',
  };
}

/// Encodes an export bundle; anything the entities do not already turn into
/// JSON falls back to `toString`.
String encodeBundleJson(Map<String, Object?> json) =>
    const JsonEncoder.withIndent('  ', _toEncodable).convert(json);

Object? _toEncodable(Object? value) {
  if (value is Money) return value.toJson();
  if (value is DateTime) return value.toUtc().toIso8601String();
  if (value is Enum) return value.name;
  return value.toString();
}

/// Orchestrates patient and clinic exports.
class ExportService {
  /// Creates the service. [loadFonts], [outputDirectory] and [share] are
  /// injectable so tests run without a device.
  const ExportService({
    required this.export,
    required this.clinics,
    required this.loadFonts,
    required this.outputDirectory,
    required this.share,
    required this.resolveImage,
    this.clock = DateTime.now,
  });

  /// Audited bundle source.
  final ExportRepository export;

  /// Clinic and member lookup for the letterhead.
  final ClinicRepository clinics;

  /// Resolves `ImageRecord.filePath` (store-relative) to a file on disk.
  final ImageResolver resolveImage;

  /// Loads the embedded PDF fonts.
  final Future<DocumentFonts> Function() loadFonts;

  /// Where generated files are staged: each export writes into a new folder
  /// here and deletes it once [share] returns (`shareStagingRoot` in
  /// production).
  final Future<Directory> Function() outputDirectory;

  /// Share target.
  final ExportSharer share;

  /// Clock; override in tests.
  final DateTime Function() clock;

  static const Logger _log = Logger('export');

  /// Exports one patient: PDF record copy, JSON bundle and image files. The
  /// repository writes the `export` audit event for the patient.
  Future<ExportOutcome> exportPatient(
    ActorContext ctx,
    String patientId,
  ) async {
    final now = clock();
    final bundle = await export.exportPatient(ctx, patientId);
    final clinic = await clinics.getClinic(ctx.clinicId);
    if (clinic == null) throw StateError('Clinic ${ctx.clinicId} not found');
    final dentist = await clinics.getMember(ctx.actorId);
    final fonts = await loadFonts();
    final theme = DocumentTheme(fonts: fonts, generatedAt: now);
    final histories = bundle.medicalHistories.toList()
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    final pdf = PatientRecordPdf(
      clinic: clinic,
      patient: bundle.patient,
      dentist: dentist,
      toothStates: bundle.toothStates,
      findings: bundle.findings,
      procedures: bundle.procedures,
      plans: bundle.treatmentPlans,
      invoices: bundle.invoices,
      payments: bundle.payments,
      prescriptions: bundle.prescriptions,
      consents: bundle.consents,
      notes: bundle.clinicalNotes,
      perioExams: bundle.perioExams,
      medicalHistory: histories.isEmpty ? null : histories.first,
      asOf: now,
      theme: theme,
    );
    return withStagingFolder((folder) async {
      final pdfName = safeFileName(
        pdf.suggestedFileName,
        fallback: 'record.pdf',
      );
      final pdfPath = '${folder.path}/$pdfName';
      await File(pdfPath).writeAsBytes(await pdf.build(), flush: true);
      final jsonName =
          'record-${safeFileName(bundle.patient.patientNumber, fallback: 'export')}.json';
      final jsonPath = '${folder.path}/$jsonName';
      await File(jsonPath)
          .writeAsString(encodeBundleJson(bundle.toJson()), flush: true);
      final files = <ExportFile>[
        ExportFile(path: pdfPath, name: pdfName, mimeType: 'application/pdf'),
        ExportFile(
          path: jsonPath,
          name: jsonName,
          mimeType: 'application/json',
        ),
      ];
      var imageCount = 0;
      final missing = <String>[];
      for (final image in bundle.images) {
        final file = await resolveImage(image.filePath);
        if (!file.existsSync()) {
          _log.warning('image ${image.id} missing on disk');
          missing.add(image.id);
          continue;
        }
        imageCount++;
        files.add(
          ExportFile(
            path: file.path,
            name: file.uri.pathSegments.last,
            mimeType: mimeTypeForPath(file.path),
          ),
        );
      }
      final summary = patientExportSummary(
        imageCount: imageCount,
        missingCount: missing.length,
      );
      await share(
        files,
        subject: 'Patient record ${bundle.patient.patientNumber}',
        text:
            'Record copy of ${bundle.patient.displayName} '
            '(${bundle.patient.patientNumber}) from ${clinic.name}. $summary.',
      );
      return ExportOutcome(
        files: files,
        summary: summary,
        missingImages: missing,
      );
    }, root: outputDirectory);
  }

  /// Exports everything the clinic holds as one JSON file, written while it
  /// is read so that neither the records nor the text are in memory whole.
  Future<ExportOutcome> exportClinic(ActorContext ctx) async {
    final now = clock();
    final clinic = await clinics.getClinic(ctx.clinicId);
    if (clinic == null) throw StateError('Clinic ${ctx.clinicId} not found');
    return withStagingFolder((folder) async {
      final name =
          'clinic-${safeFileName(clinic.name, fallback: 'export')}-${_stamp(now)}.json';
      final path = '${folder.path}/$name';
      final sink = File(path).openWrite();
      final ClinicExportCounts counts;
      try {
        counts = await export.writeClinic(ctx, (text) {
          sink.write(text);
          return sink.flush();
        });
      } finally {
        await sink.close();
      }
      final files = [
        ExportFile(path: path, name: name, mimeType: 'application/json'),
      ];
      final summary =
          '${counts.patients} patients, ${counts.auditEvents} audit events';
      await share(
        files,
        subject: 'Clinic export ${clinic.name}',
        text: 'Complete data export of ${clinic.name}: $summary.',
      );
      return ExportOutcome(files: files, summary: summary);
    }, root: outputDirectory);
  }

  static String _stamp(DateTime now) {
    final l = now.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}${two(l.month)}${two(l.day)}-${two(l.hour)}${two(l.minute)}';
  }
}
