/// Raises the build number in `pubspec.yaml` and in `appBuildVersion`
/// together. Run it in `apps/app_mobile` before every build that goes on a
/// clinic's phone:
///
///     dart run tool/next_build.dart          # 0.1.0+1 -> 0.1.0+2
///     dart run tool/next_build.dart 0.2.0    # 0.1.0+1 -> 0.2.0+2
///
/// The number only ever goes up. Android refuses to install a lower one over
/// a higher one, which also keeps an older build off a newer phone.
library;

import 'dart:io';

final RegExp _pubspecVersion = RegExp(
  r'^version: (\d+\.\d+\.\d+)\+(\d+)$',
  multiLine: true,
);
final RegExp _appVersion = RegExp(r"appBuildVersion = '[^']*';");

void main(List<String> args) {
  final pubspec = File('pubspec.yaml');
  final constant = File('lib/core/cloud_config.dart');
  if (!pubspec.existsSync() || !constant.existsSync()) {
    _fail('run this in apps/app_mobile');
  }
  final yaml = pubspec.readAsStringSync();
  final dart = constant.readAsStringSync();
  final now = _pubspecVersion.firstMatch(yaml);
  if (now == null) _fail('pubspec.yaml has no "version: x.y.z+n" line');
  if (!_appVersion.hasMatch(dart)) {
    _fail('lib/core/cloud_config.dart has no appBuildVersion');
  }
  if (args.length > 1 ||
      (args.isNotEmpty && !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(args.first))) {
    _fail('give at most one version name, such as 0.2.0');
  }
  final name = args.isEmpty ? now.group(1)! : args.first;
  final next = '$name+${int.parse(now.group(2)!) + 1}';
  pubspec.writeAsStringSync(
    yaml.replaceFirst(_pubspecVersion, 'version: $next'),
  );
  constant.writeAsStringSync(
    dart.replaceFirst(_appVersion, "appBuildVersion = '$next';"),
  );
  stdout.writeln('${now.group(1)}+${now.group(2)} -> $next');
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}
