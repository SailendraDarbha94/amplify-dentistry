import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'appointment_messaging.dart';
import 'appointment_providers.dart';

/// Sends [kind] for [appointment] through [AppointmentMessenger] and returns
/// the line to show the user. Reads through the repositories rather than
/// stream providers: nothing on the calling page is guaranteed to keep the
/// clinic stream alive.
Future<String> sendAppointmentMessage(
  WidgetRef ref, {
  required AppointmentMessageKind kind,
  required Appointment appointment,
  required Patient patient,
}) async {
  final ctx = ref.read(actorContextProvider);
  final clinics = ref.read(clinicRepositoryProvider);
  final messenger = ref.read(appointmentMessengerProvider);
  final consentRepository = ref.read(consentRepositoryProvider);
  final clinic = await clinics.getClinic(ctx.clinicId);
  final provider = await clinics.getMember(appointment.providerId);
  if (clinic == null || provider == null) {
    return 'Dentist not found for this slot';
  }
  final outcome = await messenger.send(
    kind: kind,
    appointment: appointment,
    patient: patient,
    consents: await consentRepository.dataConsentsForPatient(patient.id),
    clinic: clinic,
    provider: provider,
  );
  if (!outcome.decision.allowed) {
    return sendDenialMessage(outcome.decision.reason);
  }
  if (outcome.queued) {
    return 'Queued for ${AppFormat.phone(outcome.log!.toPhone)}; the '
        'server sends it';
  }
  return outcome.sent
      ? 'WhatsApp opened for ${AppFormat.phone(outcome.log!.toPhone)}'
      : 'Could not open WhatsApp; logged as not sent';
}
