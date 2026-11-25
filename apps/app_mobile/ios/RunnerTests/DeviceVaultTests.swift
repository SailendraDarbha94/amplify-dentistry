import Flutter
import Security
import XCTest

@testable import Runner

/// Tests for `DeviceVault` (DeviceVault.swift): the Keychain store behind the Supabase session and
/// the install nonce. Each test uses its own Keychain service, removed afterwards, so the app's own
/// items are never touched.
class DeviceVaultTests: XCTestCase {
  private var service = ""

  override func setUp() {
    super.setUp()
    service = "\(DeviceVault.service).tests.\(UUID().uuidString)"
  }

  override func tearDown() {
    SecItemDelete(
      [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        as CFDictionary)
    super.tearDown()
  }

  func testReadsBackWhatItWrote() throws {
    try DeviceVault.write("sb-ref-auth-token", value: "{\"refresh_token\":\"r\"}", service: service)
    XCTAssertEqual(
      try DeviceVault.read("sb-ref-auth-token", service: service), "{\"refresh_token\":\"r\"}")
  }

  func testAMissingKeyReadsAsNil() throws {
    XCTAssertNil(try DeviceVault.read("install-nonce", service: service))
  }

  func testAWriteReplacesTheValueInPlace() throws {
    try DeviceVault.write("install-nonce", value: "first", service: service)
    try DeviceVault.write("install-nonce", value: "second", service: service)

    XCTAssertEqual(try DeviceVault.read("install-nonce", service: service), "second")
    XCTAssertEqual(try DeviceVault.attributes(of: "install-nonce", service: service).count, 1)
  }

  func testDeleteRemovesTheItemAndIsIdempotent() throws {
    try DeviceVault.write("install-nonce", value: "n", service: service)
    try DeviceVault.delete("install-nonce", service: service)
    try DeviceVault.delete("install-nonce", service: service)
    XCTAssertNil(try DeviceVault.read("install-nonce", service: service))
  }

  func testItemsStayOnThisDeviceAndAreReadableAfterTheFirstUnlock() throws {
    try DeviceVault.write("sb-ref-auth-token", value: "s", service: service)

    let items = try DeviceVault.attributes(of: "sb-ref-auth-token", service: service)
    XCTAssertEqual(items.count, 1)
    let item = try XCTUnwrap(items.first)
    XCTAssertEqual(
      item[kSecAttrAccessible as String] as? String,
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    XCTAssertNotEqual(
      item[kSecAttrAccessible as String] as? String,
      kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly as String,
      "items of that class are deleted when the passcode is turned off")
    XCTAssertFalse((item[kSecAttrSynchronizable as String] as? Bool) ?? false)
  }

  func testAWriteMovesAnOlderItemToThisDeviceOnly() throws {
    let added = SecItemAdd(
      [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: "install-nonce",
        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        kSecValueData as String: Data("old".utf8),
      ] as CFDictionary, nil)
    XCTAssertEqual(added, errSecSuccess)

    try DeviceVault.write("install-nonce", value: "new", service: service)

    let items = try DeviceVault.attributes(of: "install-nonce", service: service)
    XCTAssertEqual(items.count, 1)
    XCTAssertEqual(
      items.first?[kSecAttrAccessible as String] as? String,
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    XCTAssertEqual(try DeviceVault.read("install-nonce", service: service), "new")
  }

  func testKeysAreSeparate() throws {
    try DeviceVault.write("a", value: "1", service: service)
    try DeviceVault.write("b", value: "2", service: service)
    try DeviceVault.delete("a", service: service)
    XCTAssertNil(try DeviceVault.read("a", service: service))
    XCTAssertEqual(try DeviceVault.read("b", service: service), "2")
  }

  func testTheChannelWritesReadsAndDeletes() {
    XCTAssertNil(call("write", ["key": "k", "value": "v"]) as Any?)
    XCTAssertEqual(call("read", ["key": "k"]) as? String, "v")
    XCTAssertNil(call("delete", ["key": "k"]) as Any?)
    XCTAssertNil(call("read", ["key": "k"]) as Any?)
  }

  func testTheChannelRejectsMissingArguments() {
    XCTAssertEqual((call("read", [:]) as? FlutterError)?.code, "bad-args")
    XCTAssertEqual((call("read", ["key": ""]) as? FlutterError)?.code, "bad-args")
    XCTAssertEqual((call("write", ["key": "k"]) as? FlutterError)?.code, "bad-args")
    XCTAssertEqual((call("read", nil) as? FlutterError)?.code, "bad-args")
  }

  func testAnUnknownMethodIsNotImplemented() {
    let answer = call("list", ["key": "k"]) as AnyObject?
    XCTAssertTrue(answer === FlutterMethodNotImplemented)
  }

  func testErrorsNameTheirCodeAndNeverAValue() {
    let unavailable = DeviceVault.Failure.unavailable(errSecInteractionNotAllowed).flutterError
    XCTAssertEqual(unavailable.code, "unavailable")
    XCTAssertEqual(DeviceVault.Failure.failed(errSecParam).flutterError.code, "failed")
    XCTAssertEqual(DeviceVault.Failure.notText.flutterError.code, "failed")
    XCTAssertNil(unavailable.details)
  }

  /// Runs one channel call against this test's service and returns what it answered.
  private func call(_ method: String, _ arguments: [String: Any]?) -> Any? {
    var answer: Any?
    var answered = false
    DeviceVault.handle(
      FlutterMethodCall(methodName: method, arguments: arguments),
      result: { value in
        answer = value
        answered = true
      }, service: service)
    XCTAssertTrue(answered, "\(method) did not answer")
    return answer
  }
}
