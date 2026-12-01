import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'ocr_models.dart';
import 'text_utils.dart';

/// 识别前图像增强（第 1 项）：浮雕银字印在风景图上时对比度太低，
/// Vision 直接读经常把数字读错。增强只做三件事——转灰度、拉对比度、
/// 锐化——不改变文字内容与位置；原图与增强图各识别一遍后按行置信度
/// 合并（见 [mergeOcrLines]）。
///
/// 增强是“只加分不减分”的：任何一步失败（解码失败、增强图识别失败、
/// 无结果）都原样返回原图识别结果，绝不让增强把一次本来能成的
/// 识别搞坏。全部离线（`image` 包纯 Dart），不联网。

/// 在后台 isolate 里对一张图片做增强，返回 JPEG 字节；
/// 解码失败返回 null（调用方原样用原图结果）。
/// 注意：Isolate.run 是真实异步，testWidgets 的 FakeAsync 区里
/// 等不到——widget 测试里调增强须包 tester.runAsync()。
///
/// 步骤：解码 → 烘焙 EXIF 方向 → 超大图先缩到长边 2000px
/// （卡面文字在这个尺寸下足够识别，控制 isolate 耗时）→
/// 转灰度 → 对比度 ×1.4 → 3×3 锐化 → JPEG 编码。
/// 只接可跨 isolate 传的值（字节）。
Future<Uint8List?> enhanceImageBytes(Uint8List bytes) async {
  try {
    return await Isolate.run(() => _enhanceImageBytes(bytes));
  } catch (_) {
    return null;
  }
}

Uint8List? _enhanceImageBytes(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var enhanced = img.bakeOrientation(decoded);
  if (enhanced.width > 2000 || enhanced.height > 2000) {
    enhanced = enhanced.width >= enhanced.height
        ? img.copyResize(enhanced, width: 2000)
        : img.copyResize(enhanced, height: 2000);
  }
  enhanced = img.grayscale(enhanced);
  enhanced = img.adjustColor(enhanced, contrast: 1.4);
  enhanced = img.convolution(
    enhanced,
    filter: const [0, -1, 0, -1, 5, -1, 0, -1, 0],
  );
  return img.encodeJpg(enhanced, quality: 90);
}

/// 两路识别结果按行合并：原图行是底线，一行都不少；
/// 增强图只在“同一位置、置信度明显更高”时才替换原图行，
/// 只在“原图完全没认出的新行、且置信度 ≥0.5”时才补进来。
/// 正常印刷字：增强版读出的文字与原图相同或置信度不更高，
/// 合并结果与原图一致，回归测试钉死这一点。
///
/// 位置相同：两行包围盒中心距离 < 0.04（归一化坐标）；都没有包围盒
/// 时按归一化文字相等算相同。
/// “明显更高”：增强置信度 > 原图置信度 + 0.05，避免在噪声级
/// 差异上换行（置信度本身不是绝对正确的信号）。
List<OcrLine> mergeOcrLines(List<OcrLine> base, List<OcrLine> enhanced) {
  final merged = <OcrLine>[...base];
  for (final line in enhanced) {
    var best = -1;
    var bestDist = double.infinity;
    for (var i = 0; i < base.length; i++) {
      final d = _positionDistance(base[i], line);
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    if (best >= 0 && bestDist < 0.04) {
      if (line.confidence > base[best].confidence + 0.05) {
        // 增强图胜出：标来源，供“识别原文”调试入口展示是哪路读出的。
        merged[best] = line.copyWith(source: 'enhanced');
      }
      continue;
    }
    if (line.confidence >= 0.5) {
      merged.add(line.copyWith(source: 'enhanced'));
    }
  }
  merged.sort(_visionOrder);
  return merged;
}

/// 两行包围盒中心之间的归一化距离；都没有包围盒时文字相同为 0、
/// 不同为无穷大（不按位置匹配）。
double _positionDistance(OcrLine a, OcrLine b) {
  if (!a.hasBox || !b.hasBox) {
    return normalizeLine(a.text) == normalizeLine(b.text) ? 0 : double.infinity;
  }
  final dx = (a.x + a.width / 2) - (b.x + b.width / 2);
  final dy = (a.y + a.height / 2) - (b.y + b.height / 2);
  return math.sqrt(dx * dx + dy * dy);
}

/// 与 iOS 端 Vision 行排序一致：从上到下（y 是左下原点，越大越靠上），
/// 同行内从左到右（y 差 ≤0.02 视为同行）。
int _visionOrder(OcrLine a, OcrLine b) {
  if ((a.y - b.y).abs() > 0.02) return b.y.compareTo(a.y);
  return a.x.compareTo(b.x);
}
