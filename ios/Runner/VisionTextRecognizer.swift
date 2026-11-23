import CoreImage
import Flutter
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Apple Vision 设备端文字识别（平台通道 `com.home.idwallet/vision_ocr`）。
///
/// - 完全离线：Vision 识别在设备上进行，不联网、不上传图片或文字；
/// - 无需下载模型：Vision 的文字识别模型随系统自带；
/// - 支持中文：recognitionLanguages 包含 zh-Hans（简体中文）与 en-US；
/// - 返回每行文字的置信度与归一化包围盒，供 Dart 层解析。
///
/// 方向处理：
/// - `recognizeText` 按文件自带方向（EXIF）识别；
/// - `recognizeTextWithOrientation` 把图片按指定方向摆正后再识别，
///   供 Dart 层判断文字方向时试认；
/// - `rotateImage` 按指定方向把图片像素转正后重写回文件
///   （EXIF 方向写为正向），展示与识别用的都是正向图。
///
/// 注意：ML Kit 的 google_mlkit_text_recognition 在 iOS 上目前只支持拉丁字符，
/// 中文会静默回退到拉丁识别器（认不出中文），且需手动下载 LatinOCRResources.bundle，
/// 因此本应用不使用 ML Kit，改用 Vision。
public class VisionTextRecognizer: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.home.idwallet/vision_ocr",
      binaryMessenger: registrar.messenger())
    let instance = VisionTextRecognizer()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "recognizeText":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterError(
          code: "INVALID_ARGUMENT", message: "缺少图片路径", details: nil))
        return
      }
      Self.recognize(imagePath: path) { lines, error in
        // FlutterResult 必须在主线程调用。
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(
              code: "RECOGNITION_FAILED",
              message: error.localizedDescription,
              details: nil))
          } else {
            result(lines ?? [])
          }
        }
      }
    case "recognizeTextWithOrientation":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            let degrees = args["degrees"] as? Int else {
        result(FlutterError(
          code: "INVALID_ARGUMENT", message: "缺少图片路径或方向", details: nil))
        return
      }
      Self.recognizeWithOrientation(imagePath: path, degrees: degrees) { lines, error in
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(
              code: "RECOGNITION_FAILED",
              message: error.localizedDescription,
              details: nil))
          } else {
            result(lines ?? [])
          }
        }
      }
    case "imageOrientation":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterError(
          code: "INVALID_ARGUMENT", message: "缺少图片路径", details: nil))
        return
      }
      // 同步小操作，直接在调用线程返回。
      result(Self.exifOrientation(imagePath: path))
    case "rotateImage":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            let degrees = args["degrees"] as? Int else {
        result(FlutterError(
          code: "INVALID_ARGUMENT", message: "缺少图片路径或角度", details: nil))
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let ok = Self.rotateImage(imagePath: path, degrees: degrees)
        DispatchQueue.main.async { result(ok) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 对沙盒内的一张图片做文字识别，返回按阅读顺序排列的行。
  /// 每行：text（文字）、confidence（0~1）、x/y/width/height（归一化包围盒）。
  /// 按文件自带方向（EXIF）识别：显式把 EXIF 方向传给 Vision，
  /// 保证首认看到的图 == 屏幕上看到的图，不依赖 CIImage/Vision
  /// 对方向元数据的默认处理。
  private static func recognize(
    imagePath: String,
    completion: @escaping ([[String: Any]]?, Error?) -> Void
  ) {
    let url = URL(fileURLWithPath: imagePath)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      completion(
        nil,
        NSError(
          domain: "VisionOCR", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "无法读取图片"]))
      return
    }
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
      as? [CFString: Any]
    let exif = props?[kCGImagePropertyOrientation] as? Int ?? 1
    let orientation = CGImagePropertyOrientation(rawValue: UInt32(exif)) ?? .up
    let handler = VNImageRequestHandler(
      cgImage: cgImage, orientation: orientation, options: [:])
    performRecognition(handler: handler, completion: completion)
  }

  /// 把图片按指定方向（顺时针 0/90/180/270）摆正后再识别。
  /// 方向判断的试认用：不依赖文件 EXIF，直接按原始像素 + 指定方向认。
  ///
  /// 旋转先烘焙进像素（CIContext 渲染）再识别：Vision 是否采纳
  /// `CIImage.oriented()` 的方向元数据未经验证，之前试认可能实际
  /// 看到的都是原图，导致 90° 横置照片永远挑不出摆正方向。
  /// 与 `rotateImage` 用同一套变换，保证“试认效果最好的方向”
  /// 与“rotateImage 转过去的方向”一致。
  private static func recognizeWithOrientation(
    imagePath: String,
    degrees: Int,
    completion: @escaping ([[String: Any]]?, Error?) -> Void
  ) {
    let url = URL(fileURLWithPath: imagePath)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      completion(
        nil,
        NSError(
          domain: "VisionOCR", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "无法读取图片"]))
      return
    }
    let oriented = CIImage(cgImage: cgImage)
      .oriented(orientation(forDegrees: degrees))
    let context = CIContext()
    guard let rendered = context.createCGImage(oriented, from: oriented.extent)
    else {
      completion(
        nil,
        NSError(
          domain: "VisionOCR", code: 2,
          userInfo: [NSLocalizedDescriptionKey: "渲染图片失败"]))
      return
    }
    let handler = VNImageRequestHandler(
      cgImage: rendered, orientation: .up, options: [:])
    performRecognition(handler: handler, completion: completion)
  }

  /// 顺时针角度 -> CGImagePropertyOrientation。
  private static func orientation(forDegrees degrees: Int) -> CGImagePropertyOrientation {
    switch degrees {
    case 90: return .right
    case 180: return .down
    case 270: return .left
    default: return .up
    }
  }

  /// 文件的 EXIF 方向值（CGImagePropertyOrientation 的 rawValue，
  /// 1 = 正向，6 = 顺时针 90°，3 = 180°，8 = 逆时针 90°）；
  /// 读不到时返回 1（正向）。
  private static func exifOrientation(imagePath: String) -> Int {
    let url = URL(fileURLWithPath: imagePath)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let orientation = props[kCGImagePropertyOrientation] as? Int else {
      return 1
    }
    return orientation
  }

  /// 按指定方向（顺时针 0/90/180/270）把图片像素转正，
  /// 重写回同一文件（EXIF 方向写为正向）。
  /// degrees 为 0 时只重写 EXIF 为正向、像素不动（纠正错误的方向信息）。
  /// 成功返回 true，失败返回 false（原文件不动）。
  private static func rotateImage(imagePath: String, degrees: Int) -> Bool {
    guard [0, 90, 180, 270].contains(degrees) else { return false }
    let url = URL(fileURLWithPath: imagePath)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      return false
    }
    let oriented = CIImage(cgImage: cgImage)
      .oriented(orientation(forDegrees: degrees))
    let context = CIContext()
    guard let rendered = context.createCGImage(oriented, from: oriented.extent) else {
      return false
    }
    // 先写临时文件，成功后再替换原文件，避免中途失败损坏原图。
    let tmpURL = URL(fileURLWithPath: imagePath + ".rotated")
    guard let dest = CGImageDestinationCreateWithURL(
      tmpURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
      return false
    }
    CGImageDestinationAddImage(
      dest, rendered, [kCGImagePropertyOrientation: 1] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
      try? FileManager.default.removeItem(at: tmpURL)
      return false
    }
    do {
      try FileManager.default.removeItem(at: url)
      try FileManager.default.moveItem(at: tmpURL, to: url)
      return true
    } catch {
      try? FileManager.default.removeItem(at: tmpURL)
      return false
    }
  }

  /// 用给定的 handler 跑一次 Vision 文字识别，返回排序后的行。
  private static func performRecognition(
    handler: VNImageRequestHandler,
    completion: @escaping ([[String: Any]]?, Error?) -> Void
  ) {
    let request = VNRecognizeTextRequest { request, error in
      if let error = error {
        completion(nil, error)
        return
      }
      guard let observations = request.results as? [VNRecognizedTextObservation] else {
        completion([], nil)
        return
      }
      // Vision 坐标原点在左下角：按“从上到下、行内从左到右”排序。
      let sorted = observations.sorted { a, b in
        let ay = a.boundingBox.minY
        let by = b.boundingBox.minY
        if abs(ay - by) > 0.02 { return ay > by }
        return a.boundingBox.minX < b.boundingBox.minX
      }
      var lines: [[String: Any]] = []
      for obs in sorted {
        guard let candidate = obs.topCandidates(1).first else { continue }
        lines.append([
          "text": candidate.string,
          "confidence": obs.confidence,
          "x": obs.boundingBox.minX,
          "y": obs.boundingBox.minY,
          "width": obs.boundingBox.width,
          "height": obs.boundingBox.height,
        ])
      }
      completion(lines, nil)
    }
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = true
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try handler.perform([request])
      } catch {
        completion(nil, error)
      }
    }
  }
}
