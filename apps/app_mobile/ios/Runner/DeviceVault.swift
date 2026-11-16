import Flutter
import Foundation
import Security
import os

/// The device vault: short secrets that must never leave this iPhone (the Supabase session, the
/// PKCE verifier of a sign-in in progress, the install nonce), kept in the Keychain. Dart reaches it
/// through the `ampdent/device_vault` channel (lib/core/device_vault.dart). The policy is in
/// apps/app_mobile/README.md, "Phone backups".
///
/// Every item is a generic password with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` that is
/// never synchronizable:
/// - ThisDeviceOnly: iCloud Keychain does not sync it, and a backup restores it only onto the same
///   iPhone, so a phone set up from another phone's backup starts without the session or nonce.
/// - AfterFirstUnlock: readable while the phone is locked once it has been unlocked since it
///   started, which background sync needs. Never `WhenPasscodeSetThisDeviceOnly`: iOS deletes those
///   items when the passcode is turned off.
///
/// Keychain items outlive the app: deleting and reinstalling it leaves them in place. Dart therefore
/// drops the stored session when it finds no database (lib/core/orphaned_session.dart).
enum DeviceVault {
  /// Channel name; must equal `deviceVaultChannel` in lib/core/device_vault.dart.
  static let channelName = "ampdent/device_vault"

  /// Keychain service of every vault item.
  static let service = "com.amplifydentistry.ampdentMobile.device-vault"

  /// Protection class of every vault item.
  static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

  /// Why a vault call failed. Nothing was read, written or deleted.
  enum Failure: Error, Equatable {
    /// The Keychain cannot be used right now: the phone has not been unlocked since it started.
    case unavailable(OSStatus)
    /// Any other Keychain error.
    case failed(OSStatus)
    /// The stored bytes are not UTF-8 text.
    case notText

    /// The error Dart receives (`DeviceVaultException.code`). Never carries a stored value.
    var flutterError: FlutterError {
      switch self {
      case .unavailable(let status):
        return FlutterError(code: "unavailable", message: "Keychain status \(status)", details: nil)
      case .failed(let status):
        return FlutterError(code: "failed", message: "Keychain status \(status)", details: nil)
      case .notText:
        return FlutterError(code: "failed", message: "stored value is not text", details: nil)
      }
    }
  }

  private static let log = Logger(
    subsystem: "com.amplifydentistry.ampdentMobile", category: "device-vault")

  /// The channel registered by `register(with:)`, kept for the life of the process.
  private static var channel: FlutterMethodChannel?

  /// Answers the Dart channel on a background queue; called once the Flutter engine exists.
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: channelName, binaryMessenger: messenger,
      codec: FlutterStandardMethodCodec.sharedInstance(),
      taskQueue: messenger.makeBackgroundTaskQueue?())
    channel.setMethodCallHandler { call, result in handle(call, result: result) }
    self.channel = channel
  }

  /// Runs one channel call: `read`, `write` or `delete`, each with a `key` (and `write` a `value`).
  static func handle(
    _ call: FlutterMethodCall, result: @escaping FlutterResult, service: String = service
  ) {
    guard let arguments = call.arguments as? [String: Any],
      let key = arguments["key"] as? String, !key.isEmpty
    else {
      result(FlutterError(code: "bad-args", message: "a non-empty key is required", details: nil))
      return
    }
    do {
      switch call.method {
      case "read":
        result(try read(key, service: service))
      case "write":
        guard let value = arguments["value"] as? String else {
          result(FlutterError(code: "bad-args", message: "write needs a value", details: nil))
          return
        }
        try write(key, value: value, service: service)
        result(nil)
      case "delete":
        try delete(key, service: service)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch let failure as Failure {
      log.error("\(call.method, privacy: .public) failed: \(String(describing: failure), privacy: .public)")
      result(failure.flutterError)
    } catch {
      result(FlutterError(code: "failed", message: String(describing: error), details: nil))
    }
  }

  /// The value stored under `key`, or nil when there is none.
  static func read(_ key: String, service: String = service) throws -> String? {
    var query = itemQuery(key, service: service)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    try check(status)
    guard let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
      throw Failure.notText
    }
    return text
  }

  /// Stores `value` under `key`, replacing an earlier value. An existing item is updated in place,
  /// never deleted first, and is given this vault's protection class if it had another one.
  static func write(_ key: String, value: String, service: String = service) throws {
    let query = itemQuery(key, service: service)
    let attributes: [String: Any] = [
      kSecValueData as String: Data(value.utf8),
      kSecAttrAccessible as String: accessibility,
    ]
    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
      if status == errSecDuplicateItem {
        // Added by another call in between: update it instead.
        status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
      }
    }
    try check(status)
  }

  /// Removes `key`; succeeds when it is already absent.
  static func delete(_ key: String, service: String = service) throws {
    let status = SecItemDelete(itemQuery(key, service: service) as CFDictionary)
    if status == errSecItemNotFound { return }
    try check(status)
  }

  /// The Keychain attributes of every item stored under `key` (tests check the protection class).
  static func attributes(of key: String, service: String = service) throws -> [[String: Any]] {
    var query = itemQuery(key, service: service)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var items: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &items)
    if status == errSecItemNotFound { return [] }
    try check(status)
    return items as? [[String: Any]] ?? []
  }

  /// Matches the one vault item for `key`: a generic password in `service`, not synchronizable.
  static func itemQuery(_ key: String, service: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: key,
      kSecAttrSynchronizable as String: false,
    ]
  }

  private static func check(_ status: OSStatus) throws {
    switch status {
    case errSecSuccess:
      return
    case errSecInteractionNotAllowed, errSecNotAvailable:
      throw Failure.unavailable(status)
    default:
      throw Failure.failed(status)
    }
  }
}
