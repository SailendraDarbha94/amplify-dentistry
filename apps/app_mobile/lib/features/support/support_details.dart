/// The lines a clinic can copy into a message so the maker knows which
/// build and system it is about, and which error reports still wait on the
/// phone. Everything here comes from the build or from `ErrorReport`, whose
/// fields hold no text from the app's data.
library;

import 'package:ampdent_mobile/core/error_reports/error_reporting.dart';
import 'package:intl/intl.dart';

/// `android`, `ios` or `other` as a word for people.
String systemName(String platform) => switch (platform) {
  'android' => 'Android',
  'ios' => 'iPhone',
  _ => platform,
};

/// App name, version and system, then one line per waiting error report:
/// its class, where it happened, how often and when last.
String appDetailsText({
  required String appName,
  required ErrorEnvironment environment,
  required List<ErrorReport> waiting,
}) {
  final day = DateFormat('d MMM yyyy', 'en_IN');
  final lines = [
    '$appName ${environment.appVersion}',
    '${systemName(environment.platform)}: ${environment.osVersion}',
    if (waiting.isNotEmpty) 'Error reports waiting: ${waiting.length}',
    for (final report in waiting)
      [
        '- ${report.errorType}',
        if (report.code != null) ' [${report.code}]',
        if (report.topFrame != null) ' at ${report.topFrame}',
        if (report.count > 1) ', ${report.count} times',
        ', ${day.format(report.lastAt.toLocal())}',
      ].join(),
  ];
  return lines.join('\n');
}
