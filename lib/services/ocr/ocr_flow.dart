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
    final result = await OcrService.instance.recognize(photoPath);
    if (context.mounted) Navigator.of(context).pop();
    if (!context.mounted) return null;

    switch (result.status) {
      case OcrStatus.ok:
        final parsed = parseOcr(typeKey, result.lines);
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
    final result = await OcrService.instance.recognize(photoPath);
    if (context.mounted) Navigator.of(context).pop();
    if (!context.mounted) return null;

    switch (result.status) {
      case OcrStatus.ok:
        final detectedType = detectDocumentType(
          result.lines.map((l) => l.text).toList(),
        );
        final typeKey = detectedType ?? fallbackTypeKey;
        final parsed = parseOcr(typeKey, result.lines);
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
        (lines) => parseOcr(typeKey, lines));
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
    final merged = await _recognizeAndMerge(context, photoPaths, (lines) {
      detectedType ??= detectDocumentType(
        lines.map((l) => l.text).toList(),
      );
      return parseOcr(detectedType ?? fallbackTypeKey, lines);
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

  /// 批量识别的共用内核：一次 loading 框，逐张识别、逐张解析、合并。
  /// 某张失败/无文字时跳过该张；全部无结果时按单张流程提示并返回 null。
  static Future<ParsedDocument?> _recognizeAndMerge(
    BuildContext context,
    List<String> photoPaths,
    ParsedDocument Function(List<OcrLine> lines) parse,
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
      final result = await OcrService.instance.recognize(path);
      switch (result.status) {
        case OcrStatus.ok:
          sawText = true;
          final parsed = parse(result.lines);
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
