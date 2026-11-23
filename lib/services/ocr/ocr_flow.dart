import 'package:flutter/material.dart';

import 'ocr_models.dart';
import 'ocr_service.dart';
import 'parser_registry.dart';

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
}
