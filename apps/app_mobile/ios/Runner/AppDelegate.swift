import Flutter
import UIKit
import os

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Before the Flutter engine starts, so no plugin or Dart code writes clinic data before the
    // store folder is marked.
    BackupExclusion.applyAtLaunch()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The Keychain store behind the Supabase session and the install nonce (DeviceVault.swift).
    DeviceVault.register(with: engineBridge.applicationRegistrar.messenger())
  }
}

/// Keeps clinic data out of iCloud Backup and computer (Finder) backups. The policy and what it
/// means for changing phones are in apps/app_mobile/README.md, "Phone backups".
///
/// Every clinic file lives in one folder the app owns, Library/Application Support/ampdent
/// (lib/core/app_store.dart, `appStoreFolder`): the database, clinical photos, consent signatures
/// and licence scans. Apple's guidance is to flag an app-created folder rather than a system one
/// such as Documents. The flag goes on the folder because SQLite creates and deletes its -journal
/// file on every write and a replaced file loses a file-level flag, while the backup skips
/// everything inside a flagged folder. Builds before the store folder kept the same files directly
/// in Documents; until Dart moves them in, those items are flagged where they are (never Documents
/// itself). The flag is guidance to iOS, not a guarantee, so it is set again on every launch.
enum BackupExclusion {
  /// Name of the store folder inside Application Support; must equal `appStoreFolder` in Dart.
  static let storeFolder = "ampdent"

  /// What older builds kept in Documents: `AppDatabase.fileName(databaseName)` and
  /// `appStoreFileFolders` in lib/core/app_store.dart.
  static let legacyItems = ["ampdent.db.sqlite", "clinics", "licences", "signatures"]

  /// What `applyAtLaunch` returned in this process (the items it could not mark), or nil when it
  /// has not run.
  private(set) static var launchResult: [URL]?

  private static let log = Logger(
    subsystem: "com.amplifydentistry.ampdentMobile", category: "backup")

  /// Runs `applyToAppData` and records the result; called from didFinishLaunching.
  static func applyAtLaunch() {
    launchResult = applyToAppData()
  }

  /// The store folder, or nil when the system reports no Application Support directory.
  static func storeDirectory(fileManager: FileManager = .default) -> URL? {
    fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent(storeFolder, isDirectory: true)
  }

  /// Creates the store folder when missing and marks it excluded from backup, then marks any
  /// `legacyItems` still in Documents. Returns the items it could not mark. Never throws: a
  /// failure is logged and launch carries on.
  @discardableResult
  static func applyToAppData(fileManager: FileManager = .default) -> [URL] {
    var failed: [URL] = []
    if let store = storeDirectory(fileManager: fileManager) {
      do {
        try exclude(store, fileManager: fileManager)
      } catch {
        log.error(
          "could not exclude \(store.path, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        failed.append(store)
      }
    } else {
      log.error("no Application Support directory; the store folder is not excluded from backup")
    }
    if let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
      for name in legacyItems {
        let item = documents.appendingPathComponent(name)
        guard fileManager.fileExists(atPath: item.path) else { continue }
        do {
          try flag(item)
        } catch {
          log.error(
            "could not exclude \(item.path, privacy: .public): \(String(describing: error), privacy: .public)"
          )
          failed.append(item)
        }
      }
    }
    return failed
  }

  /// Creates `directory` when missing, then sets `isExcludedFromBackup` on it.
  static func exclude(_ directory: URL, fileManager: FileManager = .default) throws {
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    try flag(directory)
  }

  /// Sets `isExcludedFromBackup` on an existing file or folder.
  static func flag(_ item: URL) throws {
    var url = item
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
  }

  /// Whether `url` carries the flag, read from disk rather than from values cached on the URL.
  static func isExcluded(_ url: URL) -> Bool {
    let fresh = URL(fileURLWithPath: url.path)
    let values = try? fresh.resourceValues(forKeys: [.isExcludedFromBackupKey])
    return values?.isExcludedFromBackup == true
  }
}
