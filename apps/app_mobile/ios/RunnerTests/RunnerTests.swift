import XCTest

@testable import Runner

/// Tests for `BackupExclusion` (AppDelegate.swift). The policy is in apps/app_mobile/README.md,
/// "Phone backups".
class RunnerTests: XCTestCase {
  /// The test host is the app itself, so `application(_:didFinishLaunchingWithOptions:)` has run in
  /// this process before any test. The record is in memory, so a flag left on disk by an earlier
  /// run cannot make this pass.
  func testLaunchRanTheExclusionAndMarkedEverything() {
    XCTAssertEqual(BackupExclusion.launchResult, [])
  }

  func testTheStoreFolderIsAnAppOwnedFolderInApplicationSupport() throws {
    let store = try XCTUnwrap(BackupExclusion.storeDirectory())
    XCTAssertEqual(store.lastPathComponent, "ampdent")
    XCTAssertTrue(store.path.hasSuffix("/Library/Application Support/ampdent"), store.path)
  }

  func testApplyToAppDataMarksTheStoreFolderAndNoSystemFolder() throws {
    let sandbox = try makeScratchDirectory()
    let support = sandbox.appendingPathComponent("Application Support", isDirectory: true)
    let documents = sandbox.appendingPathComponent("Documents", isDirectory: true)
    try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    let fm = MappedFileManager([.applicationSupportDirectory: support, .documentDirectory: documents])

    XCTAssertEqual(BackupExclusion.applyToAppData(fileManager: fm), [])

    XCTAssertTrue(BackupExclusion.isExcluded(support.appendingPathComponent("ampdent")))
    XCTAssertFalse(BackupExclusion.isExcluded(support))
    XCTAssertFalse(BackupExclusion.isExcluded(documents))
  }

  func testOlderBuildItemsInDocumentsAreMarkedWhereTheyAre() throws {
    let sandbox = try makeScratchDirectory()
    let support = sandbox.appendingPathComponent("Application Support", isDirectory: true)
    let documents = sandbox.appendingPathComponent("Documents", isDirectory: true)
    let clinics = documents.appendingPathComponent("clinics", isDirectory: true)
    try FileManager.default.createDirectory(at: clinics, withIntermediateDirectories: true)
    let database = documents.appendingPathComponent("ampdent.db.sqlite")
    XCTAssertTrue(FileManager.default.createFile(atPath: database.path, contents: Data([1])))
    let unrelated = documents.appendingPathComponent("notes.txt")
    XCTAssertTrue(FileManager.default.createFile(atPath: unrelated.path, contents: Data([1])))
    let fm = MappedFileManager([.applicationSupportDirectory: support, .documentDirectory: documents])

    XCTAssertEqual(BackupExclusion.applyToAppData(fileManager: fm), [])

    XCTAssertTrue(BackupExclusion.isExcluded(database))
    XCTAssertTrue(BackupExclusion.isExcluded(clinics))
    XCTAssertFalse(BackupExclusion.isExcluded(unrelated))
    XCTAssertFalse(BackupExclusion.isExcluded(documents))
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: documents.appendingPathComponent("licences").path),
      "missing items are not created")
  }

  func testExcludeCreatesAMissingDirectoryAndMarksOnlyIt() throws {
    let root = try makeScratchDirectory()
    let directory = root.appendingPathComponent("nested", isDirectory: true)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

    try BackupExclusion.exclude(directory)

    var isDirectory: ObjCBool = false
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
    XCTAssertTrue(isDirectory.boolValue)
    XCTAssertTrue(BackupExclusion.isExcluded(directory))
    XCTAssertFalse(BackupExclusion.isExcluded(root))
  }

  func testExcludeIsIdempotent() throws {
    let directory = try makeScratchDirectory()
    try BackupExclusion.exclude(directory)
    try BackupExclusion.exclude(directory)
    XCTAssertTrue(BackupExclusion.isExcluded(directory))
  }

  func testExcludeThrowsWhenTheDirectoryCannotBeCreated() throws {
    let blocker = try makeScratchDirectory().appendingPathComponent("a-file")
    XCTAssertTrue(FileManager.default.createFile(atPath: blocker.path, contents: Data()))
    XCTAssertThrowsError(try BackupExclusion.exclude(blocker.appendingPathComponent("child")))
  }

  func testApplyToAppDataReportsAFailureWithoutThrowing() throws {
    let blocker = try makeScratchDirectory().appendingPathComponent("a-file")
    XCTAssertTrue(FileManager.default.createFile(atPath: blocker.path, contents: Data()))
    let fm = MappedFileManager([.applicationSupportDirectory: blocker])

    let failed = BackupExclusion.applyToAppData(fileManager: fm)

    XCTAssertEqual(failed, [blocker.appendingPathComponent("ampdent", isDirectory: true)])
  }

  /// A fresh directory under tmp, removed after the test.
  private func makeScratchDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("backup-exclusion-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }
}

/// Answers search-path lookups from a fixed map, and with nothing for any other directory.
private final class MappedFileManager: FileManager {
  private let map: [FileManager.SearchPathDirectory: URL]

  init(_ map: [FileManager.SearchPathDirectory: URL]) {
    self.map = map
    super.init()
  }

  override func urls(
    for directory: FileManager.SearchPathDirectory, in domainMask: FileManager.SearchPathDomainMask
  ) -> [URL] {
    map[directory].map { [$0] } ?? []
  }
}
