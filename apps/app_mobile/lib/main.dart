import 'dart:async';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;

import 'core/app_shell.dart';
import 'core/app_store.dart';
import 'core/cloud_auth.dart';
import 'core/cloud_lifecycle.dart';
import 'core/device_session_storage.dart';
import 'core/device_vault.dart';
import 'core/error_reports/error_reporting.dart';
import 'core/logging.dart';
import 'core/orphaned_session.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/session.dart';
import 'core/temp_sweep.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything can fail: from here on an error becomes a report with
  // no text in it (README.md, "Error reports").
  final errors = installErrorReporting();
  installLogging(onError: errors.recordLogged);
  await initializeDateFormatting('en_IN');
  // The store folder first: it moves an older build's files out of the
  // documents directory before anything opens them (README.md, "Phone
  // backups").
  final store = await resolveAppStore();
  // Temporary copies a share, a pick or an earlier build left behind (README
  // "Where data lives"); runs alongside the launch and never in the store.
  unawaited(sweepTemporaryCopiesAtLaunch(store: store.directory));
  // Reports wait in the store folder until they can be sent.
  unawaited(
    errors.attachStore(FileErrorReportStore(() async => store.directory)),
  );
  final db = AppDatabase.open(databaseName, directory: appStoreDirectory);
  const config = CloudConfig.fromEnvironment();
  const vault = PlatformDeviceVault();
  // Before the session is bootstrapped and before Supabase reads the stored
  // session: a copied database gets a new device id, and a session that
  // outlived its database is dropped (README.md, "Phone backups").
  final cloudAllowed = await guardStoredSession(
    db: db,
    vault: vault,
    config: config,
    databaseExisted: store.databaseExisted,
  );
  final session = await bootstrapSession(db);
  final client = cloudAllowed ? await connectCloud(config, vault) : null;
  if (client != null) sendErrorReportsThrough(errors, client);
  final continueOffline = await readContinueOffline(db);
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialSessionProvider.overrideWithValue(session),
        cloudConfigProvider.overrideWithValue(config),
        cloudClientProvider.overrideWithValue(client),
        initialContinueOfflineProvider.overrideWithValue(continueOffline),
        errorReporterProvider.overrideWithValue(errors),
      ],
      child: const AmpDentApp(),
    ),
  );
}

/// Initialises `supabase_flutter` (session persistence, auth refresh) when
/// [config] names a project; returns null, and the app runs offline-only,
/// when it does not. Only the anon key is used here. The session and the
/// PKCE verifier live in [vault], never in shared preferences
/// (core/device_session_storage.dart).
Future<SupabaseClient?> connectCloud(
  CloudConfig config,
  DeviceVault vault,
) async {
  if (!config.isConfigured) {
    const Logger('cloud').info('no SUPABASE_URL; running offline-only');
    return null;
  }
  try {
    await Supabase.initialize(
      url: config.url,
      publishableKey: config.anonKey,
      authOptions: deviceAuthOptions(config, vault),
    );
    const Logger('cloud').info('connected to ${config.projectRef}');
    return Supabase.instance.client;
  } on Object catch (e, st) {
    const Logger('cloud')
        .error('Supabase init failed: ${e.runtimeType}', stackTrace: st);
    return null;
  }
}

/// Root widget: theme, localisation and router. The first-run gate lives in
/// the router redirect (no clinic -> `/onboarding`).
class AmpDentApp extends ConsumerWidget {
  /// Creates the app.
  const AmpDentApp({super.key});

  /// Locales the app ships with; English (India) first.
  static const List<Locale> supportedLocales = [
    Locale('en', 'IN'),
    Locale('en'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return AppStringsScope(
      strings: AppStrings.en,
      child: CloudLifecycle(
        child: MaterialApp.router(
          title: AppStrings.en.appName,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          routerConfig: router,
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          locale: supportedLocales.first,
          supportedLocales: supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          debugShowCheckedModeBanner: false,
        ),
      ),
    );
  }
}
