import 'ocr_models.dart';

/// 照片文字方向判断（纯函数，可单元测试）。
///
/// 架构（Fix G）：识别一律看原始像素，EXIF 只作为待修正的显示标签、
/// 不参与识别决策。
/// - “当前方向”就是原始像素视图（角度 0°）：首认就是 0° 视图；
/// - 试认是原始像素顺时针转 {90°, 180°, 270°}（不再试 0°，首认已是）；
/// - 原始像素已正向 → 返回 0，调用方只修正 EXIF（像素不动）；
/// - 原始像素侧置/倒置 → 返回把它转正的角度；
/// - 无法确定时返回 nativeAngle（调用方传入，恒为 0），表示保持原图。
/// 方向判断本身不依赖 EXIF（很多截图/转发图的方向信息不可靠）。
///
/// 注意：不要设“当前看着正向就直接用”的短路。正面照片首认分数够
/// 高、行看着够横时，短路会跳过试认比较，侧置的首认结果直接被采用，
/// 照片永远不转——1.0.11 的正面就是这么漏掉的。
///
/// 注意：不要留一半旧语义。v5–v10 的旧架构里“当前”是 EXIF 修正后
/// 的显示视图、试认含 0°、nativeAngle 由 EXIF 换算；Fix G 之后
/// 这些全都变了：当前 = 原始像素视图，nativeAngle 恒为 0，
/// 0° 不再是试认方向（它是首认本身）。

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

/// 根据各方向试认结果决出获胜方向，返回应把原始像素顺时针转多少度。
/// - [current]：当前方向（原始像素视图，角度 0°）的识别结果；
/// - [trials]：其余方向的识别结果（键为顺时针角度，{90, 180, 270}）；
/// - [nativeAngle]：当前方向对应的角度键（Fix G：恒为 0，
///   即原始像素视图本身；返回它表示“保持文件原样”）。
/// 返回 0 表示原始像素已是正向，调用方只需修正 EXIF（像素不动）；
/// 其他值表示应把图片转到该方向。
/// 规则：不再设“当前看着正向就直接返回”的短路；一律按几何/分数决胜：
/// - 当前视图已证明是横置的（行是竖的）：先筛出行横向的试认，
///   再在其中按分数取最优（Fix D'）；最优的达标（或置信度放宽到
///   0.5）就返回它；没有横向且达标的试认才返回 nativeAngle；
/// - 其余情况：取分数最高的方向；获胜试认须够好、且分数明显高于
///   当前（> 1.25 倍），否则返回 nativeAngle。
int decideRotation({
  required OcrResult current,
  required Map<int, OcrResult> trials,
  required int nativeAngle,
}) {
  // 几何分支：当前（原始像素）视图行是竖的，已证明是错的。
  if (linesLookHorizontal(current) == false) {
    // Fix D'：先筛出行横向的试认，再在其中按分数取最优。
    // 旧代码先按分数挑一个最好的再检查是否达标：侧置试认分数更高
    // 但置信度没过 0.6 时，分支直接返回 nativeAngle，哪怕横向的
    // 试认本身是达标的——1.0.12 的正面就是这么漏掉的。
    final horizontal = trials.entries
        .where((e) => linesLookHorizontal(e.value) == true)
        .toList()
      ..sort((a, b) => orientationScore(b.value)
          .compareTo(orientationScore(a.value)));
    for (final entry in horizontal) {
      final candidate = entry.value;
      if (isGoodEnoughOrientation(candidate)) return entry.key;
      // 放宽：字符数够、置信度在 0.5–0.6 之间也采纳（Fix D）。
      if (orientationCharCount(candidate) >= 8 &&
          orientationAvgConfidence(candidate) >= 0.5) {
        return entry.key;
      }
    }
    return nativeAngle;
  }
  // 其余情况（当前视图行横向、或无几何信息）：取分数最高的方向；
  // 获胜试认须够好、且分数明显高于当前（> 1.25 倍），避免噪声
  // 导致无谓旋转。0° 不再是试认方向（首认本身就是 0° 视图），
  // 旧的“0° 豁免 1.25×”随之取消。
  //
  // 180° 专向比较（2026-12-01 真机：民生银行信用卡正面倒置）：
  // 180° 与 0° 是仅有的两个横向方向，几何分不出它们，只能比分数。
  // Vision 读倒置文字只比正向差约一成（1.0.13 真机反面数据：
  // 倒置试认 20.5 分 vs 正向 22.6 分，约 0.91×），通用 1.25×
  // 的门槛对 180° 太高——倒置照片的首认分数一过线就直接返回 0，
  // 照片永远不转。180° 试认够好（≥8 字、置信度 ≥0.6）且分数
  // 明显胜出（> 当前 × 1.05，且多 ≥1.0 分）就转 180°：
  // 正向照片的 180° 试认读的是倒置文字，分数只会更低，不会误翻；
  // 噪声级的微弱胜出（<1.05× 或 <1.0 分）不转。
  final upsideDown = trials[180];
  if (upsideDown != null && isGoodEnoughOrientation(upsideDown)) {
    final currentScore = orientationScore(current);
    final flippedScore = orientationScore(upsideDown);
    if (flippedScore > currentScore * 1.05 &&
        flippedScore - currentScore >= 1.0) {
      return 180;
    }
  }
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
  if (bestScore <= orientationScore(current) * 1.25) return nativeAngle;
  return bestAngle;
}
