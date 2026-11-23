import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_models.dart';
import 'photo_orientation.dart';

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

  /// 方向判断时缓存的识别结果（路径 -> 结果）：autoOrient 的试认
  /// 本身就是一次完整识别，缓存起来供随后紧跟的 recognize 直接用，
  /// 常见情况（照片本身已正向）不增加识别次数。按路径一次有效，
  /// 取出即删。
  final Map<String, OcrResult> _recognizedCache = {};

  void _cacheResult(String path, OcrResult result) {
    _recognizedCache[path] = result;
  }

  /// 对沙盒内的一张图片做文字识别。
  Future<OcrResult> recognize(String imagePath) async {
    if (!isSupported) return OcrResult.unsupported();
    final cached = _recognizedCache.remove(imagePath);
    if (cached != null) return cached;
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

  /// 用指定方向（顺时针角度 0/90/180/270）对图片做一次识别：
  /// iOS 端把图片按该方向摆正后再识别。方向判断的试认用。
  Future<OcrResult> _recognizeWithOrientation(
    String imagePath,
    int degrees,
  ) async {
    if (!isSupported) return OcrResult.unsupported();
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'recognizeTextWithOrientation',
        {'path': imagePath, 'degrees': degrees},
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

  /// 判断照片里的文字方向，自动把图片旋转到正向（就地重写文件）。
  /// 在照片存入沙盒后、OCR 之前调用；返回实际旋转的角度（0 表示未动）。
  ///
  /// - 先按文件自带方向（EXIF）认一次：认得好就直接用，这次试认的
  ///   结果会缓存起来供随后的 recognize 使用，不多花识别次数；
  /// - 认得不好时，对其余三个方向各试认一次，取效果最好的；
  /// - 都认不好（无文字或无法确定方向）时保持原图不动；
  /// - 方向判断或旋转失败时保持原图、不抛错，不阻塞照片添加。
  Future<int> autoOrient(String imagePath) async {
    if (!isSupported) return 0;
    try {
      final exif = await _channel.invokeMethod<int>(
            'imageOrientation',
            {'path': imagePath},
          ) ??
          1;
      final nativeAngle = angleForExifOrientation(exif);
      final first = await recognize(imagePath);
      if (isGoodEnoughOrientation(first)) {
        _cacheResult(imagePath, first);
        return 0;
      }
      final candidates = <int, OcrResult>{nativeAngle: first};
      for (final angle in [0, 90, 180, 270]) {
        if (angle == nativeAngle) continue;
        candidates[angle] =
            await _recognizeWithOrientation(imagePath, angle);
      }
      final bestAngle = pickBestOrientation(candidates);
      final best = candidates[bestAngle]!;
      if (!isGoodEnoughOrientation(best)) {
        // 无法确定方向：保持原图，缓存第一次的结果供随后识别用。
        _cacheResult(imagePath, first);
        return 0;
      }
      if (bestAngle == nativeAngle) {
        _cacheResult(imagePath, first);
        return 0;
      }
      // 按最好方向把图片转正（0° 时只重写 EXIF 为正向、像素不动）。
      final rotated = await _channel.invokeMethod<bool>(
            'rotateImage',
            {'path': imagePath, 'degrees': bestAngle},
          ) ??
          false;
      if (!rotated) {
        _cacheResult(imagePath, first);
        return 0;
      }
      // 旋转后重新识别一次：新图上的行包围盒坐标才是对的。
      final fresh = await recognize(imagePath);
      _cacheResult(imagePath, fresh);
      return bestAngle;
    } catch (_) {
      return 0;
    }
  }
}
