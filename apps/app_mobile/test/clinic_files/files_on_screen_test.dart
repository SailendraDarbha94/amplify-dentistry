/// What the dentist sees of the file copies: the account page's count, a
/// photo another phone took, and the run after each sync.
library;

import 'dart:async';
import 'dart:io';

import 'package:ampdent_core/ampdent_core.dart';
import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/clinic_files/clinic_file_backup.dart';
import 'package:ampdent_mobile/core/clinic_files/clinic_files_providers.dart';
import 'package:ampdent_mobile/core/clinic_files/file_strings.dart';
import 'package:ampdent_mobile/core/clinic_files/remote_file_store.dart';
import 'package:ampdent_mobile/core/clinic_link.dart' show LinkPhase;
import 'package:ampdent_mobile/core/providers.dart';
import 'package:ampdent_mobile/features/auth/file_backup_status.dart';
import 'package:ampdent_mobile/features/consent/consent_providers.dart';
import 'package:ampdent_mobile/features/consent/consent_service.dart';
import 'package:ampdent_mobile/features/notes/notes_providers.dart';
import 'package:ampdent_mobile/features/notes/photos/photo_detail_sheet.dart';
import 'package:ampdent_mobile/features/notes/photos/photo_gallery.dart';
import 'package:ampdent_mobile/features/notes/photos/photo_store.dart';
import 'package:ampdent_ui/ampdent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../cloud/cloud_test_support.dart';
import 'files_test_support.dart';

const _path = 'clinics/$testClinicId/patients/$testPatientId/images/p1.jpg';

/// A backup whose state a test sets, counting the runs asked for.
class _FakeBackup extends FileBackupNotifier {
  _FakeBackup(this.initial);

  final FileBackupState initial;
  int runs = 0;
  int retries = 0;

  @override
  FileBackupState build() => initial;

  @override
  Future<void> run() async => runs++;

  @override
  Future<void> retryRefused() async => retries++;

  @override
  Future<void> refresh() async {}

  FileBackupState get shown => state;
  set shown(FileBackupState value) => state = value;
}

/// A fetcher that answers what the test says and counts the asks.
class _FakeFetcher implements ClinicFileFetcher {
  _FakeFetcher(this.answer);

  Future<FileFetchOutcome> Function() answer;
  int asks = 0;

  @override
  Future<FileFetchOutcome> ensureHere(String storedPath, {String? sha256}) {
    asks++;
    return answer();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory store;

  setUpAll(() => initializeDateFormatting('en_IN'));
  setUp(() => store = Directory.systemTemp.createTempSync('ampdent-screen-'));
  tearDown(() => store.deleteSync(recursive: true));

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    required List<Override> overrides,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        ),
      ),
    );
    await settle(tester);
  }

  group('account page', () {
    Future<_FakeBackup> open(WidgetTester tester, FileBackupState state) async {
      final backup = _FakeBackup(state);
      await show(
        tester,
        const SingleChildScrollView(child: FileBackupStatus()),
        overrides: [
          remoteFileStoreProvider.overrideWithValue(MemoryFileStore()),
          fileBackupProvider.overrideWith(() => backup),
        ],
      );
      return backup;
    }

    testWidgets('it never claims a copy before it has looked', (tester) async {
      final backup = await open(tester, const FileBackupState());
      expect(find.text(FileStrings.checking), findsOneWidget);
      expect(find.text(FileStrings.allCopied), findsNothing);

      backup.shown = const FileBackupState(last: FileBackupReport(waiting: 3));
      await settle(tester);
      expect(find.text('3 only on this phone'), findsOneWidget);

      backup.shown = const FileBackupState(position: 2, total: 3);
      await settle(tester);
      expect(find.text('Copying 2 of 3'), findsOneWidget);

      backup.shown = const FileBackupState(last: FileBackupReport(copied: 3));
      await settle(tester);
      expect(find.text(FileStrings.allCopied), findsOneWidget);
    });

    testWidgets('refused files, photos kept here and a stop are all '
        'said', (tester) async {
      final backup = await open(
        tester,
        const FileBackupState(
          last: FileBackupReport(
            waiting: 1,
            refused: 2,
            photosKeptHere: 4,
            stoppedBy: FileTransferFailure.overPlan,
          ),
        ),
      );
      expect(find.text('7 only on this phone'), findsOneWidget);
      expect(find.text(FileStrings.photosKeptHere(4)), findsOneWidget);
      expect(
        find.byKey(const ValueKey('account-files-stopped')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('account-files-refused')));
      expect(backup.retries, 1);
    });
  });

  group('a photo another phone took', () {
    final image = photoRow('p1', _path, sha256: 'ab' * 32, kind: ImageKind.opg);

    List<Override> overrides(_FakeFetcher fetcher) => [
      photoStoreProvider.overrideWithValue(
        LocalPhotoStore(root: () async => store),
      ),
      clinicFileFetcherProvider.overrideWithValue(fetcher),
      patientImagesProvider(testPatientId)
          .overrideWith((ref) => Stream.value([image])),
      photoUseDataConsentProvider(testPatientId)
          .overrideWith((ref) => Stream.value(null)),
      notationProvider.overrideWithValue(ToothNotation.fdi),
    ];

    testWidgets('the gallery marks it and downloads nothing', (tester) async {
      final fetcher = _FakeFetcher(() async => FileFetchOutcome.here);
      await show(
        tester,
        const PhotoGallery(patientId: testPatientId),
        overrides: overrides(fetcher),
      );
      expect(find.byIcon(Icons.cloud_download_outlined), findsOneWidget);
      expect(fetcher.asks, 0);
    });

    testWidgets('opening it fetches it, then shows it', (tester) async {
      final answer = Completer<FileFetchOutcome>();
      final fetcher = _FakeFetcher(() => answer.future);
      await show(
        tester,
        PhotoDetailSheet(patientId: testPatientId, image: image),
        overrides: overrides(fetcher),
      );
      expect(find.text(FileStrings.fetching), findsOneWidget);
      expect(fetcher.asks, 1);

      writeFile(store, _path, jpeg(1));
      answer.complete(FileFetchOutcome.here);
      await settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text(FileStrings.fetching), findsNothing);
      tester.takeException(); // The fixture is not a picture that decodes.
    });

    testWidgets('it says why it cannot be shown and tries again', (
      tester,
    ) async {
      var outcome = FileFetchOutcome.unreachable;
      final fetcher = _FakeFetcher(() async => outcome);
      await show(
        tester,
        PhotoDetailSheet(patientId: testPatientId, image: image),
        overrides: overrides(fetcher),
      );
      expect(
        find.text(FileStrings.whyNotHere(FileFetchOutcome.unreachable)),
        findsOneWidget,
      );
      outcome = FileFetchOutcome.notCopiedYet;
      await tester.tap(find.byKey(const ValueKey('photo-fetch-again')));
      await settle(tester);
      expect(fetcher.asks, 2);
      expect(
        find.text(FileStrings.whyNotHere(FileFetchOutcome.notCopiedYet)),
        findsOneWidget,
      );
    });
  });

  test('a signature another phone took is fetched for the consent', () async {
    const path =
        'clinics/$testClinicId/patients/$testPatientId/'
        'signatures/s1.png';
    final remote = MemoryFileStore();
    final env = await AppTestEnv.open(
      withPatient: true,
      overrides: [
        appStoreDirectoryProvider.overrideWithValue(() async => store),
        signatureStoreProvider.overrideWithValue(
          FileSignatureStore(directory: store),
        ),
        remoteFileStoreProvider.overrideWithValue(remote),
      ],
    );
    addTearDown(env.close);
    final missing = env.container.listen(
      signatureBytesProvider(path).future,
      (_, _) {},
    );
    expect(await missing.read(), isNull);
    missing.close();
    await Future<void>.delayed(Duration.zero);

    remote.files['$testClinicId/$testPatientId/signatures/s1.png'] = png(5);
    expect(
      await env.container.read(signatureBytesProvider(path).future),
      png(5),
      reason: 'a miss is not remembered',
    );
  });

  group('two phones of one clinic', () {
    test('a photo and a signature reach the second phone', () async {
      final fake = FakeSupabase();
      final remote = MemoryFileStore();
      final overrides = [
        appStoreDirectoryProvider.overrideWithValue(() async => store),
        remoteFileStoreProvider.overrideWithValue(remote),
      ];
      final first = await openCloudEnv(
        fake,
        withPatient: true,
        overrides: overrides,
      );
      addTearDown(first.close);
      await signIn(first.container, fake);
      expect((await linkAsOwner(first.container)).phase, LinkPhase.linked);

      writeFile(store, _path, jpeg(1));
      await first.repos.clinical.addImage(testCtx, photoRow('p1', _path));
      await first.container.read(syncNowProvider)();
      await first.container.read(fileBackupProvider.notifier).run();
      final report = first.container.read(fileBackupProvider).last!;
      expect((report.copied, report.onlyHere), (1, 0));
      expect(fake.rows('image_records').single['file_path'], _path);

      final other = Directory.systemTemp.createTempSync('ampdent-phone-2-');
      addTearDown(() => other.deleteSync(recursive: true));
      final outcome = await ClinicFileFetcher(
        index: ClinicFileIndex(first.db),
        remote: remote,
        clinicId: testClinicId,
        root: () async => other,
      ).ensureHere('${fake.rows('image_records').single['file_path']}');
      expect(outcome, FileFetchOutcome.here);
      expect(File('${other.path}/$_path').readAsBytesSync(), jpeg(1));
    });

    test('no storage while signed out: nothing runs', () async {
      final env = await AppTestEnv.open(withPatient: true);
      addTearDown(env.close);
      expect(env.container.read(remoteFileStoreProvider), isNull);
      await env.container.read(fileBackupProvider.notifier).run();
      expect(env.container.read(fileBackupProvider).last, isNull);
    });
  });

  testWidgets('the copies run after a completed pull', (tester) async {
    final states = StreamController<SyncState>.broadcast();
    final backup = _FakeBackup(const FileBackupState());
    final env = await AppTestEnv.open(
      overrides: [
        syncStateProvider.overrideWith((ref) => states.stream),
        fileBackupProvider.overrideWith(() => backup),
      ],
    );
    addTearDown(env.close);
    await env.pumpApp(tester);
    states.add(const SyncState(status: SyncStatus.pushing));
    await settle(tester);
    states.add(const SyncState(status: SyncStatus.offline, error: 'x'));
    await settle(tester);
    expect(backup.runs, 0, reason: 'no pull has finished');

    final at = DateTime.utc(2026, 11, 2, 9);
    states.add(SyncState(lastPulledAt: at));
    await settle(tester);
    expect(backup.runs, 1);
    states.add(SyncState(lastPulledAt: at, pendingCount: 1));
    await settle(tester);
    expect(backup.runs, 1, reason: 'the same pull');
    states.add(SyncState(lastPulledAt: at.add(const Duration(minutes: 5))));
    await settle(tester);
    expect(backup.runs, 2);
    unawaited(states.close());
  });
}
