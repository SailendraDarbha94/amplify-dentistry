/// Temporary copies (README.md, "Where data lives"): the share staging
/// folder, shared generated files and the picker-copy discard, all against
/// scratch directories standing in for the temporary directory and the
/// store folder.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ampdent_mobile/core/share_files.dart';
import 'package:ampdent_mobile/core/temp_files.dart';
import 'package:flutter_test/flutter_test.dart';

const String _uuid = '3f2c8a10-5b7e-4c1d-9a6f-0e4b2d8c7a91';

void main() {
  late Directory scratch;
  late Directory temp;
  late Directory store;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('ampdent-temp-copies-');
    temp = Directory('${scratch.path}/cache')..createSync();
    store = Directory('${scratch.path}/store')..createSync();
  });
  tearDown(() => scratch.delete(recursive: true));

  Future<Directory> tempRoot() async => temp;
  Future<List<Directory>> roots() async => [temp];

  group('withStagingFolder', () {
    test('hands over a new empty folder and deletes it with its files after '
        'use', () async {
      late Directory staged;
      final result = await withStagingFolder((folder) async {
        staged = folder;
        expect(folder.listSync(), isEmpty);
        expect(uuidName.hasMatch(entryName(folder.path)), isTrue);
        File('${folder.path}/Record_P-0001.pdf').writeAsStringSync('%PDF-');
        return 42;
      }, root: tempRoot);

      expect(result, 42);
      expect(staged.existsSync(), isFalse);
      expect(temp.listSync(), isEmpty);
    });

    test('deletes the folder when the work throws', () async {
      await expectLater(
        withStagingFolder<void>((folder) async {
          File('${folder.path}/a.csv').writeAsStringSync('a,b');
          throw StateError('share failed');
        }, root: tempRoot),
        throwsStateError,
      );
      expect(temp.listSync(), isEmpty);
    });
  });

  group('shareGeneratedFiles', () {
    test(
      'the share sees real files under safe names; nothing is left',
      () async {
        final mimeTypes = <String, String?>{};
        final contents = <String, List<int>>{};
        String? sharedSubject;
        String? sharedText;
        await shareGeneratedFiles(
          [
            GeneratedFile(
              name: 'audit-2026-11-01-2026-11-16.csv',
              bytes: utf8.encode('a,b'),
              mimeType: 'text/csv',
            ),
            const GeneratedFile(
              name: 'Tax Invoice INV/2026-27/0001.pdf',
              bytes: [1, 2, 3],
              mimeType: 'application/pdf',
            ),
            const GeneratedFile(
              name: 'Tax Invoice INV/2026-27/0001.pdf',
              bytes: [4],
              mimeType: 'application/pdf',
            ),
          ],
          subject: 'Audit log export',
          text: '2 audit events',
          root: tempRoot,
          share: (files, {subject, text}) async {
            sharedSubject = subject;
            sharedText = text;
            for (final f in files) {
              expect(isInside(f.path, temp), isTrue);
              mimeTypes[entryName(f.path)] = f.mimeType;
              contents[entryName(f.path)] = File(f.path).readAsBytesSync();
            }
          },
        );

        expect(contents.keys, [
          'audit-2026-11-01-2026-11-16.csv',
          'Tax-Invoice-INV-2026-27-0001.pdf',
          '2-Tax-Invoice-INV-2026-27-0001.pdf',
        ]);
        expect(contents['audit-2026-11-01-2026-11-16.csv'], utf8.encode('a,b'));
        expect(mimeTypes['audit-2026-11-01-2026-11-16.csv'], 'text/csv');
        expect(contents['Tax-Invoice-INV-2026-27-0001.pdf'], [1, 2, 3]);
        expect(contents['2-Tax-Invoice-INV-2026-27-0001.pdf'], [4]);
        expect(
          mimeTypes['2-Tax-Invoice-INV-2026-27-0001.pdf'],
          'application/pdf',
        );
        expect(sharedSubject, 'Audit log export');
        expect(sharedText, '2 audit events');
        expect(
          temp.listSync(),
          isEmpty,
          reason: 'deleted once the sheet closed',
        );
      },
    );

    test('a failed share still deletes the staged file', () async {
      await expectLater(
        sharePdfBytes(
          Uint8List.fromList([37, 80, 68, 70]),
          fileName: 'Rx_ABC123.pdf',
          share: (files, {subject, text}) async {
            expect(File(files.single.path).existsSync(), isTrue);
            throw const FileSystemException('no share target');
          },
          root: tempRoot,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(temp.listSync(), isEmpty);
    });
  });

  test('safeFileName keeps one harmless path segment', () {
    expect(
      safeFileName('Record_P-0001_2026-11-16.pdf'),
      'Record_P-0001_2026-11-16.pdf',
    );
    expect(safeFileName('INV/2026-27/0001.pdf'), 'INV-2026-27-0001.pdf');
    expect(safeFileName('../../etc/passwd'), 'etc-passwd');
    expect(safeFileName('.hidden'), 'hidden');
    expect(safeFileName('..'), 'file');
    expect(safeFileName('', fallback: 'record.pdf'), 'record.pdf');
  });

  group('discardTemporaryCopy', () {
    test('deletes a camera shot in a temporary root', () async {
      final shot = File('${temp.path}/${_uuid}1234567.jpg')
        ..writeAsBytesSync([1]);

      expect(await discardTemporaryCopy(shot.path, roots: roots), isTrue);
      expect(shot.existsSync(), isFalse);
    });

    test('deletes a gallery copy and the <uuid>/ folder made for it', () async {
      final folder = Directory('${temp.path}/$_uuid')..createSync();
      final copy = File('${folder.path}/IMG_1234.jpg')..writeAsBytesSync([1]);

      expect(await discardTemporaryCopy(copy.path, roots: roots), isTrue);
      expect(folder.existsSync(), isFalse);
      expect(temp.listSync(), isEmpty);
    });

    test('keeps a <uuid>/ folder that still holds something, and any other '
        'folder', () async {
      final folder = Directory('${temp.path}/$_uuid')..createSync();
      final copy = File('${folder.path}/IMG_1.jpg')..writeAsBytesSync([1]);
      File('${folder.path}/IMG_1-original.jpg').writeAsBytesSync([2]);
      final other = Directory('${temp.path}/picks')..createSync();
      final second = File('${other.path}/IMG_2.jpg')..writeAsBytesSync([3]);

      expect(await discardTemporaryCopy(copy.path, roots: roots), isTrue);
      expect(await discardTemporaryCopy(second.path, roots: roots), isTrue);
      expect(folder.existsSync(), isTrue);
      expect(other.existsSync(), isTrue);
    });

    test('never deletes a file outside the temporary roots', () async {
      final original = File('${store.path}/clinics/c1/images/i1.jpg')
        ..createSync(recursive: true);
      final sibling = File('${scratch.path}/cache-other/IMG.jpg')
        ..createSync(recursive: true);
      final escape = '${temp.path}/../store/clinics/c1/images/i1.jpg';

      expect(await discardTemporaryCopy(original.path, roots: roots), isFalse);
      expect(await discardTemporaryCopy(sibling.path, roots: roots), isFalse);
      expect(await discardTemporaryCopy(escape, roots: roots), isFalse);
      expect(await discardTemporaryCopy(temp.path, roots: roots), isFalse);
      expect(original.existsSync(), isTrue);
      expect(sibling.existsSync(), isTrue);
      expect(temp.existsSync(), isTrue);
    });

    test('with no temporary directory nothing is deleted', () async {
      final shot = File('${temp.path}/image_picker_ABC.jpg')
        ..writeAsBytesSync([1]);

      expect(
        await discardTemporaryCopy(
          shot.path,
          roots: () async => throw const FileSystemException('no cache'),
        ),
        isFalse,
      );
      expect(shot.existsSync(), isTrue);
    });
  });

  test('paths compare with . and .. folded and links resolved', () {
    // iOS names the app container both /var/... and /private/var/...
    final alias = Link('${scratch.path}/alias')..createSync(temp.path);

    expect(isInside('${temp.path}/a/../b.jpg', temp), isTrue);
    expect(isInside('${temp.path}/../store/x.jpg', temp), isFalse);
    expect(isInside(temp.path, temp), isFalse, reason: 'strictly inside');
    expect(isInside('${alias.path}/x.jpg', temp), isTrue);
    expect(samePath(alias.path, temp.path), isTrue);
    expect(entryName('${temp.path}/share_plus/'), 'share_plus');
  });
}
