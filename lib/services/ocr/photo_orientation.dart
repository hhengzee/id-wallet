import 'ocr_models.dart';

/// 照片文字方向判断（纯函数，可单元测试）。
///
/// 思路：先用系统自带的方向（EXIF）认一次；认得好就直接用（常见情况
/// 不多花一次识别）；认得不好时，对 0°/90°/180°/270° 各试一次，
/// 取识别效果（字符数 × 平均置信度）最好的方向；都认不好时保持原图。
/// 方向判断本身不依赖 EXIF（很多截图/转发图的方向信息不可靠），
/// 只拿 EXIF 当第一候选的起点。

/// EXIF 方向值（CGImagePropertyOrientation）→ 顺时针旋转角。
/// 1 = 正向（0°），6 = 顺时针 90°，3 = 180°，8 = 逆时针 90°；
/// 其他值一律按正向处理。
int angleForExifOrientation(int exif) {
  switch (exif) {
    case 6:
      return 90;
    case 3:
      return 180;
    case 8:
      return 270;
    default:
      return 0;
  }
}

/// 一次识别结果的字符数（去空白后）。
int orientationCharCount(OcrResult result) {
  var count = 0;
  for (final line in result.lines) {
    count += line.text.replaceAll(RegExp(r'\s+'), '').length;
  }
  return count;
}

/// 一次识别结果的平均行置信度；无文字时为 0。
double orientationAvgConfidence(OcrResult result) {
  if (result.lines.isEmpty) return 0;
  var sum = 0.0;
  for (final line in result.lines) {
    sum += line.confidence;
  }
  return sum / result.lines.length;
}

/// 方向打分：认出的字符数 × 平均置信度。
/// 字符数优先——方向对了通常能认出明显更多的字。
double orientationScore(OcrResult result) =>
    orientationCharCount(result) * orientationAvgConfidence(result);

/// 某方向的识别结果是否“够好”，可以直接采用：
/// 至少认出 8 个字符，且平均置信度不低于 0.6。
bool isGoodEnoughOrientation(OcrResult result) =>
    orientationCharCount(result) >= 8 &&
    orientationAvgConfidence(result) >= 0.6;

/// 从各方向的识别结果中挑最好的方向（键为顺时针角度）。
/// 分数相同时优先 0°（其次 90°、180°、270°），避免无谓旋转。
int pickBestOrientation(Map<int, OcrResult> candidates) {
  var bestAngle = 0;
  var bestScore = -1.0;
  for (final angle in [0, 90, 180, 270]) {
    final result = candidates[angle];
    if (result == null) continue;
    final score = orientationScore(result);
    if (score > bestScore) {
      bestScore = score;
      bestAngle = angle;
    }
  }
  return bestAngle;
}
