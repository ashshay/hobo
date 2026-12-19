import Flutter
import Photos
import UIKit

/// `hobo/media`：把图片、实况图与视频写进系统相册。
///
/// Android 写 MediaStore（实况图封装成 JPEG + XMP + MP4 的 Motion Photo）；
/// iOS 走 PhotoKit：静图作为 `.photo` 资源保存（保留原始字节与 GIF 动图），
/// 实况图按系统原生格式写入 `.photo` + `.pairedVideo` 一对资源，由「照片」
/// 识别为可长按播放的实况照片；视频作为 `.video` 资源保存。
final class HoboMediaSaver: NSObject {
  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "hobo/media",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      // 强引用 self：通道存活期间回调闭包要一直持有本对象，否则会立刻释放。
      self.handle(call, result: result)
    }
  }

  private func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "saveImage":
      guard let typed = args["bytes"] as? FlutterStandardTypedData,
        !typed.data.isEmpty
      else {
        fail(result, "save_failed", "图片内容为空")
        return
      }
      let name = (args["name"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      saveImage(data: typed.data, name: name, result: result)

    case "saveVideo":
      guard let path = args["path"] as? String,
        !path.isEmpty,
        let size = fileSize(atPath: path),
        size > 0
      else {
        fail(result, "save_failed", "视频文件为空")
        return
      }
      saveVideo(atPath: path, result: result)

    case "saveLivePhoto":
      guard let typed = args["imageBytes"] as? FlutterStandardTypedData,
        !typed.data.isEmpty
      else {
        fail(result, "save_failed", "实况静图内容为空")
        return
      }
      guard let videoPath = args["videoPath"] as? String,
        !videoPath.isEmpty,
        let size = fileSize(atPath: videoPath),
        size > 0
      else {
        fail(result, "save_failed", "实况视频文件为空")
        return
      }
      let name = (args["name"] as? String)?.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      saveLivePhoto(
        imageData: typed.data,
        videoPath: videoPath,
        name: name,
        result: result
      )

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func saveImage(
    data: Data,
    name: String?,
    result: @escaping FlutterResult
  ) {
    authorizeAdd { granted in
      guard granted else {
        self.fail(result, "permission_denied", "未授予相册写入权限")
        return
      }
      self.performChanges(result) {
        let options = PHAssetResourceCreationOptions()
        if let name = name, !name.isEmpty {
          options.originalFilename = name
        }
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, data: data, options: options)
      }
    }
  }

  private func saveVideo(atPath path: String, result: @escaping FlutterResult) {
    authorizeAdd { granted in
      guard granted else {
        self.fail(result, "permission_denied", "未授予相册写入权限")
        return
      }
      self.performChanges(result) {
        _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(
          atFileURL: URL(fileURLWithPath: path)
        )
      }
    }
  }

  private func saveLivePhoto(
    imageData: Data,
    videoPath: String,
    name: String?,
    result: @escaping FlutterResult
  ) {
    authorizeAdd { granted in
      guard granted else {
        self.fail(result, "permission_denied", "未授予相册写入权限")
        return
      }
      self.performChanges(result) {
        let request = PHAssetCreationRequest.forAsset()
        let imageOptions = PHAssetResourceCreationOptions()
        if let name = name, !name.isEmpty {
          imageOptions.originalFilename = name
        }
        request.addResource(with: .photo, data: imageData, options: imageOptions)
        let videoOptions = PHAssetResourceCreationOptions()
        request.addResource(
          with: .pairedVideo,
          fileURL: URL(fileURLWithPath: videoPath),
          options: videoOptions
        )
      }
    }
  }

  private func authorizeAdd(_ done: @escaping (Bool) -> Void) {
    let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
    if status == .authorized || status == .limited {
      done(true)
      return
    }
    if status == .denied || status == .restricted {
      done(false)
      return
    }
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
      done(newStatus == .authorized || newStatus == .limited)
    }
  }

  /// PhotoKit 的变更回调在后台队列；统一回主线程再回传 FlutterResult。
  /// 只有 performChanges 完成后才回复 Dart，保证视频文件在 Dart 删除临时文件前已被取走。
  private func performChanges(
    _ result: @escaping FlutterResult,
    _ changes: @escaping () -> Void
  ) {
    PHPhotoLibrary.shared().performChanges(changes) { success, error in
      DispatchQueue.main.async {
        if success {
          result("ph://saved")
        } else {
          result(
            FlutterError(
              code: "save_failed",
              message: error?.localizedDescription ?? "保存失败",
              details: nil
            )
          )
        }
      }
    }
  }

  private func fail(
    _ result: @escaping FlutterResult,
    _ code: String,
    _ message: String
  ) {
    DispatchQueue.main.async {
      result(FlutterError(code: code, message: message, details: nil))
    }
  }

  private func fileSize(atPath path: String) -> UInt64? {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
      let size = attributes[.size] as? NSNumber
    else {
      return nil
    }
    return size.uint64Value
  }
}
