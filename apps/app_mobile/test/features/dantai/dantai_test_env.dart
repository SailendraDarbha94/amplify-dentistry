/// Harness for the dantAI tests: an in-memory database with a clinic, an
/// owner dentist and an adult patient, a fake microphone fed with
/// synthetic audio, a fake backend, and a router over the patient,
/// notes, prescription and dantAI routes.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/core/session.dart';
import 'package:ampdent_mobile/features/dantai/dantai_providers.dart';
import 'package:ampdent_mobile/features/dantai/dictation_store.dart';
import 'package:ampdent_mobile/features/dantai/microphone.dart';
import 'package:ampdent_mobile/features/dantai/routes.dart';
import 'package:ampdent_mobile/features/notes/routes.dart';
import 'package:ampdent_mobile/features/patients/routes.dart';
import 'package:ampdent_mobile/features/prescriptions/routes.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../feature_test_env.dart';

export '../feature_test_env.dart'
    show
        settle,
        testClinicId,
        testCtx,
        testDentistId,
        testNow,
        testPatient,
        testPatientId;

const int _rate = 16000;

/// 16-bit mono PCM: syllables of a tone (speech stand-in) or near silence.
Uint8List pcm(int ms, {required bool speech}) {
  final data = ByteData(_rate * ms ~/ 1000 * 2);
  for (var i = 0; i < data.lengthInBytes ~/ 2; i++) {
    final voiced = speech && (i * 1000 ~/ _rate) % 280 < 220;
    final v = voiced ? 8000 * math.sin(2 * math.pi * 300 * i / _rate) : 0;
    data.setInt16(i * 2, v.round() + (i % 7) - 3, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// A sentence: a short lead-in, speech, then a pause long enough to end
/// the clip.
List<Uint8List> sentence({int ms = 1500}) => [
  pcm(300, speech: false),
  pcm(ms, speech: true),
  pcm(1200, speech: false),
];

/// A microphone the test speaks into.
class FakeMicrophone implements Microphone {
  /// Whether the user allows recording.
  bool permission = true;

  /// Times the microphone was started and stopped.
  int starts = 0;
  int stops = 0;

  StreamController<Uint8List>? _controller;

  /// Whether it is on.
  bool get isOn => _controller != null && !_controller!.isClosed;

  /// Feeds audio to the listener.
  void speak(Iterable<Uint8List> chunks) => chunks.forEach(_controller!.add);

  @override
  Future<bool> requestPermission() async => permission;

  @override
  Future<Stream<Uint8List>> start() async {
    starts++;
    final controller = StreamController<Uint8List>();
    _controller = controller;
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    final controller = _controller;
    if (controller == null || controller.isClosed) return;
    stops++;
    unawaited(controller.close());
  }

  @override
  Future<void> dispose() async {}
}

/// A backend that answers from scripts and records what it was sent.
class FakeBackend implements DantaiBackend {
  /// Text returned for each clip, in order; empty once used up.
  final List<String> heard = [];

  /// Drafts returned for each request, in order; the last one repeats.
  final List<DraftResult> drafts = [];

  /// Thrown by the next transcribe call, once.
  DantaiException? failNextClip;

  /// Thrown by the next draft call, once.
  DantaiException? failNextDraft;

  /// Clips and requests received.
  final List<SpeechClip> clips = [];
  final List<DraftRequest> requests = [];

  @override
  Future<Transcription> transcribe(SpeechClip clip) async {
    final failure = failNextClip;
    if (failure != null) {
      failNextClip = null;
      throw failure;
    }
    clips.add(clip);
    return Transcription(
      text: heard.isEmpty ? '' : heard.removeAt(0),
      languageCode: 'en-IN',
    );
  }

  @override
  Future<DraftResult> draft(DraftRequest request) async {
    final failure = failNextDraft;
    if (failure != null) {
      failNextDraft = null;
      throw failure;
    }
    requests.add(request);
    if (drafts.isEmpty) return const DraftResult(draft: CaseDraft());
    return drafts.length == 1 ? drafts.first : drafts.removeAt(0);
  }
}

/// In-memory database, fakes, container and router.
class DantaiTestEnv {
  DantaiTestEnv._(
    this.db, {
    required bool withBackend,
    DantaiStatus? status,
    DictationStore? store,
    DateTime Function()? clock,
  }) : repos = DriftRepositories(db),
       store = store ?? MemoryDictationStore(),
       _withBackend = withBackend,
       _status = status {
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        dictationStoreProvider.overrideWithValue(this.store),
        initialSessionProvider.overrideWithValue(
          const AppSession(
            deviceId: testDeviceId,
            clinicId: testClinicId,
            memberId: testDentistId,
          ),
        ),
        clockProvider.overrideWithValue(clock ?? () => testNow),
        dantaiBackendProvider.overrideWithValue(withBackend ? backend : null),
        microphoneProvider.overrideWithValue(microphone),
        // The status is the server's; tests supply it.
        dantaiStatusProvider.overrideWith((ref) async => status),
      ],
    );
    // The app shell keeps the acting member loaded; the prescription page
    // reads it when issuing.
    container.listen(currentMemberProvider, (_, _) {});
    router = GoRouter(
      initialLocation: '/patients/$testPatientId',
      routes: [
        ...patientsRoutes,
        ...notesRoutes,
        ...prescriptionsRoutes,
        ...dantaiRoutes,
        ...dantaiHomeRoutes,
        ...dantaiSettingsRoutes,
      ],
    );
  }

  /// The open database.
  final AppDatabase db;

  /// Repositories over [db].
  final DriftRepositories repos;

  /// Where unapproved dictations wait; what a phone keeps in its store
  /// folder.
  final DictationStore store;

  final bool _withBackend;
  final DantaiStatus? _status;

  /// The app closed and opened again: the same database and the same kept
  /// dictations, everything in memory gone (new providers, a new router, a
  /// microphone that is off and a backend with nothing scripted). [clock]
  /// is the time of the new launch.
  DantaiTestEnv restart({DateTime Function()? clock}) {
    container.dispose();
    return DantaiTestEnv._(
      db,
      withBackend: _withBackend,
      status: _status,
      store: store,
      clock: clock,
    );
  }

  /// The fakes.
  final FakeMicrophone microphone = FakeMicrophone();
  final FakeBackend backend = FakeBackend();

  /// Riverpod container with the app overrides.
  late final ProviderContainer container;

  /// Router over the routes dantAI touches.
  late final GoRouter router;

  /// Opens a fresh environment with a clinic, the owner dentist and the
  /// adult patient (a woman of 36 at [testNow]). Without [withBackend] the
  /// phone has no clinic account, as on an offline install. [status] is
  /// what the server reports for the add-on.
  static Future<DantaiTestEnv> open({
    bool withBackend = true,
    DantaiStatus? status,
    DictationStore? store,
  }) async {
    await initializeDateFormatting('en_IN');
    final db = AppDatabase.inMemory(seedOnOpen: false);
    final repos = DriftRepositories(db);
    await repos.clinics.createClinic(testCtx, testClinic());
    await repos.clinics.upsertMember(testCtx, testDentist());
    await repos.patients.upsert(
      testCtx,
      testPatient(
        patientNumber: await repos.clinics.nextPatientNumber(testCtx),
      ),
    );
    return DantaiTestEnv._(
      db,
      withBackend: withBackend,
      status: status,
      store: store,
    );
  }

  /// Matched location of the top-most route.
  String get location =>
      router.routerDelegate.currentConfiguration.last.matchedLocation;

  /// Pumps the app on a 360 x 800 surface.
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: AppStringsScope(
          strings: AppStrings.en,
          child: MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: router,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('en', 'IN'), Locale('en')],
            debugShowCheckedModeBanner: false,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// Releases the container and database.
  Future<void> close() async {
    container.dispose();
    await db.close();
  }
}

/// Lets queued stream events and futures run (for tests without a widget
/// tree).
Future<void> flush([int turns = 12]) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
