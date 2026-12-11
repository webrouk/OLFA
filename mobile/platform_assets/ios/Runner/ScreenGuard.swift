// Copy to ios/Runner/ScreenGuard.swift and call ScreenGuard.shared.register(with: controller)
// in AppDelegate (see platform_assets/README.md → "Chats: no screenshots").
//
// iOS does not allow an app to block screenshots. While a chat is open this:
// - tells Flutter when the screen is recorded or mirrored ("captureChanged"),
//   so the chat is covered for the whole recording;
// - reports a screenshot ("screenshotTaken") so the app can remind the person
//   that conversations are private.
import Flutter
import UIKit

final class ScreenGuard {
  static let shared = ScreenGuard()
  private var channel: FlutterMethodChannel?
  private var on = false
  private var observers: [NSObjectProtocol] = []

  func register(with controller: FlutterViewController) {
    let ch = FlutterMethodChannel(name: "olfa/screen_guard", binaryMessenger: controller.binaryMessenger)
    channel = ch
    ch.setMethodCallHandler { [weak self] call, result in
      guard call.method == "secure" else { return result(FlutterMethodNotImplemented) }
      self?.setOn((call.arguments as? Bool) ?? false)
      result(nil)
    }
    let nc = NotificationCenter.default
    observers.append(nc.addObserver(forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self = self, self.on else { return }
      self.channel?.invokeMethod("screenshotTaken", arguments: nil)
    })
    observers.append(nc.addObserver(forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
      self?.sendCapture()
    })
  }

  private func setOn(_ value: Bool) {
    on = value
    sendCapture()
  }

  private func sendCapture() {
    channel?.invokeMethod("captureChanged", arguments: on && UIScreen.main.isCaptured)
  }
}
