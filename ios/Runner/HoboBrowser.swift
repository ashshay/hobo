import Flutter
import UIKit

/// `hobo/browser`：把内置网页里拦下的外链交给系统打开。
///
/// 支持 `http(s)` 与第三方 App 协议（`bdnetdisk://`、`mailto:`、`tel:` 等），
/// 拒绝本地敏感协议；`intent://` 是 Android 专属格式，iOS 直接返回 false，
/// 由 Dart 侧 `_handOffAppScheme` 提取 `browser_fallback_url` 在 WebView 里继续打开。
final class HoboBrowser: NSObject {
  private static let blockedSchemes: Set<String> = [
    "file", "content", "javascript", "data", "blob", "about", "chrome", "intent",
  ]

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "hobo/browser",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "openUrl" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      let raw = (args["url"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      ) ?? ""
      guard !raw.isEmpty,
        let url = URL(string: raw),
        let scheme = url.scheme?.lowercased(),
        !Self.blockedSchemes.contains(scheme)
      else {
        result(false)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { opened in
          DispatchQueue.main.async {
            result(opened)
          }
        }
      }
    }
  }
}
