import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ocr_models.dart';
import 'image_enhance.dart';
import 'photo_orientation.dart';

/// 设备端文字识别服务（Apple Vision 平台通道）。
///
/// - 识别全程在设备上进行，不联网、不上传图片或文字；
/// - iOS 上使用 Apple Vision（VNRecognizeTextRequest），支持简体中文，
///   无需下载模型；
/// - 非 iOS 平台返回 [OcrStatus.unsupported]，调用方据此提示用户。
/// ML Kit 在 iOS 上只支持拉丁字符（中文会静默回退，认不出中文），
/// 且需手动下载资源包，因此本应用不使用 ML Kit。
/// 一次识别结果的调试摘要：分数、字符数、平均置信度，
/// 例如 `40.8分 18字 0.72`。调试行里首认和每路试认都带上它，
/// 下次失败能直接看出是分数、字数还是置信度哪一项没过。
String _resultSummary(OcrResult result) =>
    '${orientationScore(result).toStringAsFixed(1)}分 '
    '${orientationCharCount(result)}字 '
    '${orientationAvgConfidence(result).toStringAsFixed(2)}';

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

  /// 最近一次 autoOrient 各方向试认的结果（照片路径 -> 角度 -> 结果）：
  /// 首认（0°，原始像素视图）与 90°/180°/270° 试认。银行卡多路
  /// 汇总选号时用（第 5b 条）：各路试认的数字候选串不一样，只取
  /// 分数最高的一路会把错的留下，汇总后按 BIN + Luhn 排序取最优。
  /// 文件被裁剪替换后由 [invalidateRecognition] 清除（旧试认失效）。
  final Map<String, Map<int, OcrResult>> _orientationTrials = {};

  /// 最近一次识别的调试文本（照片路径 -> 文本）：最终进解析器的那组行
  /// （双路合并后的结果），每行标来源（原图/增强图）与置信度；
  /// 只保存在内存里，供编辑页“识别原文”入口展示，不入库、不上传。
  /// 文件被裁剪替换后由 [invalidateRecognition] 清除。
  final Map<String, String> _recognitionDebug = {};

  /// 取某张照片最近一次识别的调试文本；没有记录时返回 null。
  String? recognitionDebug(String imagePath) => _recognitionDebug[imagePath];

  /// 供 180° 重认分支调用：重认被采用后，调试文本改为重认的那组行，
  /// 否则“识别原文”里还是旧方向的旧行、与最终字段对不上。
  void noteRecognitionDebug(String imagePath, String debugText) {
    _recognitionDebug[imagePath] = debugText;
  }

  /// 把一组识别行格式化为调试文本：标题 + 每行来源与置信度。
  static String formatOcrDebugLines(String title, List<OcrLine> lines) {
    final buf = StringBuffer(title);
    if (lines.isEmpty) {
      buf.write('\n（无识别行）');
      return buf.toString();
    }
    for (final line in lines) {
      final src = line.source == 'enhanced' ? '增强' : '原图';
      buf.write(
        '\n[$src ${line.confidence.toStringAsFixed(2)}] ${line.text}',
      );
    }
    return buf.toString();
  }

  void _storeRecognitionDebug(
    String imagePath,
    String title,
    List<OcrLine> lines,
  ) {
    var text = formatOcrDebugLines(title, lines);
    final orientation = _orientationDebug[imagePath];
    if (orientation != null) {
      text += '\n$orientation';
    }
    _recognitionDebug[imagePath] = text;
  }

  /// 取某张照片的方向决策调试文字；没有记录时返回 null。
  String? orientationDebug(String imagePath) => _orientationDebug[imagePath];

  /// 取某张照片各方向试认的识别行（按 0°/90°/180°/270° 顺序）：
  /// 没有记录时返回空列表。只读，不消耗缓存。
  List<List<OcrLine>> orientationTrialLines(String imagePath) {
    final trials = _orientationTrials[imagePath];
    if (trials == null) return const [];
    return [
      for (final angle in [0, 90, 180, 270])
        if (trials[angle] != null) trials[angle]!.lines,
    ];
  }

  /// 文件内容被替换（如裁剪）后调用：清除该路径的识别缓存、方向调试
  /// 与方向试认，下次识别重新跑。旋转（rotateImageBy）不调它——
  /// 试认是同一张卡不同方向的识别结果，旋转后仍可作候选来源。
  void invalidateRecognition(String imagePath) {
    _recognizedCache.remove(imagePath);
    _orientationDebug.remove(imagePath);
    _orientationTrials.remove(imagePath);
    _recognitionDebug.remove(imagePath);
  }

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

  /// 识别一张照片：原图识别 + 增强图识别（灰度/对比度/锐化，
  /// 见 [enhanceImageBytes]），两路按行置信度合并（见 [mergeOcrLines]）。
  /// 浮雕银字在原图上读错、增强图上读对时，合并结果取读对的那路；
  /// 正常印刷字两路相同，合并结果与原图一致。
  /// 增强或增强路识别任何一步失败都原样返回原图结果——增强只加分
  /// 不减分。autoOrient 不走这里（方向判断只看原始像素分数），
  /// 只在最终解析前用。增强的临时文件用完即删。
  Future<OcrResult> recognizeEnhanced(String imagePath) async {
    final base = await recognize(imagePath);
    if (!isSupported || base.status != OcrStatus.ok) {
      _storeRecognitionDebug(
        imagePath,
        '识别未成功（${base.status.name}），未做增强合并',
        const [],
      );
      return base;
    }
    // 文件不存在时直接回落原图结果（同步判断，不启动异步读文件——
    // testWidgets 的 FakeAsync 区里真实异步 I/O 等不到，会挂住）。
    if (!File(imagePath).existsSync()) {
      _storeRecognitionDebug(imagePath, '原图文件不存在，未做增强合并', base.lines);
      return base;
    }
    try {
      final bytes = await File(imagePath).readAsBytes();
      final enhancedBytes = await enhanceImageBytes(bytes);
      if (enhancedBytes == null) {
        _storeRecognitionDebug(imagePath, '增强失败，未做合并', base.lines);
        return base;
      }
      final enhancedPath = '$imagePath.enhanced.jpg';
      try {
        await File(enhancedPath).writeAsBytes(enhancedBytes);
        final enhanced = await recognize(enhancedPath);
        if (enhanced.status != OcrStatus.ok) {
          _storeRecognitionDebug(
            imagePath,
            '增强图识别未成功，未做合并',
            base.lines,
          );
          return base;
        }
        final merged = mergeOcrLines(base.lines, enhanced.lines);
        _storeRecognitionDebug(
          imagePath,
          '合并后 ${merged.length} 行'
          '（原图 ${base.lines.length} 行，增强图 ${enhanced.lines.length} 行）',
          merged,
        );
        return OcrResult.fromLines(merged);
      } finally {
        try {
          await File(enhancedPath).delete();
        } catch (_) {
          // 临时文件删不掉不阻塞识别结果。
        }
      }
    } catch (_) {
      _storeRecognitionDebug(imagePath, '增强过程异常，未做合并', base.lines);
      return base;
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

  /// 最近一次 [rotateImageBy] 失败的原因（供 autoOrient 写调试行，
  /// 区分“Swift 没转成”和“转了但宽高没变、即旋转烘焙未生效”）：
  /// 'swift' 或 'dimensionMismatch'；成功时为 null。
  String? _lastRotateFailure;

  /// 文件的像素尺寸（原始像素宽高，不含 EXIF 方向）。
  ///
  /// 设备探针用：[rotateImageBy] 在旋转后重读，断言 90°/270° 宽高
  /// 互换、180° 不变。读不到时返回 null（此时跳过后验、不阻塞旋转）。
  /// 注意：旋转路径只由设备探针覆盖，mock 通道的 Dart 单元测试
  /// 测不到 Swift 这一层。
  Future<({int width, int height})?> imageSize(String imagePath) async {
    if (!isSupported) return null;
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'imageSize',
        {'path': imagePath},
      );
      if (raw == null || raw.length < 2) return null;
      return (width: raw[0] as int, height: raw[1] as int);
    } catch (_) {
      return null;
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
    _lastRotateFailure = null;
    // Fix E：旋转后验（设备探针）。先读旋转前的文件像素尺寸，
    // 成功后重读：90°/270° 宽高必须互换，180° 必须不变。
    // 读不到尺寸时跳过后验（不阻塞旋转）；宽高不符即视为失败——
    // 绝不让 Swift 的空操作看起来像成功。OcrFlow 的 180° 重试
    // 也走这里，自动继承此修复。
    ({int width, int height})? before;
    if (degrees != 0) {
      before = await imageSize(imagePath);
    }
    try {
      final ok = await _channel.invokeMethod<bool>(
        'rotateImage',
        {'path': imagePath, 'degrees': degrees},
      );
      if (ok != true) {
        _lastRotateFailure = 'swift';
        return false;
      }
      if (degrees != 0 && before != null) {
        final after = await imageSize(imagePath);
        if (after != null) {
          final expected = (degrees == 90 || degrees == 270)
              ? (width: before.height, height: before.width)
              : (width: before.width, height: before.height);
          if (after != expected) {
            _lastRotateFailure = 'dimensionMismatch';
            debugPrint(
              '[rotateImage] $degrees° 旋转未生效：旋转后宽高 '
              '${after.width}×${after.height}，期望 '
              '${expected.width}×${expected.height}',
            );
            return false;
          }
        }
      }
      return true;
    } catch (_) {
      _lastRotateFailure = 'swift';
      return false;
    }
  }

  /// 判断照片里的文字方向，自动把图片旋转到正向（就地重写文件）。
  /// 在照片存入沙盒后、OCR 之前调用；返回像素实际旋转的角度
  /// （0 表示像素未动；只修正 EXIF 时也返回 0）。
  ///
  /// 架构（Fix G）：识别一律看原始像素。
  /// - 首认就是原始像素视图（0°）：Fix G 后 Swift `recognize` 不再
  ///   传 EXIF 方向，Vision 看到的是原始像素；原始像素正向的照片，
  ///   首认直接就是横向高分（1.0.0 的行为）；
  /// - 试认只跑 {90°, 180°, 270°}（原始像素顺时针旋转），0° 不试——
  ///   首认本身就是 0° 视图；
  /// - EXIF 只作为待修正的显示标签写进调试行，不再参与识别决策；
  /// - 原始像素已正向 → bestAngle==0 → 只修正 EXIF（像素不动），
  ///   并缓存首认结果做解析；EXIF 已是 1 时跳过修正、不重写文件；
  /// - 分数分支确认 0° 有两条路：首认够好（looksUpright），或几何
  ///   证据已定（首认横向、90°/270° 试认都不横向）且首认有文字
  ///   （≥4 字）——文字稀疏的反面（国徽面）走后一条；
  /// - 原始像素侧置/倒置 → 按 [decideRotation] 的获胜方向转像素；
  /// - 无法确定方向时保持原图、不抛错，不阻塞照片添加。
  ///
  /// 注意：这里不再设“看起来已正向就直接用”的快路径。正面照片
  /// 首认分数够高、行看着够横时，快路径会直接返回 0、跳过试认，
  /// 侧置的首认结果就被缓存下来，照片永远不转——1.0.11 的正面
  /// 就是这么漏掉的。现在每次都跑完试认再定，成本是多几次识别，
  /// 但方向一定对。只按分数判断也会漏转（见 [looksUpright]）。
  ///
  /// 旧架构的“EXIF / 0° 陷阱”（v5 引入）在新架构下已不存在：
  /// 过去首认看的是显示图（侧置），0° 试认（原始像素）最好时
  /// 容易被当成“不用转”；现在首认本身就是原始像素视图，正向
  /// 的原始像素首认即横向高分，分数分支直接返回 0 修正 EXIF。
  Future<int> autoOrient(String imagePath) async {
    if (!isSupported) return 0;
    try {
      // EXIF 只进调试行（说明显示为什么是侧的），不参与识别决策。
      final exif = await _channel.invokeMethod<int>(
            'imageOrientation',
            {'path': imagePath},
          ) ??
          1;
      // Fix G：'当前方向'重定义为原始像素视图，角度恒为 0。
      // decideRotation 返回它表示“保持文件原样”。
      const nativeAngle = 0;
      // 首认 = 原始像素视图（Fix G：Swift 不再传 EXIF 方向）。
      final first = await recognize(imagePath);
      debugPrint(
        '[autoOrient] $imagePath exif=$exif '
        'first=${_resultSummary(first)} '
        'horizontal=${linesLookHorizontal(first)}',
      );
      // 方向决策调试摘要（Fix C'）：记到 _orientationDebug，
      // 供编辑页以一行调试小字展示，方便用户把方向判断结果随反馈
      // 发回来。包含每路试认的分数与横向标志、走的分支（几何/分数）、
      // 以及不转时的原因——“试认均未达标”与“当前已最好”必须区分，
      // 不能再只写一个含糊的 best=当前方向。
      final trialDetails = <String>[];
      void recordDebug(String outcome) {
        _orientationDebug[imagePath] =
            '方向调试 EXIF=$exif 原始像素首认${_resultSummary(first)} '
            '横向=${linesLookHorizontal(first)} '
            '试认 ${trialDetails.join(' / ')} $outcome';
      }
      final trials = <int, OcrResult>{};
      for (final angle in [90, 180, 270]) {
        trials[angle] = await _recognizeWithOrientation(imagePath, angle);
        final trial = trials[angle]!;
        trialDetails.add(
          '$angle°=${_resultSummary(trial)} '
          '横向=${linesLookHorizontal(trial)}',
        );
        debugPrint(
          '[autoOrient] trial $angle° ${_resultSummary(trial)} '
          'horizontal=${linesLookHorizontal(trial)}',
        );
      }
      // 试认结果留给银行卡多路汇总选号（第 5b 条）：首认 + 三路试认
      // 都是同一张卡的识别，只是方向不同，数字候选串可互相印证。
      _orientationTrials[imagePath] = {
        0: first,
        for (final e in trials.entries) e.key: e.value,
      };
      final bestAngle = decideRotation(
        current: first,
        trials: trials,
        nativeAngle: nativeAngle,
      );
      debugPrint(
        '[autoOrient] decideRotation bestAngle=$bestAngle',
      );
      // 几何分支（原始像素视图行是竖的）还是分数分支（其余情况），
      // 与 decideRotation 内部的分支条件一致；bestAngle==0 时的
      // 含义据此区分：几何分支里 0 = 无法确定（保持原图），
      // 分数分支里 0 = 原始像素已正向（修正 EXIF）。
      final branch =
          linesLookHorizontal(first) == false ? '几何分支' : '分数分支';
      if (bestAngle == 0) {
        if (branch == '几何分支') {
          // 无法确定方向：原始像素视图是侧的，且没有横向且达标的
          // 试认。保持原图，缓存首认结果供随后识别用。
          debugPrint('[autoOrient] 试认均未达标，保持原图');
          recordDebug('[$branch] best=当前方向（未转：试认均未达标）');
          _cacheResult(imagePath, first);
          return 0;
        }
        // 分数分支：原始像素视图已是最好。确认原始像素正向有两条路：
        // (a) 首认本身够好（looksUpright：字符数≥8 且平均置信度≥0.6、
        //     行横向）——正面照片走这条；
        // (b) 几何证据已定：首认行横向、且 90°/270° 两个试认的行
        //     都不是横向——文字稀疏的反面（国徽面）首认分数低、
        //     置信度不过 looksUpright 门槛，但方向证据本身明确：
        //     只有原始像素视图的行是横的，侧置试认认出的都是竖行。
        //     1.0.13 真机反面就是这么被拦住的。此时只要求首认
        //     确实有文字（字符数≥4），不再要求分数/置信度过门槛；
        //     无文字的照片仍保持原图、不乱修 EXIF。
        // 180° 覆盖由 decideRotation 的专向比较管（2026-12-01：
        // 180° 试认够好且明显胜出就转，不再等 1.25×），不动；
        // 首认横向=false 的几何分支也不动。
        final trial90 = trials[90];
        final trial270 = trials[270];
        final geometryConfirmsUpright =
            linesLookHorizontal(first) == true &&
            trial90 != null &&
            linesLookHorizontal(trial90) == false &&
            trial270 != null &&
            linesLookHorizontal(trial270) == false;
        final hasText = orientationCharCount(first) >= 4;
        final confirmed =
            looksUpright(first) || (geometryConfirmsUpright && hasText);
        if (!confirmed) {
          debugPrint('[autoOrient] 首认不够好，无法确认方向，保持原图');
          recordDebug(
            !hasText
                ? '[$branch] best=0° 但首认文字不足，无法确认方向，保持原图'
                : '[$branch] best=0° 但首认不够好，无法确认方向，保持原图',
          );
          _cacheResult(imagePath, first);
          return 0;
        }
        // 原始像素已正向，只修正 EXIF（像素不动），缓存首认结果
        // 做解析；EXIF 已是 1 时跳过修正、不重写文件。
        debugPrint('[autoOrient] 原始像素已正向，修正 EXIF 为正向');
        if (exif == 1) {
          _cacheResult(imagePath, first);
          recordDebug('[$branch] best=0° 原始像素已正向，EXIF 已是正向');
          return 0;
        }
        final normalized = await rotateImageBy(imagePath, 0);
        if (!normalized) {
          debugPrint('[autoOrient] EXIF 修正失败，保留首认结果');
          recordDebug('[$branch] best=0° 但 EXIF 修正失败，保持原图');
          _cacheResult(imagePath, first);
          return 0;
        }
        _cacheResult(imagePath, first);
        recordDebug('[$branch] best=0° 已修正 EXIF（像素不动），用原始像素识别结果');
        debugPrint('[autoOrient] EXIF 已修正，采用原始像素识别结果');
        return 0;
      }
      // 按最好方向把图片转正。
      final rotated = await rotateImageBy(imagePath, bestAngle);
      debugPrint(
        '[autoOrient] bestAngle=$bestAngle rotateOk=$rotated',
      );
      if (!rotated) {
        // 旋转失败不再静默——调试信息里明确标注失败。
        // 不自动重试：90°/180°/270° 的旋转不是幂等的，万一第一次
        // 其实已转成功只是回执丢了，重试会转过头。
        // Fix E'：宽高未互换（旋转烘焙未生效）与 Swift 返回失败
        // 是两种失败，调试行里分开写。
        recordDebug(
          _lastRotateFailure == 'dimensionMismatch'
              ? '[$branch] best=$bestAngle° 旋转未生效（宽高未互换），保持原图'
              : '[$branch] best=$bestAngle° 转失败，保持原图',
        );
        _cacheResult(imagePath, first);
        return 0;
      }
      // 旋转后重新识别一次：新图上的行包围盒坐标才是对的。
      final fresh = await recognize(imagePath);
      _cacheResult(imagePath, fresh);
      recordDebug('[$branch] best=$bestAngle° 已转，重认完成');
      return bestAngle;
    } catch (_) {
      // 方向判断本身抛错时也留一条调试记录，避免“无声无息”。
      _orientationDebug[imagePath] = '方向调试：判断异常，保持原图';
      return 0;
    }
  }
}
