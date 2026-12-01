import 'package:flutter/material.dart';

import 'ocr_models.dart';
import 'ocr_service.dart';
import 'parser_registry.dart';
import 'type_detector.dart';

/// 拍照/选图后“识别 -> 解析”的共用流程：
/// 显示 loading，成功返回解析结果；识别不到文字或失败时给提示，
/// 不静默失败。
class OcrFlow {
  OcrFlow._();

  /// 识别一张照片并按 [typeKey] 结构化解析。
  /// 返回 null 表示识别失败 / 无文字 / 不支持（已提示用户）。
  static Future<ParsedDocument?> recognizePhoto(
    BuildContext context, {
    required String typeKey,
    required String photoPath,
  }) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(child: Text('正在识别证件信息…')),
          ],
        ),
      ),
    );
    final result = await OcrService.instance.recognizeEnhanced(photoPath);
    if (context.mounted) Navigator.of(context).pop();
    if (!context.mounted) return null;

    switch (result.status) {
      case OcrStatus.ok:
        final parsed = await _parseWithUpsideDownRetry(
          photoPath,
          result,
          (lines, extraAttempts) => parseOcr(typeKey, lines,
              extraAttempts: extraAttempts),
          extraAttempts:
              OcrService.instance.orientationTrialLines(photoPath),
        );
        if (parsed.fields.isEmpty) {
          // 认到了文字但一个结构化字段都没提取出来：保留全文即可。
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已识别到文字，但未提取出结构化字段，请手动填写')),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已识别出 ${parsed.fields.length} 个字段，请核对')),
          );
        }
        return parsed;
      case OcrStatus.empty:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('未识别到文字，请重新拍摄（光线充足、证件放平）'),
          ),
        );
        return null;
      case OcrStatus.failed:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('识别失败：${result.error ?? '请重试'}')),
        );
        return null;
      case OcrStatus.unsupported:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前设备不支持本机文字识别')),
        );
        return null;
    }
  }

  /// 识别一张照片并自动识别证件类型后结构化解析。
  /// 与 [recognizePhoto] 的流程（loading 弹窗与各状态提示）一致，
  /// 区别是：识别成功后先用 [detectDocumentType] 对识别行文本做
  /// 类型识别，识别到了就用识别出的类型解析，识别不到用
  /// [fallbackTypeKey] 解析；返回解析结果与实际使用的 typeKey。
  static Future<({ParsedDocument parsed, String typeKey})?>
      recognizePhotoAutoType(
    BuildContext context, {
    required String photoPath,
    required String fallbackTypeKey,
  }) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(child: Text('正在识别证件信息…')),
          ],
        ),
      ),
    );
    final result = await OcrService.instance.recognizeEnhanced(photoPath);
    if (context.mounted) Navigator.of(context).pop();
    if (!context.mounted) return null;

    switch (result.status) {
      case OcrStatus.ok:
        // 类型按识别行判断；180° 重认后行变了，重新判断一次。
        // 多路试认行一并传给解析（银行卡汇总选号用，第 5b 条）。
        final trialLines =
            OcrService.instance.orientationTrialLines(photoPath);
        var typeKey = fallbackTypeKey;
        ParsedDocument parse(
          List<OcrLine> lines,
          List<List<OcrLine>> extraAttempts,
        ) {
          final detected = detectDocumentType(
            lines.map((l) => l.text).toList(),
          );
          if (detected != null) typeKey = detected;
          return parseOcr(typeKey, lines, extraAttempts: extraAttempts);
        }

        final parsed = await _parseWithUpsideDownRetry(
          photoPath,
          result,
          parse,
          extraAttempts: trialLines,
        );
        if (parsed.fields.isEmpty) {
          // 认到了文字但一个结构化字段都没提取出来：保留全文即可。
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已识别到文字，但未提取出结构化字段，请手动填写')),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已识别出 ${parsed.fields.length} 个字段，请核对')),
          );
        }
        return (parsed: parsed, typeKey: typeKey);
      case OcrStatus.empty:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('未识别到文字，请重新拍摄（光线充足、证件放平）'),
          ),
        );
        return null;
      case OcrStatus.failed:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('识别失败：${result.error ?? '请重试'}')),
        );
        return null;
      case OcrStatus.unsupported:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前设备不支持本机文字识别')),
        );
        return null;
    }
  }

  /// 识别多张照片并按 [typeKey] 结构化解析、合并成一份结果。
  /// 只弹一次 loading 框；全部识别不到文字或失败时按单张流程提示。
  /// 返回 null 表示识别失败 / 无文字 / 不支持（已提示用户）。
  static Future<ParsedDocument?> recognizePhotos(
    BuildContext context, {
    required String typeKey,
    required List<String> photoPaths,
  }) async {
    if (photoPaths.isEmpty) return null;
    final merged = await _recognizeAndMerge(context, photoPaths,
        (lines, {extraAttempts = const []}) =>
            parseOcr(typeKey, lines, extraAttempts: extraAttempts));
    if (merged == null || !context.mounted) return null;
    if (merged.fields.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已识别到文字，但未提取出结构化字段，请手动填写')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已识别出 ${merged.fields.length} 个字段，请核对')),
      );
    }
    return merged;
  }

  /// 识别多张照片并自动识别证件类型后结构化解析、合并成一份结果。
  /// 类型用第一张照片的识别行判断，判断不出用 [fallbackTypeKey]。
  /// 返回解析结果与实际使用的 typeKey。
  static Future<({ParsedDocument parsed, String typeKey})?>
      recognizePhotosAutoType(
    BuildContext context, {
    required List<String> photoPaths,
    required String fallbackTypeKey,
  }) async {
    if (photoPaths.isEmpty) return null;
    String? detectedType;
    final merged = await _recognizeAndMerge(
        context, photoPaths, (lines, {extraAttempts = const []}) {
      // 每张照片都按自己的识别行判断类型（180° 重认后行变了，
      // 也要重新判断）；判断不出时沿用之前的结果。
      final detected = detectDocumentType(
        lines.map((l) => l.text).toList(),
      );
      if (detected != null) detectedType = detected;
      return parseOcr(detectedType ?? fallbackTypeKey, lines,
          extraAttempts: extraAttempts);
    });
    if (merged == null || !context.mounted) return null;
    final typeKey = detectedType ?? fallbackTypeKey;
    if (merged.fields.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已识别到文字，但未提取出结构化字段，请手动填写')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已识别出 ${merged.fields.length} 个字段，请核对')),
      );
    }
    return (parsed: merged, typeKey: typeKey);
  }

  /// 关键号码校验是否失败（疑似照片上下颠倒）：
  /// 银行卡卡号 Luhn 失败、身份证号校验码失败等。
  /// 只有银行卡与身份证有这种“校验码能当方向信号”的号码。
  static bool _keyNumberFailed(ParsedDocument parsed) {
    final key = switch (parsed.typeKey) {
      'bank_card' => 'card_number',
      'id_card' => 'id_number',
      _ => null,
    };
    if (key == null) return false;
    final field = parsed.field(key);
    return field != null && field.hasIssue;
  }

  /// 关键号码是否干净地通过了校验（存在且无 issue）。
  static bool _keyNumberClean(ParsedDocument parsed) {
    final key = switch (parsed.typeKey) {
      'bank_card' => 'card_number',
      'id_card' => 'id_number',
      _ => null,
    };
    if (key == null) return false;
    final field = parsed.field(key);
    return field != null && !field.hasIssue;
  }

  /// 对一张已识别的照片做解析；若关键号码校验失败（照片可能上下颠倒），
  /// 把图片旋转 180° 后重认、重解析一次：
  /// - 新结果的关键号码通过校验 → 采用新结果（照片已是正向）；
  /// - 否则把图片转回原样、保留原结果（字段照常标橙，请用户核对）。
  ///
  /// [extraAttempts]：同一张照片其他方向试认的识别行（银行卡多路
  /// 汇总选号用）；重认时把首认行也追加进去，供新结果的选号参考。
  ///
  /// 背景：倒置文字在几何上与正向完全相同（包围盒照样横向），
  /// autoOrient 的几何判断拦不住；Vision 读倒置数字又很强，
  /// 分数过线就直接返回 0，从不尝试 180°。倒置读数 6/9 互换
  /// 会让卡号 Luhn / 身份证校验码失败——这个校验失败就是
  /// 比分数阈值可靠得多的“照片拿倒了”信号。
  static Future<ParsedDocument> _parseWithUpsideDownRetry(
    String photoPath,
    OcrResult firstResult,
    ParsedDocument Function(
      List<OcrLine> lines,
      List<List<OcrLine>> extraAttempts,
    ) parse, {
    List<List<OcrLine>> extraAttempts = const [],
  }) async {
    final parsed = parse(firstResult.lines, extraAttempts);
    if (!_keyNumberFailed(parsed)) return parsed;
    debugPrint(
      '[ocr] 关键号码校验失败（${parsed.typeKey}），疑似照片上下颠倒，'
      '尝试旋转 180° 重认',
    );
    final rotated =
        await OcrService.instance.rotateImageBy(photoPath, 180);
    if (!rotated) return parsed;
    final retryResult = await OcrService.instance.recognize(photoPath);
    if (retryResult.status != OcrStatus.ok) {
      // 重认失败：转回原样。
      await OcrService.instance.rotateImageBy(photoPath, 180);
      return parsed;
    }
    final retryParsed = parse(
      retryResult.lines,
      [...extraAttempts, firstResult.lines],
    );
    if (_keyNumberClean(retryParsed)) {
      debugPrint('[ocr] 180° 重认后关键号码通过校验，采用新结果');
      // 调试文本同步换成重认的那组行，否则“识别原文”里还是
      // 旧方向的旧行、与最终字段对不上。
      OcrService.instance.noteRecognitionDebug(
        photoPath,
        OcrService.formatOcrDebugLines(
          '180° 重认后采用（原识别关键号码校验失败）',
          retryResult.lines,
        ),
      );
      return retryParsed;
    }
    // 仍未通过：转回原样，保留原结果。
    await OcrService.instance.rotateImageBy(photoPath, 180);
    return parsed;
  }

  /// 批量识别的共用内核：一次 loading 框，逐张识别、逐张解析、合并。
  /// 某张失败/无文字时跳过该张；全部无结果时按单张流程提示并返回 null。
  static Future<ParsedDocument?> _recognizeAndMerge(
    BuildContext context,
    List<String> photoPaths,
    ParsedDocument Function(
      List<OcrLine> lines, {
      List<List<OcrLine>> extraAttempts,
    }) parse,
  ) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(child: Text('正在识别证件信息…')),
          ],
        ),
      ),
    );
    ParsedDocument? merged;
    var sawText = false;
    String? lastError;
    var unsupported = false;
    for (final path in photoPaths) {
      final result = await OcrService.instance.recognizeEnhanced(path);
      switch (result.status) {
        case OcrStatus.ok:
          sawText = true;
          final parsed = await _parseWithUpsideDownRetry(
            path,
            result,
            (lines, extraAttempts) =>
                parse(lines, extraAttempts: extraAttempts),
            extraAttempts:
                OcrService.instance.orientationTrialLines(path),
          );
          merged = merged == null ? parsed : mergeParsed(merged, parsed);
        case OcrStatus.empty:
          break;
        case OcrStatus.failed:
          lastError = result.error;
        case OcrStatus.unsupported:
          unsupported = true;
      }
    }
    if (context.mounted) Navigator.of(context).pop();
    if (!context.mounted) return null;
    if (unsupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前设备不支持本机文字识别')),
      );
      return null;
    }
    if (!sawText) {
      if (lastError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('识别失败：$lastError')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('未识别到文字，请重新拍摄（光线充足、证件放平）'),
          ),
        );
      }
      return null;
    }
    return merged;
  }
}
