import 'ocr_models.dart';

/// 照片文字方向判断（纯函数，可单元测试）。
///
/// 思路：先用系统自带的方向（EXIF）认一次，再对其余三个方向各试认
/// 一次，取识别效果（字符数 × 平均置信度）最好的方向；都认不好时
/// 保持原图。方向判断本身不依赖 EXIF（很多截图/转发图的方向信息
/// 不可靠），只拿 EXIF 当第一候选的起点。
///
/// 注意：不要设“当前看着正向就直接用”的短路。正面照片首认分数够
/// 高、行看着够横时，短路会跳过试认比较，侧置的首认结果直接被采用，
/// 照片永远不转——1.0.11 的正面就是这么漏掉的。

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

/// 一行文字是否横向：包围盒宽度明显大于高度（横排文字的行都是扁的）。
/// 无包围盒的行不参与判断。
bool _isHorizontalLine(OcrLine line) =>
    line.hasBox && line.width > line.height * 1.5;

/// 识别结果里带包围盒的行是否多数横向。
/// 无包围盒可用时返回 null（无法从几何上判断）。
bool? linesLookHorizontal(OcrResult result) {
  final boxed = result.lines.where((l) => l.hasBox).toList();
  if (boxed.isEmpty) return null;
  final horizontal = boxed.where(_isHorizontalLine).length;
  return horizontal * 2 >= boxed.length;
}

/// 当前方向是否“看起来就是正向”：认得够好，且行是横向的。
/// 只有分数过关时才看几何——分数不够时本来就要试其他方向。
/// 无包围盒信息时只按分数判断（Vision 没给盒子就没法看几何）。
///
/// 只按分数判断会漏掉一种情况：Vision 对横置/倒置的文字也能认出
/// 不少字（分数过线），于是 autoOrient 提前返回 0、照片永远不转——
/// 上一轮用户实测“功能根本不存在”就是这么来的。
///
/// 注意：本函数不再作为 autoOrient/decideRotation 的短路条件
/// （短路已在第十版删掉），只保留作几何判断工具与测试。
bool looksUpright(OcrResult result) {
  if (!isGoodEnoughOrientation(result)) return false;
  final horizontal = linesLookHorizontal(result);
  if (horizontal == null) return true;
  return horizontal;
}

/// 根据各方向试认结果决出获胜方向，返回该方向的顺时针角度。
/// - [current]：当前方向（EXIF 修正后）的识别结果；
/// - [trials]：其余方向的识别结果（键为顺时针角度）；
/// - [nativeAngle]：当前方向对应的角度键。
/// 返回值等于 [nativeAngle] 表示当前方向已是最好、不转；
/// 返回 0 表示原始像素已是正向、只需修正 EXIF（像素不动）——
/// 这正是 v5 引入的“EXIF / 0° 陷阱”：0° 试认最好时绝不能当成
/// “不用转”，否则既不修 EXIF、也不留试认的好结果，照片永远侧着；
/// 其他值表示应把图片转到该方向。
/// 规则：不再设“当前看着正向就直接返回”的短路（正面照片首认分数
/// 够高、行看着够横时，短路会跳过试认比较，1.0.11 的正面就是这么
/// 漏掉的）；一律按分数决胜：
/// - 当前方向本身已是错的（行是竖的）：直接在试认里挑认得最好的；
/// - 其余情况：取分数最高的方向；0° 只需修正 EXIF 标签、像素不动，
///   成本为零，所以 0° 豁免 1.25× 门槛（只要确实更好、且行横向就修）；
///   90°/180°/270° 仍要求分数明显高于当前（> 1.25 倍），避免噪声
///   导致无谓旋转。
int decideRotation({
  required OcrResult current,
  required Map<int, OcrResult> trials,
  required int nativeAngle,
}) {
  // 几何已证明当前是横置的（行是竖的）：当前方向本身就是错的，
  // 直接在试认里挑认得最好的方向，不用跟当前比分数。
  if (linesLookHorizontal(current) == false) {
    var bestAngle = 0;
    var bestScore = -1.0;
    for (final entry in trials.entries) {
      final score = orientationScore(entry.value);
      if (score > bestScore) {
        bestScore = score;
        bestAngle = entry.key;
      }
    }
    final best = trials[bestAngle];
    if (best != null && isGoodEnoughOrientation(best)) return bestAngle;
    return nativeAngle;
  }
  // 其余情况（分数不够，或倒置——几何上和正向一样，只能看分数）：
  // 取分数最高的方向；0° 只需修正 EXIF 标签、像素不动，成本为零，
  // 所以 0° 豁免 1.25× 门槛（只要确实更好、且行横向就修）；
  // 90°/180°/270° 仍要求分数明显高于当前（> 1.25 倍），避免噪声
  // 导致无谓旋转。
  var bestAngle = nativeAngle;
  var bestScore = orientationScore(current);
  for (final entry in trials.entries) {
    final score = orientationScore(entry.value);
    if (score > bestScore) {
      bestScore = score;
      bestAngle = entry.key;
    }
  }
  if (bestAngle == nativeAngle) return nativeAngle;
  final best = trials[bestAngle];
  if (best == null || !isGoodEnoughOrientation(best)) return nativeAngle;
  if (bestAngle == 0) {
    // 0° 豁免 1.25× 门槛：只要确实更好（严格大于）、且行横向，
    // 就修正 EXIF。
    if (bestScore > orientationScore(current) &&
        linesLookHorizontal(best) == true) {
      return 0;
    }
    return nativeAngle;
  }
  if (bestScore <= orientationScore(current) * 1.25) return nativeAngle;
  return bestAngle;
}
