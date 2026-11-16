import 'dart:io';

import 'package:ampdent_data/ampdent_data.dart';
import 'package:ampdent_mobile/core/app_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// [openAppStore]: the store folder and the one-time move of an older
/// build's files out of the documents directory (README.md, "Phone
/// backups").
void main() {
  late Directory sandbox;
  late Directory support;
  late Directory documents;
  final dbFile = AppDatabase.fileName(databaseName);

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('app-store-');
    support = Directory('${sandbox.path}/Library/Application Support')
      ..createSync(recursive: true);
    documents = Directory('${sandbox.path}/Documents')..createSync();
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  Future<AppStore> open({
    StoreMove? move,
    Future<Directory> Function()? supportDir,
  }) {
    Future<Directory> supportRoot() async => support;
    Future<Directory> documentsRoot() async => documents;
    return move == null
        ? openAppStore(
            support: supportDir ?? supportRoot,
            legacy: documentsRoot,
          )
        : openAppStore(
            support: supportDir ?? supportRoot,
            legacy: documentsRoot,
            move: move,
          );
  }

  /// A move that fails for paths ending in [suffix] and renames the rest.
  StoreMove failingFor(String suffix) => (entity, to) {
    if (entity.path.endsWith(suffix)) {
      throw FileSystemException('denied', entity.path);
    }
    return entity.rename(to);
  };

  Directory store() => Directory('${support.path}/$appStoreFolder');

  void write(Directory dir, String relative, [String content = 'x']) =>
      File('${dir.path}/$relative')
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  String read(Directory dir, String relative) =>
      File('${dir.path}/$relative').readAsStringSync();

  bool has(Directory dir, String relative) =>
      FileSystemEntity.typeSync('${dir.path}/$relative') !=
      FileSystemEntityType.notFound;

  test('the database file is the one drift_flutter opens', () {
    expect(dbFile, 'ampdent.db.sqlite');
  });

  test('a fresh install gets an empty store folder', () async {
    final opened = await open();

    expect(opened.directory.path, store().path);
    expect(opened.directory.existsSync(), isTrue);
    expect(opened.databaseExisted, isFalse);
    expect(opened.leftBehind, isEmpty);
  });

  test('moves the database and every file folder in', () async {
    write(documents, dbFile, 'db');
    write(documents, 'clinics/c1/patients/p1/images/i1.jpg', 'jpg');
    write(documents, 'clinics/c1/patients/p1/signatures/s1.png', 'png');
    write(documents, 'licences/l1-1700000000000.jpg', 'scan');
    write(documents, 'signatures/s0.png', 'old png');
    write(documents, 'unrelated.txt', 'keep');

    final opened = await open();
    final root = opened.directory;

    expect(root.path, store().path);
    expect(opened.databaseExisted, isTrue);
    expect(opened.leftBehind, isEmpty);
    expect(read(root, dbFile), 'db');
    expect(read(root, 'clinics/c1/patients/p1/images/i1.jpg'), 'jpg');
    expect(read(root, 'clinics/c1/patients/p1/signatures/s1.png'), 'png');
    expect(read(root, 'licences/l1-1700000000000.jpg'), 'scan');
    expect(read(root, 'signatures/s0.png'), 'old png');
    expect(documents.listSync().map((e) => e.path.split('/').last), [
      'unrelated.txt',
    ], reason: 'files the store does not own stay where they are');
  });

  test('an empty journal is not hot: it is deleted and the database moves', () {
    write(documents, dbFile, 'db');
    write(documents, '$dbFile-journal', '');

    return open().then((opened) {
      expect(opened.directory.path, store().path);
      expect(read(opened.directory, dbFile), 'db');
      expect(has(documents, '$dbFile-journal'), isFalse);
      expect(has(opened.directory, '$dbFile-journal'), isFalse);
    });
  });

  test('a hot journal keeps the old database in place for one launch, and '
      'the next launch moves it', () async {
    write(documents, dbFile, 'db');
    write(documents, '$dbFile-journal', 'pages from an interrupted write');
    write(documents, 'clinics/a.jpg', 'jpg');

    final first = await open();

    expect(first.directory.path, documents.path);
    expect(first.databaseExisted, isTrue);
    expect(first.leftBehind, [dbFile]);
    expect(has(documents, '$dbFile-journal'), isTrue, reason: 'kept together');
    expect(has(store(), dbFile), isFalse);
    expect(has(store(), '$dbFile-journal'), isFalse);
    expect(has(documents, 'clinics/a.jpg'), isTrue, reason: 'nothing split');

    // Opening the database rolls the journal back and deletes it.
    File('${documents.path}/$dbFile-journal').deleteSync();
    final second = await open();

    expect(second.directory.path, store().path);
    expect(second.leftBehind, isEmpty);
    expect(read(store(), dbFile), 'db');
    expect(read(store(), 'clinics/a.jpg'), 'jpg');
  });

  test('a second launch finds everything already in place', () async {
    write(documents, dbFile);
    write(documents, 'clinics/a.jpg');
    await open();

    final again = await open();

    expect(again.databaseExisted, isTrue);
    expect(again.leftBehind, isEmpty);
    expect(has(again.directory, 'clinics/a.jpg'), isTrue);
  });

  test('a second database stays in place with its folders, and nothing is '
      'overwritten', () async {
    write(store(), dbFile, 'store');
    write(store(), 'clinics/a.jpg', 'store');
    write(documents, dbFile, 'old');
    write(documents, '$dbFile-journal', 'old journal');
    write(documents, 'clinics/b.jpg', 'old');

    final opened = await open();

    expect(opened.directory.path, store().path);
    expect(opened.databaseExisted, isTrue);
    expect(opened.leftBehind, [dbFile, 'clinics']);
    expect(read(store(), dbFile), 'store');
    expect(read(documents, dbFile), 'old');
    expect(has(documents, '$dbFile-journal'), isTrue);
    expect(has(store(), '$dbFile-journal'), isFalse);
    expect(has(documents, 'clinics/b.jpg'), isTrue);
    expect(has(store(), 'clinics/b.jpg'), isFalse);
  });

  test('a database that cannot move keeps this launch where it was', () async {
    write(documents, dbFile, 'db');
    write(documents, 'clinics/a.jpg');

    final opened = await open(move: failingFor(dbFile));

    expect(opened.directory.path, documents.path);
    expect(opened.databaseExisted, isTrue);
    expect(opened.leftBehind, [dbFile]);
    expect(has(documents, 'clinics/a.jpg'), isTrue, reason: 'nothing split');
    expect(has(store(), dbFile), isFalse);
  });

  test('a folder that cannot move is retried, and merged once the store has '
      'one', () async {
    write(documents, dbFile, 'db');
    write(documents, 'clinics/c1/patients/p1/images/old.jpg', 'old');
    write(documents, 'licences/l.jpg', 'scan');

    final first = await open(move: failingFor('/clinics'));

    expect(first.directory.path, store().path);
    expect(first.leftBehind, ['clinics']);
    expect(read(store(), dbFile), 'db');
    expect(read(store(), 'licences/l.jpg'), 'scan');

    // A photo taken that day creates the store's clinics/ folder.
    write(store(), 'clinics/c1/patients/p1/images/new.jpg', 'new');
    final second = await open();

    expect(second.leftBehind, isEmpty);
    expect(read(store(), 'clinics/c1/patients/p1/images/old.jpg'), 'old');
    expect(read(store(), 'clinics/c1/patients/p1/images/new.jpg'), 'new');
    expect(has(documents, 'clinics'), isFalse, reason: 'emptied and removed');
  });

  test('merging never overwrites a file the store already has', () async {
    write(store(), dbFile, 'store');
    write(store(), 'clinics/x.jpg', 'store');
    write(documents, 'clinics/x.jpg', 'old');
    write(documents, 'clinics/y.jpg', 'old');

    final opened = await open();

    expect(opened.leftBehind, ['clinics']);
    expect(read(store(), 'clinics/x.jpg'), 'store');
    expect(read(store(), 'clinics/y.jpg'), 'old');
    expect(read(documents, 'clinics/x.jpg'), 'old');
    expect(has(documents, 'clinics/y.jpg'), isFalse);
  });

  test('a store folder that cannot be created keeps this launch in the '
      'documents directory', () async {
    write(documents, dbFile, 'db');
    final blocker = File('${sandbox.path}/not-a-folder')..createSync();

    final opened = await open(supportDir: () async => Directory(blocker.path));

    expect(opened.directory.path, documents.path);
    expect(opened.databaseExisted, isTrue);
    expect(read(documents, dbFile), 'db');
  });
}
