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
  ///
  /// 测试用 [debugOverrideSupported] 可强制指定（单元测试在 Linux 上跑，
  /// Platform.isIOS 为 false；设为 true 后可配合 mock 的平台通道
  /// 走完整 autoOrient 流程）。
  @visibleForTesting
  static bool? debugOverrideSupported;

  bool get isSupported =>
      debugOverrideSupported ?? (!kIsWeb && Platform.isIOS);

  /// 方向判断时缓存的识别结果（路径 -> 结果）：autoOrient 的试认
  /// 本身就是一次完整识别，缓存起来供随后紧跟的 recognize 直接用，
  /// 常见情况（照片本身已正向）不增加识别次数。按路径一次有效，
  /// 取出即删。
  final Map<String, OcrResult> _recognizedCache = {};

  /// 最近一次 autoOrient 的决策摘要（照片路径 -> 一行调试文字），
  /// 供编辑页展示，方便用户把方向判断结果随反馈发回来。
  /// 方向修正失败时这里会明确标注“修正失败”，不再和“不用修”
  /// 看起来一模一样（Fix 4 / Fix 5）。
  final Map<String, String> _orientationDebug = {};

  /// 取某张照片的方向决策调试文字；没有记录时返回 null。
  String? orientationDebug(String imagePath) => _orientationDebug[imagePath];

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

  /// 把图片按指定角度（顺时针 0/90/180/270）旋转（就地重写），
  /// 返回是否成功；同时清除该路径的识别缓存（旋转后旧的识别结果失效）。
  /// 角度为 0 时只把 EXIF 方向重写为正向、像素不动（纠正错误的方向
  /// 标签；EXIF / 0° 陷阱就靠它修）。
  /// 180° 校验驱动重认（见 OcrFlow）用它；autoOrient 内部也走这里，
  /// 保证只有一条旋转代码路径。
  Future<bool> rotateImageBy(String imagePath, int degrees) async {
    if (!isSupported) return false;
    _recognizedCache.remove(imagePath);
    try {
      final ok = await _channel.invokeMethod<bool>(
        'rotateImage',
        {'path': imagePath, 'degrees': degrees},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 判断照片里的文字方向，自动把图片旋转到正向（就地重写文件）。
  /// 在照片存入沙盒后、OCR 之前调用；返回像素实际旋转的角度
  /// （0 表示像素未动；只修正 EXIF 时也返回 0）。
  ///
  /// - 先按文件自带方向（EXIF）认一次，再对其余三个方向各试认一次，
  ///   按 [decideRotation] 取最好的方向；
  /// - 都认不好（无文字或无法确定方向）时保持原图不动；
  /// - 方向判断或旋转失败时保持原图、不抛错，不阻塞照片添加。
  ///
  /// 注意：这里不再设“看起来已正向就直接用”的快路径。正面照片
  /// 首认分数够高、行看着够横时，快路径会直接返回 0、跳过试认，
  /// 侧置的首认结果就被缓存下来，照片永远不转——1.0.11 的正面
  /// 就是这么漏掉的。现在每次都跑完试认再定，成本是多几次识别，
  /// 但方向一定对。只按分数判断也会漏转（见 [looksUpright]）。
  ///
  /// 更隐蔽的是“EXIF / 0° 陷阱”（v5 引入）：原始像素本身已是正向，
  /// 只是 EXIF 方向标签错了（横着拍的照片 EXIF=6，显示出来是竖的、
  /// 卡是侧的），0° 试认最好。0 绝不能当成“不用转”——必须把 EXIF
  /// 修正为正向（像素不动），并用 0° 试认的好结果做解析；缓存侧置
  /// 的首认结果会让后续解析继续用错的结果。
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
      debugPrint(
        '[autoOrient] $imagePath exif=$exif nativeAngle=$nativeAngle '
        'firstScore=${orientationScore(first).toStringAsFixed(1)} '
        'horizontal=${linesLookHorizontal(first)}',
      );
      // 方向决策调试摘要（Fix 4）：记到 _orientationDebug，供编辑页
      // 以一行调试小字展示，方便用户把方向判断结果随反馈发回来。
      void recordDebug(String outcome) {
        _orientationDebug[imagePath] =
            '方向调试 EXIF=$exif native=${nativeAngle}° '
            '首认${orientationScore(first).toStringAsFixed(1)}分 '
            '横向=${linesLookHorizontal(first)} $outcome';
      }
      final trials = <int, OcrResult>{};
      for (final angle in [0, 90, 180, 270]) {
        if (angle == nativeAngle) continue;
        trials[angle] = await _recognizeWithOrientation(imagePath, angle);
        final trial = trials[angle]!;
        debugPrint(
          '[autoOrient] trial $angle° score='
          '${orientationScore(trial).toStringAsFixed(1)} '
          'horizontal=${linesLookHorizontal(trial)}',
        );
      }
      final bestAngle = decideRotation(
        current: first,
        trials: trials,
        nativeAngle: nativeAngle,
      );
      debugPrint(
        '[autoOrient] decideRotation bestAngle=$bestAngle '
        'nativeAngle=$nativeAngle',
      );
      if (bestAngle == nativeAngle) {
        debugPrint('[autoOrient] 当前方向已最好，保持原图');
        recordDebug('best=${nativeAngle}°（当前方向）不转');
        // 无法确定方向：保持原图，缓存第一次的结果供随后识别用。
        _cacheResult(imagePath, first);
        return 0;
      }
      if (bestAngle == 0) {
        // EXIF / 0° 陷阱：0° 试认最好，说明原始像素已是正向，只是
        // EXIF 方向标签错了。绝不能当成“不用转”——必须把 EXIF 修正
        // 为正向（像素不动），并用 0° 试认的好结果做解析；缓存侧置
        // 的首认结果会让后续解析继续用错的结果。
        debugPrint('[autoOrient] EXIF 陷阱：0° 试认最好，修正 EXIF 为正向');
        final normalized = await rotateImageBy(imagePath, 0);
        if (!normalized) {
          debugPrint('[autoOrient] EXIF 修正失败，保留首认结果');
          // Fix 5：修正失败不再静默——调试信息里明确标注失败。
          recordDebug('best=0° 但 EXIF 修正失败，保持原图');
          _cacheResult(imagePath, first);
          return 0;
        }
        _cacheResult(imagePath, trials[0]!);
        recordDebug('best=0° 已修正 EXIF（像素不动），用 0° 试认结果');
        debugPrint('[autoOrient] EXIF 已修正，采用 0° 试认结果');
        return 0;
      }
      // 按最好方向把图片转正。
      final rotated = await rotateImageBy(imagePath, bestAngle);
      debugPrint(
        '[autoOrient] bestAngle=$bestAngle rotateOk=$rotated',
      );
      if (!rotated) {
        // Fix 5：旋转失败不再静默——调试信息里明确标注失败。
        // 不自动重试：90°/180°/270° 的旋转不是幂等的，万一第一次
        // 其实已转成功只是回执丢了，重试会转过头。
        recordDebug('best=$bestAngle° 转失败，保持原图');
        _cacheResult(imagePath, first);
        return 0;
      }
      // 旋转后重新识别一次：新图上的行包围盒坐标才是对的。
      final fresh = await recognize(imagePath);
      _cacheResult(imagePath, fresh);
      recordDebug('best=$bestAngle° 已转，重认完成');
      return bestAngle;
    } catch (_) {
      // 方向判断本身抛错时也留一条调试记录，避免“无声无息”。
      _orientationDebug[imagePath] = '方向调试：判断异常，保持原图';
      return 0;
    }
  }
}
