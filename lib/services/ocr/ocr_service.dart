import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_models.dart';

/// 设备端文字识别服务（Apple Vision 平台通道）。
///
/// - 识别全程在设备上进行，不联网、不上传图片或文字；
/// - iOS 上使用 Apple Vision（VNRecognizeTextRequest），支持简体中文，
///   无需下载模型；
/// - 非 iOS 平台返回 [OcrStatus.unsupported]，调用方据此提示用户。
/// ML Kit 在 iOS 上只支持拉丁字符（中文会静默回退，认不出中文），
/// 且需手动下载资源包，因此本应用不使用 ML Kit。
class OcrService {
  OcrService._();

  static final OcrService instance = OcrService._();

  static const _channel = MethodChannel('com.home.idwallet/vision_ocr');

  /// 当前平台是否支持本机识别。
  bool get isSupported => !kIsWeb && Platform.isIOS;

  /// 对沙盒内的一张图片做文字识别。
  Future<OcrResult> recognize(String imagePath) async {
    if (!isSupported) return OcrResult.unsupported();
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'recognizeText',
        {'path': imagePath},
      );
      final lines = (raw ?? [])
          .map((e) => OcrLine.fromMap(Map<String, dynamic>.from(e as Map)))
          .where((l) => l.text.trim().isNotEmpty)
          .toList();
      return OcrResult.fromLines(lines);
    } on MissingPluginException {
      return OcrResult.unsupported();
    } on PlatformException catch (e) {
      return OcrResult.failure(e.message ?? '识别失败');
    } catch (e) {
      return OcrResult.failure(e.toString());
    }
  }
}
