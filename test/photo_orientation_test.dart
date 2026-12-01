import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/photo_orientation.dart';

OcrResult result(List<(String, double)> rows) => OcrResult.fromLines([
      for (final (text, conf) in rows) OcrLine(text: text, confidence: conf),
    ]);

void main() {
  group('orientationScore', () {
    test('字符数越多分数越高', () {
      final few = result([('张三', 0.9)]);
      final many = result([('张三', 0.9), ('北京市东城区东华门大街1号', 0.9)]);
      expect(orientationScore(many), greaterThan(orientationScore(few)));
    });

    test('字符数相同时置信度高者胜', () {
      final low = result([('张三李四', 0.5)]);
      final high = result([('张三李四', 0.95)]);
      expect(orientationScore(high), greaterThan(orientationScore(low)));
    });

    test('无文字时为 0', () {
      expect(orientationScore(const OcrResult(status: OcrStatus.empty)), 0);
    });

    test('空白不计入字符数', () {
      final spaced = result([('张 三', 0.9)]);
      expect(orientationCharCount(spaced), 2);
    });
  });

  group('isGoodEnoughOrientation', () {
    test('8 字以上且置信度够算好', () {
      expect(
        isGoodEnoughOrientation(result([('北京市东城区东华门', 0.9)])),
        isTrue,
      );
    });

    test('字太少不算好', () {
      expect(isGoodEnoughOrientation(result([('张三', 0.95)])), isFalse);
    });

    test('置信度太低不算好', () {
      expect(
        isGoodEnoughOrientation(result([('北京市东城区东华门', 0.5)])),
        isFalse,
      );
    });
  });

  group('linesLookHorizontal / looksUpright', () {
    OcrResult boxedResult(List<(double, double)> sizes, double conf) =>
        OcrResult.fromLines([
          for (final (w, h) in sizes)
            OcrLine(text: '北京市东城区', confidence: conf, width: w, height: h),
        ]);

    test('横向行（宽大于高）算正向', () {
      final r = boxedResult([(0.5, 0.08), (0.4, 0.07)], 0.9);
      expect(linesLookHorizontal(r), isTrue);
      expect(looksUpright(r), isTrue);
    });

    test('竖向行（高大于宽）即使分数够也不算正向——上一轮漏转的根因', () {
      final r = boxedResult([(0.06, 0.4), (0.05, 0.35)], 0.9);
      expect(linesLookHorizontal(r), isFalse);
      expect(looksUpright(r), isFalse);
    });

    test('无包围盒时只按分数判断', () {
      expect(looksUpright(result([('北京市东城区东华门', 0.9)])), isTrue);
    });

    test('分数不够时不算正向', () {
      final r = boxedResult([(0.5, 0.08)], 0.9);
      expect(looksUpright(r), isFalse);
    });
  });

  group('decideRotation', () {
    OcrResult horizontal(String text, double conf) => OcrResult.fromLines([
          OcrLine(text: text, confidence: conf, width: 0.5, height: 0.08),
          OcrLine(text: text, confidence: conf, width: 0.45, height: 0.07),
        ]);

    OcrResult vertical(String text, double conf) => OcrResult.fromLines([
          OcrLine(text: text, confidence: conf, width: 0.06, height: 0.4),
          OcrLine(text: text, confidence: conf, width: 0.05, height: 0.35),
        ]);

    test('当前已正向时不转', () {
      expect(
        decideRotation(
          current: horizontal('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: result([('张三', 0.5)]),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('倒置认不出、180°认得好时转 180°', () {
      expect(
        decideRotation(
          current: result([('张三', 0.4)]),
          trials: {
            90: result([('张三', 0.5)]),
            180: horizontal('北京市东城区东华门大街1号', 0.9),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        180,
      );
    });

    test('横置但分数够、行是竖的时，转到横向最好的 90°', () {
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: horizontal('北京市东城区东华门大街1号', 0.92),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        90,
      );
    });

    test('横置但分数够、行是竖的时，转到横向最好的 270°（另一方向）', () {
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: result([('张三', 0.4)]),
            180: result([('张三', 0.5)]),
            270: horizontal('北京市东城区东华门大街1号', 0.92),
          },
          nativeAngle: 0,
        ),
        270,
      );
    });

    test('各方向只比当前好一点时不转，避免无谓旋转', () {
      // 当前：20 字 × 0.55 = 11 分（置信度不够，不算好）；
      // 最好：20 字 × 0.65 = 13 分，虽够好但不到当前的 1.25 倍 → 不转。
      expect(
        decideRotation(
          current: result([
            ('张三李四王五赵六钱七', 0.55),
            ('张三李四王五赵六钱七', 0.55),
          ]),
          trials: {
            90: result([
              ('张三李四王五赵六钱七', 0.65),
              ('张三李四王五赵六钱七', 0.65),
            ]),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('最好方向明显好于当前时转过去', () {
      // 当前 20 字 × 0.55 = 11 分；最好 20 字 × 0.9 = 18 分 > 13.75 → 转。
      expect(
        decideRotation(
          current: result([
            ('张三李四王五赵六钱七', 0.55),
            ('张三李四王五赵六钱七', 0.55),
          ]),
          trials: {
            90: result([
              ('张三李四王五赵六钱七', 0.9),
              ('张三李四王五赵六钱七', 0.9),
            ]),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        90,
      );
    });

    test('90° 最好时仍受 1.25× 限制：只好一点不转', () {
      // 当前 26 字 × 0.85 = 22.1 分；90° 试认 26 字 × 0.95 = 24.7 分（约 1.12×）→ 不转。
      expect(
        decideRotation(
          current: horizontal('北京市东城区东华门大街1号', 0.85),
          trials: {
            90: horizontal('北京市东城区东华门大街1号', 0.95),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('都认不出时不转，保持原图', () {
      expect(
        decideRotation(
          current: const OcrResult(status: OcrStatus.empty),
          trials: {
            90: const OcrResult(status: OcrStatus.empty),
            180: const OcrResult(status: OcrStatus.empty),
            270: const OcrResult(status: OcrStatus.empty),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('几何分支：没有横向且达标的试认时返回 0（保持原图）', () {
      // 当前（原始像素视图）是侧的、行是竖的；三个试认要么没文字、
      // 要么行也是竖的——筛不出横向且达标的，无法确定方向，保持原图。
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: result([('张三', 0.4)]),
            180: vertical('北京市东城区东华门大街1号', 0.5),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('几何分支（Fix D\'）：侧置试认分数更高但不达标时，仍选横向达标的试认', () {
      // 当前是侧的；90° 试认（侧置）45 字 × 0.55 = 24.8 分，
      // 分数高于横向的 180° 试认（26 字 × 0.9 = 23.4 分），
      // 但置信度 0.55 没过 0.6。旧代码先按分数挑 90°、再因不达标
      // 返回 nativeAngle；Fix D' 先筛横向再按分数，返回 180°。
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: vertical(
              '侧置文字内容填充行侧置文字内容填充行侧置文字内容填充行侧置文字内容填充行侧置',
              0.55,
            ),
            180: horizontal('北京市东城区东华门大街1号', 0.9),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        180,
      );
    });

    test('几何分支：最佳试认横向但置信度略低（0.55）时也转过去', () {
      // 当前是侧的（行竖的），几何已证明当前是错的；
      // 最佳试认行横向、字符数够，置信度 0.55 略低于 0.6 门槛——
      // Fix D'：仍采纳该试认方向，而不是“保持原图”这个错答案。
      // 26 字 × 0.55 = 14.3 分。
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: result([('张三', 0.4)]),
            180: horizontal('北京市东城区东华门大街1号', 0.55),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        180,
      );
    });

    test('几何分支：最佳试认横向但置信度只有 0.4 时不转', () {
      // 置信度 0.4 低于 Fix D' 的 0.5 下限：横向也不能采纳，
      // 仍返回 nativeAngle，避免噪声导致误转。
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: result([('张三', 0.4)]),
            180: horizontal('北京市东城区东华门大街1号', 0.4),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('几何分支：各方向都认不出时返回 0，保持原图', () {
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            90: const OcrResult(status: OcrStatus.empty),
            180: const OcrResult(status: OcrStatus.empty),
            270: const OcrResult(status: OcrStatus.empty),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('180° 专向比较：倒置卡面 180° 只比首认好约 1.17×（不到 1.25×）→ 仍转 180°', () {
      // 复现 2026-12-01 真机：民生银行信用卡正面倒置进裁剪页。
      // 首认（原始像素视图，倒置文字）38 字 × 0.75 = 28.5 分，行横向；
      // 180° 试认（转正）44 字 × 0.8 = 35.2 分，约 1.17×，不到 1.25×——
      // 旧规则直接返回 0，照片永远不转。Vision 读倒置文字只比正向
      // 差约一成（1.0.13 真机反面数据：倒置试认 20.5 分 vs 正向
      // 22.6 分，约 0.91×），1.25× 的门槛对 180° 太高了。
      // 180° 与 0° 是仅有的两个横向方向：180° 试认够好且明显胜出
      // 就该转，不必等 1.25×。
      OcrResult boxed(List<(String, double)> rows) => OcrResult.fromLines([
            for (final (text, conf) in rows)
              OcrLine(text: text, confidence: conf, width: 0.5, height: 0.08),
          ]);
      final current = boxed([
        ('中国民生银行标准白金信用卡', 0.75),
        ('CHINAMINSHENGBANK', 0.75),
        ('PLATINUM', 0.75),
      ]);
      final upright180 = boxed([
        ('中国民生银行标准白金信用卡', 0.8),
        ('CHINAMINSHENGBANK', 0.8),
        ('PLATINUM', 0.8),
        ('山姆会员商店', 0.8),
      ]);
      expect(orientationScore(current), 28.5);
      expect(orientationScore(upright180), 35.2);
      expect(
        decideRotation(
          current: current,
          trials: {
            90: result([('张三', 0.4)]),
            180: upright180,
            270: result([('张三', 0.4)]),
          },
          nativeAngle: 0,
        ),
        180,
      );
    });

    test('180° 专向比较：只好约 1.01×（噪声级）→ 不转', () {
      // 180° 试认 38 字 × 0.76 = 28.88 分，仅比首认 28.5 分高 1.3%，
      // 在噪声带里：不转，避免把正向照片误翻。
      OcrResult boxed(List<(String, double)> rows) => OcrResult.fromLines([
            for (final (text, conf) in rows)
              OcrLine(text: text, confidence: conf, width: 0.5, height: 0.08),
          ]);
      final current = boxed([
        ('中国民生银行标准白金信用卡', 0.75),
        ('CHINAMINSHENGBANK', 0.75),
        ('PLATINUM', 0.75),
      ]);
      final trial180 = boxed([
        ('中国民生银行标准白金信用卡', 0.76),
        ('CHINAMINSHENGBANK', 0.76),
        ('PLATINUM', 0.76),
      ]);
      expect(
        decideRotation(
          current: current,
          trials: {
            90: result([('张三', 0.4)]),
            180: trial180,
            270: result([('张三', 0.4)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('180° 专向比较：分数更高但置信度 0.55 不达标 → 不转', () {
      // 180° 试认 76 字 × 0.55 = 41.8 分，高于首认 28.5 分，
      // 但平均置信度 0.55 没过 0.6：不采纳，避免噪声导致误翻。
      OcrResult boxed(List<(String, double)> rows) => OcrResult.fromLines([
            for (final (text, conf) in rows)
              OcrLine(text: text, confidence: conf, width: 0.5, height: 0.08),
          ]);
      final current = boxed([
        ('中国民生银行标准白金信用卡', 0.75),
        ('CHINAMINSHENGBANK', 0.75),
        ('PLATINUM', 0.75),
      ]);
      final trial180 = boxed([
        ('中国民生银行标准白金信用卡山姆会员商店', 0.55),
        ('中国民生银行标准白金信用卡山姆会员商店', 0.55),
        ('中国民生银行标准白金信用卡山姆会员商店', 0.55),
        ('中国民生银行标准白金信用卡山姆会员商店', 0.55),
      ]);
      expect(orientationScore(trial180), closeTo(41.8, 0.001));
      expect(
        decideRotation(
          current: current,
          trials: {
            90: result([('张三', 0.4)]),
            180: trial180,
            270: result([('张三', 0.4)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });

    test('180° 专向比较：正向照片 180° 试认略低 → 不转', () {
      // 正向照片：首认 44 字 × 0.8 = 35.2 分；180° 试认（倒置文字）
      // 38 字 × 0.75 = 28.5 分，低于首认 → 不翻。
      OcrResult boxed(List<(String, double)> rows) => OcrResult.fromLines([
            for (final (text, conf) in rows)
              OcrLine(text: text, confidence: conf, width: 0.5, height: 0.08),
          ]);
      final current = boxed([
        ('中国民生银行标准白金信用卡', 0.8),
        ('CHINAMINSHENGBANK', 0.8),
        ('PLATINUM', 0.8),
        ('山姆会员商店', 0.8),
      ]);
      final trial180 = boxed([
        ('中国民生银行标准白金信用卡', 0.75),
        ('CHINAMINSHENGBANK', 0.75),
        ('PLATINUM', 0.75),
      ]);
      expect(
        decideRotation(
          current: current,
          trials: {
            90: result([('张三', 0.4)]),
            180: trial180,
            270: result([('张三', 0.4)]),
          },
          nativeAngle: 0,
        ),
        0,
      );
    });
  });
}
