import Flutter
import UIKit

/// `hobo/share`：调起系统原生分享面板（`UIActivityViewController`）。
final class HoboShare: NSObject {
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "hobo/share",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "shareText":
        let text = (args["text"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines
        ) ?? ""
        guard !text.isEmpty else {
          result(false)
          return
        }
        let subject = (args["subject"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines
        )
        DispatchQueue.main.async {
          let vc = UIActivityViewController(
            activityItems: [text],
            applicationActivities: nil
          )
          if let subject, !subject.isEmpty {
            vc.setValue(subject, forKey: "subject")
          }
          result(Self.present(vc))
        }
      case "shareFile":
        let path = (args["path"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines
        ) ?? ""
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
          result(false)
          return
        }
        var items: [Any] = [URL(fileURLWithPath: path)]
        if let text = (args["text"] as? String)?.trimmingCharacters(
          in: .whitespacesAndNewlines
        ), !text.isEmpty {
          items.append(text)
        }
        DispatchQueue.main.async {
          let vc = UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
          )
          result(Self.present(vc))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func present(_ controller: UIActivityViewController) -> Bool {
    guard let top = topViewController() else { return false }
    if let popover = controller.popoverPresentationController {
      popover.sourceView = top.view
      popover.sourceRect = CGRect(
        x: top.view.bounds.midX,
        y: top.view.bounds.midY,
        width: 1,
        height: 1
      )
      popover.permittedArrowDirections = []
    }
    top.present(controller, animated: true)
    return true
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
    let root = scenes.first?.windows.first { $0.isKeyWindow }?.rootViewController
      ?? UIApplication.shared.windows.first { $0.isKeyWindow }?.rootViewController
    var current = root
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }
}
