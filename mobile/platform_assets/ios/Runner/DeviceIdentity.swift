// Copy to ios/Runner/DeviceIdentity.swift and call
// DeviceIdentity.shared.register(with: controller) in AppDelegate
// (see platform_assets/README.md → "Accounts per device").
//
// iOS gives apps no hardware id. A random id is kept in the Keychain
// (this device only, not synced to iCloud), which survives deleting and
// reinstalling the app — unlike identifierForVendor. The app hashes it with
// the model before sending; the server keeps only an HMAC.
import Flutter
import Security
import UIKit

final class DeviceIdentity {
  static let shared = DeviceIdentity()
  private let service = "app.olfa.device"
  private let account = "fingerprint"

  func register(with controller: FlutterViewController) {
    FlutterMethodChannel(name: "olfa/device", binaryMessenger: controller.binaryMessenger).setMethodCallHandler { [weak self] call, result in
      guard call.method == "fingerprintSource", let self = self else { return result(FlutterMethodNotImplemented) }
      result("ios|\(self.keychainId())|\(self.model())")
    }
  }

  private func keychainId() -> String {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account, kSecReturnData as String: true]
    var out: AnyObject?
    if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data, let s = String(data: d, encoding: .utf8) { return s }
    let id = UUID().uuidString
    let add: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
      kSecValueData as String: Data(id.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    SecItemAdd(add as CFDictionary, nil)
    return id
  }

  private func model() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { p in String(decoding: p.prefix { $0 != 0 }, as: UTF8.self) }
  }
}
