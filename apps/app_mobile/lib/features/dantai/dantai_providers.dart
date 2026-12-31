import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/clinic_link.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/notes/medical_history_model.dart';
import 'package:ampdent_terminology/ampdent_terminology.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'listening_signal.dart';
import 'microphone.dart';
import 'supabase_dantai_backend.dart';

/// Where dictation is transcribed and drafted, or null when this phone
/// cannot reach it: the cloud is not configured, nobody is signed in, or
/// the phone is not linked to the clinic (the server knows the clinic by
/// the id the link confirmed). Tests override it with a fake.
final Provider<DantaiBackend?> dantaiBackendProvider = Provider<DantaiBackend?>(
  (ref) {
    final client = ref.watch(cloudClientProvider);
    final clinicId = ref.watch(currentClinicIdProvider);
    final signedIn = ref.watch(cloudAuthProvider.select((s) => s.isSignedIn));
    final linked =
        clinicId != null &&
        ref.watch(clinicLinkProvider.select((s) => s.isLinkedTo(clinicId)));
    if (client == null || !signedIn || !linked) return null;
    return SupabaseDantaiBackend(client);
  },
);

/// The microphone; tests override it with a fake.
final Provider<Microphone> microphoneProvider = Provider<Microphone>((ref) {
  final microphone = RecordMicrophone();
  ref.onDispose(microphone.dispose);
  return microphone;
});

/// How the phone says that the microphone turned itself off; tests
/// override it with a fake.
final Provider<ListeningSignal> listeningSignalProvider =
    Provider<ListeningSignal>((ref) => const PlatformListeningSignal());

/// The clinic's dantAI add-on: switch and this month's use, from
/// `get_dantai_status`. Null when the phone cannot reach the server
/// account (see [dantaiBackendProvider]).
final FutureProvider<DantaiStatus?> dantaiStatusProvider =
    FutureProvider.autoDispose<DantaiStatus?>((ref) async {
      final client = ref.watch(cloudClientProvider);
      final clinicId = ref.watch(currentClinicIdProvider);
      if (client == null ||
          clinicId == null ||
          ref.watch(dantaiBackendProvider) == null) {
        return null;
      }
      final result = await client.rpc<Object?>(
        'get_dantai_status',
        params: {'p_clinic': clinicId},
      );
      if (result is! Map) return DantaiStatus.off;
      return DantaiStatus.fromJson(result.cast<String, Object?>());
    });

/// What the server is told about a patient: age, sex and what the medical
/// history on file says. Never the name, phone number, address or patient
/// number.
PatientContext patientContextOf(
  Patient patient,
  MedicalHistory? history,
  DateTime now,
) {
  final onFile = MedicalHistoryDraft.fromHistory(history);
  return PatientContext(
    ageYears: patient.ageYears(now)?.floor(),
    sex: patient.sex,
    historyOnFile: history != null,
    conditions: [
      if (history != null)
        for (final key in medicalHistoryFieldKeys)
          if (onFile.isYes(key)) key,
    ],
    allergies: [for (final a in onFile.allergies) a.substance],
    medications: onFile.medications,
  );
}
