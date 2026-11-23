import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/photo_orientation.dart';

OcrResult result(List<(String, double)> rows) => OcrResult.fromLines([
      for (final (text, conf) in rows) OcrLine(text: text, confidence: conf),
    ]);

void main() {
  group('angleForExifOrientation', () {
    test('EXIF 方向值映射为顺时针角度', () {
      expect(angleForExifOrientation(1), 0);
      expect(angleForExifOrientation(6), 90);
      expect(angleForExifOrientation(3), 180);
      expect(angleForExifOrientation(8), 270);
    });

    test('未知值按正向处理', () {
      expect(angleForExifOrientation(0), 0);
      expect(angleForExifOrientation(2), 0);
      expect(angleForExifOrientation(99), 0);
    });
  });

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

    test('EXIF=6 陷阱：原始像素已正向、0° 试认最好时返回 0（只修 EXIF）', () {
      // 当前（显示方向）是侧的、行是竖的；0° 试认（原始像素）横向认得好。
      // 返回 0 绝不是“不用转”，调用方必须据此修正 EXIF 并采用 0° 试认结果。
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            0: horizontal('北京市东城区东华门大街1号', 0.92),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 90,
        ),
        0,
      );
    });

    test('EXIF=8 陷阱：0° 试认最好时返回 0', () {
      expect(
        decideRotation(
          current: vertical('北京市东城区东华门大街1号', 0.9),
          trials: {
            0: horizontal('北京市东城区东华门大街1号', 0.92),
            90: result([('张三', 0.4)]),
            180: result([('张三', 0.5)]),
          },
          nativeAngle: 270,
        ),
        0,
      );
    });

    test('0° 最好时不受 1.25× 限制：只好一点也修正 EXIF', () {
      // 当前 26 字 × 0.85 = 22.1 分；0° 试认 26 字 × 0.95 = 24.7 分（约 1.12×）。
      // 没有豁免会被 1.25× 门槛拦住、返回 nativeAngle。
      expect(
        decideRotation(
          current: horizontal('北京市东城区东华门大街1号', 0.85),
          trials: {
            0: horizontal('北京市东城区东华门大街1号', 0.95),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 90,
        ),
        0,
      );
    });

    test('90° 最好时仍受 1.25× 限制：只好一点不转', () {
      // 当前 26 字 × 0.85 = 22.1 分；90° 试认 26 字 × 0.95 = 24.7 分（约 1.12×）→ 不转。
      expect(
        decideRotation(
          current: horizontal('北京市东城区东华门大街1号', 0.85),
          trials: {
            0: result([('张三', 0.5)]),
            90: horizontal('北京市东城区东华门大街1号', 0.95),
            180: result([('张三', 0.4)]),
          },
          nativeAngle: 270,
        ),
        270,
      );
    });

    test('短路删除的直接测试：当前看着正向、0° 试认明显更好时返回 0 而不是 nativeAngle', () {
      // 当前 26 字 × 0.7 = 18.2 分；0° 试认 26 字 × 0.95 = 24.7 分（约 1.36×）。
      // 若 looksUpright 短路还在，会直接返回 nativeAngle=270。
      expect(
        decideRotation(
          current: horizontal('北京市东城区东华门大街1号', 0.7),
          trials: {
            0: horizontal('北京市东城区东华门大街1号', 0.95),
            90: result([('张三', 0.5)]),
            180: result([('张三', 0.4)]),
          },
          nativeAngle: 270,
        ),
        0,
      );
    });

    test('当前已是最好方向时返回 nativeAngle（不是 0）', () {
      expect(
        decideRotation(
          current: horizontal('北京市东城区东华门大街1号', 0.9),
          trials: {
            0: result([('张三', 0.5)]),
            180: result([('张三', 0.4)]),
            270: result([('张三', 0.5)]),
          },
          nativeAngle: 90,
        ),
        90,
      );
    });

    test('各方向都认不出时返回 nativeAngle，保持当前方向', () {
      expect(
        decideRotation(
          current: const OcrResult(status: OcrStatus.empty),
          trials: {
            0: const OcrResult(status: OcrStatus.empty),
            180: const OcrResult(status: OcrStatus.empty),
            270: const OcrResult(status: OcrStatus.empty),
          },
          nativeAngle: 90,
        ),
        90,
      );
    });
  });
}
