import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'import_strings.dart';

/// How far saving a list has come.
typedef ImportProgress = ({int done, int all});

/// Saves a checked list. It lives outside the page, so that leaving the page
/// (a tap on another tab) doesn't stop it half way, and so that a second
/// list can't start before the first is done.
class ImportRun extends Notifier<ImportProgress?> {
  /// Patients saved in one transaction. Small, so that the app stays usable
  /// and little is lost when it is closed half way.
  static const int batchSize = 25;

  @override
  ImportProgress? build() => null;

  /// Saves [patients] and answers how many were saved: fewer than all of
  /// them when saving stopped.
  Future<int> save(List<OldPatient> patients) async {
    if (state != null) throw StateError('An import is already running');
    final repository = ref.read(patientRepositoryProvider);
    final ctx = ref.read(actorContextProvider);
    var done = 0;
    state = (done: 0, all: patients.length);
    try {
      while (done < patients.length) {
        final batch = patients.skip(done).take(batchSize).toList();
        await repository.addOldPatients(
          ctx,
          batch,
          duesReason: ImportStrings.duesReason,
        );
        done += batch.length;
        state = (done: done, all: patients.length);
      }
    } on Object catch (error, stackTrace) {
      const Logger('patients.import')
          .error('import stopped', error: error, stackTrace: stackTrace);
    } finally {
      state = null;
    }
    return done;
  }
}

/// The list being saved; null when there is none.
final NotifierProvider<ImportRun, ImportProgress?> importRunProvider =
    NotifierProvider<ImportRun, ImportProgress?>(ImportRun.new);
