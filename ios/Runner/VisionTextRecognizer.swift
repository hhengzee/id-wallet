import Flutter
import Vision

/// Apple Vision 设备端文字识别（平台通道 `com.home.idwallet/vision_ocr`）。
///
/// - 完全离线：Vision 识别在设备上进行，不联网、不上传图片或文字；
/// - 无需下载模型：Vision 的文字识别模型随系统自带；
/// - 支持中文：recognitionLanguages 包含 zh-Hans（简体中文）与 en-US；
/// - 返回每行文字的置信度，供 Dart 层标记“待确认”的低置信度字段。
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
    guard call.method == "recognizeText" else {
      result(FlutterMethodNotImplemented)
      return
    }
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
  }

  /// 对沙盒内的一张图片做文字识别，返回按阅读顺序排列的行。
  /// 每行：text（文字）、confidence（0~1）、x/y/width/height（归一化包围盒）。
  private static func recognize(
    imagePath: String,
    completion: @escaping ([[String: Any]]?, Error?) -> Void
  ) {
    let url = URL(fileURLWithPath: imagePath)
    guard let image = CIImage(contentsOf: url) else {
      completion(
        nil,
        NSError(
          domain: "VisionOCR", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "无法读取图片"]))
      return
    }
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
    let handler = VNImageRequestHandler(ciImage: image, options: [:])
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try handler.perform([request])
      } catch {
        completion(nil, error)
      }
    }
  }
}
