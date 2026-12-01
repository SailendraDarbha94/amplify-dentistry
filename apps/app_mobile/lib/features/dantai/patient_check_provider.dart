import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dantai_session.dart';

/// How the patient named in the dictation differs from the patient whose
/// file is open (by id), or null when they agree or nobody was named. It
/// is worked out on the phone: the server sends back the name and age it
/// heard, and the name on file is never sent anywhere.
final patientCheckProvider = FutureProvider.autoDispose
    .family<PatientMismatch?, String>((ref, patientId) async {
      final spoken = ref.watch(
        dantaiSessionProvider(patientId).select((s) => s.spoken),
      );
      if (spoken.isEmpty) return null;
      final patient = await ref
          .watch(patientRepositoryProvider)
          .getById(patientId);
      if (patient == null) return null;
      return patientMismatch(
        spoken,
        fileName: patient.displayName,
        fileAgeYears: patient.ageYears(ref.read(clockProvider)())?.floor(),
      );
    });
