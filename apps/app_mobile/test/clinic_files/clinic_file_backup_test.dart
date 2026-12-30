/// Copying a clinic's files off the phone and getting them back on another
/// one (`lib/core/clinic_files/`), on real files in a scratch folder.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_documents/ampdent_documents.dart' show sha256Hex;
import 'package:ampdent_mobile/core/clinic_files/clinic_file_backup.dart';
import 'package:ampdent_mobile/core/clinic_files/remote_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_env.dart';
import 'files_test_support.dart';

const _folder = 'clinics/$testClinicId/patients/$testPatientId';
const _object = '$testClinicId/$testPatientId';

void main() {
  late AppTestEnv env;
  late Directory store;
  late MemoryFileStore remote;
  late ClinicFileIndex index;

  setUp(() async {
    env = await AppTestEnv.open(withPatient: true);
    store = await Directory.systemTemp.createTemp('ampdent-files-');
    remote = MemoryFileStore();
    index = ClinicFileIndex(env.db);
  });
  tearDown(() async {
    await env.close();
    await store.delete(recursive: true);
  });

  ClinicFileBackup backup({
    bool includePhotos = true,
    bool Function()? stillAllowed,
  }) => ClinicFileBackup(
    index: index,
    remote: remote,
    clinicId: testClinicId,
    root: () async => store,
    includePhotos: includePhotos,
    stillAllowed: stillAllowed ?? () => true,
  );

  ClinicFileFetcher fetcher({bool online = true}) => ClinicFileFetcher(
    index: index,
    remote: online ? remote : null,
    clinicId: testClinicId,
    root: () async => store,
  );

  Future<void> addPhoto(String id, Uint8List bytes, {bool here = true}) async {
    final path = '$_folder/images/$id.jpg';
    if (here) writeFile(store, path, bytes);
    await env.repos.clinical.addImage(
      testCtx,
      photoRow(id, path, sha256: sha256Hex(bytes)),
    );
  }

  Future<void> addSignature(String id, {bool here = true}) async {
    final path = '$_folder/signatures/$id.png';
    if (here) writeFile(store, path, png(1));
    await env.repos.consents.recordConsent(testCtx, consentRow(id, path));
  }

  Future<void> addScan(String id) async {
    writeFile(store, 'licences/$id-1.jpg', jpeg(7));
    await env.repos.compliance.upsertLicence(
      testCtx,
      licenceRow(id, 'licences/$id-1.jpg'),
    );
  }

  group('copying', () {
    test('signatures go first, then scans, then photos, small first', () async {
      await addPhoto('big', jpeg(1, size: 5000));
      await addPhoto('small', jpeg(2, size: 100));
      await addScan('l1');
      await addSignature('s1');

      final seen = <(int, int)>[];
      final report = await backup().run(
        onProgress: (position, total) => seen.add((position, total)),
      );

      expect(remote.puts, [
        '$_object/signatures/s1.png',
        '$testClinicId/licences/l1-1.jpg',
        '$_object/images/small.jpg',
        '$_object/images/big.jpg',
      ]);
      expect(remote.files['$_object/images/big.jpg'], jpeg(1, size: 5000));
      expect(seen, [(1, 4), (2, 4), (3, 4), (4, 4)]);
      expect((report.copied, report.onlyHere), (4, 0));
      expect(report.stoppedBy, isNull);
    });

    test('what was copied is not sent again', () async {
      await addSignature('s1');
      await backup().run();
      remote.puts.clear();
      final report = await backup().run();
      expect(remote.puts, isEmpty);
      expect((report.copied, report.waiting), (0, 0));
    });

    test('a dropped connection stops the run; the next one goes on', () async {
      await addSignature('s1');
      await addPhoto('p1', jpeg(1));
      await addPhoto('p2', jpeg(2, size: 90));
      remote.failWhere = (name) =>
          name.contains('/images/') ? FileTransferFailure.offline : null;

      final first = await backup().run();
      expect(first.stoppedBy, FileTransferFailure.offline);
      expect((first.copied, first.waiting), (1, 2));
      expect(remote.puts, hasLength(2), reason: 'the second photo not tried');

      remote
        ..failWhere = null
        ..puts.clear();
      final second = await backup().run();
      expect((second.copied, second.onlyHere), (2, 0));
      expect(remote.puts, hasLength(2), reason: 'the signature is not resent');
    });

    test('one refused file is set aside and the rest go on', () async {
      await addPhoto('p1', jpeg(1));
      await addPhoto('p2', jpeg(2, size: 90));
      remote.failWhere = (name) =>
          name.endsWith('p1.jpg') ? FileTransferFailure.refused : null;

      final first = await backup().run();
      expect(first.stoppedBy, isNull);
      expect((first.copied, first.waiting, first.refused), (1, 0, 1));

      remote.puts.clear();
      final second = await backup().run();
      expect(remote.puts, isEmpty, reason: 'not sent after every sync');
      expect((second.refused, second.onlyHere), (1, 1));

      remote.failWhere = null;
      await index.clearRefused();
      final third = await backup().run();
      expect((third.copied, third.onlyHere), (1, 0));
    });

    test('a file that is not the one its row describes is not sent', () async {
      await addPhoto('p1', jpeg(1));
      writeFile(store, '$_folder/images/p1.jpg', jpeg(9));
      final report = await backup().run();
      expect(remote.puts, isEmpty);
      expect(report.refused, 1);
    });

    test('files taken on another phone are not waiting here', () async {
      await addPhoto('p1', jpeg(1), here: false);
      await addSignature('s1', here: false);
      final report = await backup().survey();
      expect(report.onlyHere, 0);
    });

    test('nothing outside the store folders is ever read', () async {
      writeFile(store, 'ampdent.db.sqlite', jpeg(1));
      for (final (i, path) in [
        'ampdent.db.sqlite',
        'clinics/../ampdent.db.sqlite',
        '${store.path}/ampdent.db.sqlite',
      ].indexed) {
        await env.repos.clinical.addImage(testCtx, photoRow('x$i', path));
      }
      final report = await backup().run();
      expect(remote.puts, isEmpty);
      expect(report.onlyHere, 0);
    });

    test('a sign-out between two files stops the run', () async {
      await addPhoto('p1', jpeg(1));
      await addPhoto('p2', jpeg(2, size: 90));
      final report = await backup(stillAllowed: () => remote.puts.isEmpty)
          .run();
      expect(remote.puts, hasLength(1));
      expect((report.copied, report.waiting), (1, 1));
    });

    test('with photo copies off, signatures still go and photos are '
        'counted', () async {
      await addSignature('s1');
      await addPhoto('p1', jpeg(1));
      final report = await backup(includePhotos: false).run();
      expect(remote.puts, ['$_object/signatures/s1.png']);
      expect((report.photosKeptHere, report.onlyHere), (1, 1));
    });

    test('an early build\'s absolute path is still found and copied', () async {
      writeFile(store, 'signatures/old.png', png(3));
      await env.repos.consents.recordConsent(
        testCtx,
        consentRow('old', '/gone/container/Documents/signatures/old.png'),
      );
      await backup().run();
      expect(remote.files.keys, ['$testClinicId/signatures/old.png']);
    });

    test('nothing is deleted or changed on the phone', () async {
      await addPhoto('p1', jpeg(1));
      await addSignature('s1');
      await backup().run();
      expect(
        File('${store.path}/$_folder/images/p1.jpg').readAsBytesSync(),
        jpeg(1),
      );
      expect(
        File('${store.path}/$_folder/signatures/s1.png').existsSync(),
        isTrue,
      );
    });
  });

  group('getting a file another phone took', () {
    const path = '$_folder/images/p1.jpg';

    test('it comes down once and stays', () async {
      remote.files['$_object/images/p1.jpg'] = jpeg(1);
      final f = fetcher();
      expect(
        await f.ensureHere(path, sha256: sha256Hex(jpeg(1))),
        FileFetchOutcome.here,
      );
      expect(File('${store.path}/$path').readAsBytesSync(), jpeg(1));
      expect(await f.ensureHere(path), FileFetchOutcome.here);
      expect(remote.gets, hasLength(1));
      expect(File('${store.path}/$path.part').existsSync(), isFalse);

      await env.repos.clinical.addImage(testCtx, photoRow('p1', path));
      await backup().run();
      expect(remote.puts, isEmpty, reason: 'a fetched file is not sent back');
    });

    test('two askers share one download', () async {
      remote.files['$_object/images/p1.jpg'] = jpeg(1);
      final f = fetcher();
      final both = await Future.wait([f.ensureHere(path), f.ensureHere(path)]);
      expect(both, everyElement(FileFetchOutcome.here));
      expect(remote.gets, hasLength(1));
    });

    test('a copy that does not match the row is not kept', () async {
      remote.files['$_object/images/p1.jpg'] = jpeg(2);
      expect(
        await fetcher().ensureHere(path, sha256: sha256Hex(jpeg(1))),
        FileFetchOutcome.damaged,
      );
      expect(File('${store.path}/$path').existsSync(), isFalse);
    });

    test(
      'not copied yet, no connection and signed out are told apart',
      () async {
        expect(await fetcher().ensureHere(path), FileFetchOutcome.notCopiedYet);
        remote.failWhere = (_) => FileTransferFailure.offline;
        expect(await fetcher().ensureHere(path), FileFetchOutcome.unreachable);
        expect(
          await fetcher(online: false).ensureHere(path),
          FileFetchOutcome.unreachable,
        );
      },
    );

    test('a row cannot make this phone write outside the store', () async {
      for (final bad in ['clinics/../evil.jpg', '../evil.jpg', '/tmp/evil']) {
        await fetcher().ensureHere(bad);
      }
      expect(remote.gets, isEmpty);
      expect(store.listSync(), isEmpty);
    });
  });
}
