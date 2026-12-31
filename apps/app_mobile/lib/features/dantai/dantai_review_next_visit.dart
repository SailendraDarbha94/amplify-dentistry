import 'dart:async';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_mobile/core/formatting.dart';
import 'package:ampdent_mobile/features/prescriptions/rx_model.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'dantai_strings.dart';

/// The booking the review page offers for a next visit the dentist
/// dictated: the day worked out on the phone, and where the booking form
/// opens. dantAI books nothing: the form opens filled in, shows what the
/// slot collides with, and the dentist books there or backs out.
@immutable
class NextVisitOffer {
  /// Creates an offer.
  const NextVisitOffer({required this.visit, required this.startsAt});

  /// The offer for [visit]; null when no next visit was said or no day
  /// fits it.
  ///
  /// The day is counted from the phone's own date, the one the appointment
  /// book shows, on the day it was dictated: [dictatedAt] for a dictation
  /// the phone kept from an earlier day, else [now]. "After one week" said
  /// on Friday is Friday's week also when it is approved on Monday. A day
  /// that has gone by since is not offered; the words are in the note. The
  /// form opens at the present time of day: a patient seen at 11:15 is
  /// offered 11:15 a week on, for the dentist to move.
  static NextVisitOffer? of(
    DictatedNextVisit? visit, {
    required DateTime now,
    DateTime? dictatedAt,
  }) {
    final local = now.toLocal();
    final day = visit?.dateAfter((dictatedAt ?? now).toLocal());
    if (visit == null || day == null) return null;
    if (day.isBefore(DateTime.utc(local.year, local.month, local.day))) {
      return null;
    }
    return NextVisitOffer(
      visit: visit,
      startsAt: DateTime(
        day.year,
        day.month,
        day.day,
        local.hour,
        local.minute,
      ),
    );
  }

  /// The next visit as dictated.
  final DictatedNextVisit visit;

  /// The start the booking form opens with, in the phone's time.
  final DateTime startsAt;

  /// The booking form for [patientId], with the start and, when the dentist
  /// said one, the reason filled in.
  String location(String patientId) => Uri(
    path: '/schedule/new',
    queryParameters: {
      'patientId': patientId,
      'at': startsAt.toIso8601String(),
      'reason': ?visit.reason,
    },
  ).toString();
}

/// The next visit on the review page: the day, the dentist's own words for
/// it and a tick. Ticked, the booking form opens with that day once the
/// review is approved. Test key: `dantai-next-visit`.
class NextVisitCard extends StatelessWidget {
  /// Creates the card.
  const NextVisitCard({
    super.key,
    required this.offer,
    required this.included,
    required this.onChanged,
    this.afterPrescription = false,
  });

  /// The offer.
  final NextVisitOffer offer;

  /// Whether the booking form opens after approval.
  final bool included;

  /// Called when the tick changes.
  final ValueChanged<bool> onChanged;

  /// Whether the prescription page opens first, the booking form under it.
  final bool afterPrescription;

  @override
  Widget build(BuildContext context) {
    final visit = offer.visit;
    final reason = visit.reason;
    return SectionCard(
      title: DantaiStrings.nextVisitSection,
      subtitle: afterPrescription
          ? DantaiStrings.nextVisitHintAfterRx
          : DantaiStrings.nextVisitHint,
      child: CheckboxListTile(
        key: const ValueKey('dantai-next-visit'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: included,
        onChanged: (v) => onChanged(v ?? false),
        title: Text(
          '${AppFormat.weekdayDate(offer.startsAt)} ${offer.startsAt.year}',
        ),
        subtitle: visit.said.isEmpty && reason == null
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (visit.said.isNotEmpty)
                    Text(DantaiStrings.nextVisitSaid(visit.said)),
                  if (reason != null)
                    Text(DantaiStrings.nextVisitReason(reason)),
                ],
              ),
      ),
    );
  }
}

/// Leaves the review page after an approval: for the prescription page when
/// lines are carried there ([rx]), for the booking form when a next visit is
/// ticked ([booking], its address), and with both, the prescription first
/// and the booking form waiting under it. With neither, back to the patient.
Future<void> leaveReview(
  BuildContext context, {
  required String patientId,
  required RxDraft? rx,
  required String? booking,
}) async {
  final prescribe = '/patients/$patientId/prescriptions/new';
  if (rx != null && booking != null) {
    await openOver(
      GoRouter.of(context),
      under: booking,
      over: prescribe,
      extra: rx,
    );
  } else if (rx != null) {
    context.pushReplacement(prescribe, extra: rx);
  } else if (booking != null) {
    context.pushReplacement(booking);
  } else if (context.canPop()) {
    context.pop();
  } else {
    context.pushReplacement('/patients/$patientId');
  }
}

/// Puts [under] in the place of the page on show and opens [over] above
/// it, so that closing [over] leaves [under] waiting. The second step waits
/// for the router to take in the first: a page opened in the same breath
/// would be worked out from the pages as they were before.
Future<void> openOver(
  GoRouter router, {
  required String under,
  required String over,
  Object? extra,
}) async {
  final delegate = router.routerDelegate;
  final replaced = Completer<void>();
  void onChange() {
    if (!replaced.isCompleted) replaced.complete();
  }

  delegate.addListener(onChange);
  unawaited(router.pushReplacement<void>(under));
  await replaced.future.timeout(const Duration(seconds: 1), onTimeout: () {});
  delegate.removeListener(onChange);
  unawaited(router.push<void>(over, extra: extra));
}
