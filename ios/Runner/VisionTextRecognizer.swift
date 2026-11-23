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
/// 方向处理（Fix G：识别一律看原始像素，EXIF 只作为待修正的
/// 显示标签、不参与识别决策——v1 的行为）：
/// - `recognizeText` 按原始像素识别，不传 EXIF 方向；
///   v7 起显式传 EXIF 后首认看到的是侧置的显示图，同行字段随之
///   失效——这就是 1.0.0 到现在的退化链；
/// - `recognizeTextWithOrientation` 把原始像素按指定方向
///   顺时针转后再识别，供 Dart 层判断文字方向时试认；
/// - `rotateImage` 按指定方向把图片像素转正后重写回文件
///   （EXIF 方向写为正向），展示与识别用的都是正向图。
///
/// 旋转说明：方向旋转一律用显式 CGAffineTransform 烘焙进像素
/// （`rotatedCGImage`，含维度校验），不用 `CIImage.oriented()`——
/// 后者的旋转烘焙在真机上从未被验证过，v6–v10 没有任何一次
/// 90°/180°/270° 旋转在真机上成功过。旋转路径只由设备探针覆盖
/// （Dart 侧 `imageSize` 通道在 rotateImage 后重读文件宽高断言），
/// mock 通道的 Dart 单元测试测不到 Swift 这一层。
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
    case "imageSize":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterError(
          code: "INVALID_ARGUMENT", message: "缺少图片路径", details: nil))
        return
      }
      // 同步小操作，直接在调用线程返回。
      result(Self.imageSize(imagePath: path))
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
  /// 按原始像素识别，不传 EXIF 方向（Fix G，v1 的行为）：
  /// Vision 看到的是原始像素。原始像素本身是正向的照片
  /// （如用户身份证正面：EXIF=6 标签是错的，像素是正的），
  /// 首认直接就是正向高分；v7 起显式传 EXIF 后首认看到的是
  /// 侧置的显示图，同行字段随之失效。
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
    // 不传 EXIF 方向：Vision 按原始像素（orientation: .up）识别。
    let handler = VNImageRequestHandler(
      cgImage: cgImage, orientation: .up, options: [:])
    performRecognition(handler: handler, completion: completion)
  }

  /// 把图片按指定方向（顺时针 0/90/180/270）摆正后再识别。
  /// 方向判断的试认用：不依赖文件 EXIF，直接按原始像素 + 指定方向认。
  ///
  /// 旋转用显式 CGAffineTransform 烘焙进像素（见 rotatedCGImage）
  /// 再识别：`CIImage.oriented()` 的旋转烘焙在真机上从未被验证过，
  /// v6–v10 没有任何一次 90°/180°/270° 旋转在真机上成功。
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
    guard let rendered = Self.rotatedCGImage(cgImage, degrees: degrees)
    else {
      completion(
        nil,
        NSError(
          domain: "VisionOCR", code: 2,
          userInfo: [NSLocalizedDescriptionKey: "旋转或渲染图片失败"]))
      return
    }
    let handler = VNImageRequestHandler(
      cgImage: rendered, orientation: .up, options: [:])
    performRecognition(handler: handler, completion: completion)
  }

  /// 把原始像素按指定顺时针角度（0/90/180/270）旋转后烘焙成新的 CGImage。
  ///
  /// 显式 CGAffineTransform：平移到中心 → 旋转 → 平移回来；旋转部分
  /// 用四个离散角度的精确矩阵（不用三角函数，避免 cos(90°) 这类
  /// 浮点残差让 extent 出现小数、渲染尺寸意外 +1）。不用
  /// `CIImage.oriented()`：它的旋转烘焙在真机上从未被验证过，
  /// v6–v10 没有任何一次 90°/180°/270° 旋转在真机上成功
  /// （唯一成功过的方向操作是首认与 0° EXIF 修正，后者像素恒等、
  /// 没证明旋转烘焙）。旋转逻辑只写一份，`recognizeWithOrientation`
  /// 与 `rotateImage` 共用。
  ///
  /// 维度校验：烘焙后检查渲染出 CGImage 的宽高——90°/270° 必须与
  /// 原图宽高互换，0°/180° 必须与原图相同；不符返回 nil，
  /// 绝不静默返回一张错图。
  ///
  /// 注意：旋转路径只由设备探针覆盖（Dart 侧 `imageSize` 通道在
  /// rotateImage 后重读文件宽高、断言互换/不变）；mock 通道的
  /// Dart 单元测试测不到 Swift 这一层。
  private static func rotatedCGImage(
    _ cgImage: CGImage,
    degrees: Int
  ) -> CGImage? {
    guard [0, 90, 180, 270].contains(degrees) else { return nil }
    let width = cgImage.width
    let height = cgImage.height
    let newWidth = (degrees == 90 || degrees == 270) ? height : width
    let newHeight = (degrees == 90 || degrees == 270) ? width : height
    // 离散角度的精确旋转矩阵（顺时针；CI 坐标系 y 轴向上，
    // 顺时针 90° 的矩阵是 a=0,b=-1,c=1,d=0）。
    let rotation: CGAffineTransform
    switch degrees {
    case 90:
      rotation = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
    case 180:
      rotation = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
    case 270:
      rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
    default:
      rotation = .identity
    }
    let transform = CGAffineTransform(
      translationX: -CGFloat(width) / 2, y: -CGFloat(height) / 2)
      .concatenating(rotation)
      .concatenating(CGAffineTransform(
        translationX: CGFloat(newWidth) / 2, y: CGFloat(newHeight) / 2))
    let rotated = CIImage(cgImage: cgImage).transformed(by: transform)
    let context = CIContext()
    guard let rendered = context.createCGImage(rotated, from: rotated.extent),
          rendered.width == newWidth,
          rendered.height == newHeight else {
      return nil
    }
    return rendered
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

  /// 文件的像素尺寸 [宽, 高]（原始像素，不含 EXIF 方向）；
  /// 读不到时返回 null。设备探针用：Dart 侧在 rotateImage 后
  /// 重读，断言 90°/270° 宽高互换、0°/180° 不变，旋转烘焙
  /// 没生效时绝不把失败当成功。
  private static func imageSize(imagePath: String) -> [Int]? {
    let url = URL(fileURLWithPath: imagePath)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
      return nil
    }
    return [cgImage.width, cgImage.height]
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
    guard let rendered = Self.rotatedCGImage(cgImage, degrees: degrees) else {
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
