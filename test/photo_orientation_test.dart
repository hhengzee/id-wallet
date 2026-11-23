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

  group('pickBestOrientation', () {
    test('正向认得最好时选 0°', () {
      final candidates = {
        0: result([('北京市东城区东华门大街1号', 0.9)]),
        90: result([('张三', 0.5)]),
        180: result([('张三', 0.4)]),
        270: result([('张三', 0.5)]),
      };
      expect(pickBestOrientation(candidates), 0);
    });

    test('正向认不出、90°认得好时选 90°', () {
      final candidates = {
        0: result([('X', 0.3)]),
        90: result([('北京市东城区东华门大街1号', 0.9)]),
        180: result([('张三', 0.4)]),
        270: result([('张三', 0.5)]),
      };
      expect(pickBestOrientation(candidates), 90);
    });

    test('倒置（180°）认得最好时选 180°', () {
      final candidates = {
        0: result([('张三', 0.4)]),
        90: result([('张三', 0.5)]),
        180: result([('北京市东城区东华门大街1号', 0.9)]),
        270: result([('张三', 0.5)]),
      };
      expect(pickBestOrientation(candidates), 180);
    });

    test('分数相同时优先 0°，避免无谓旋转', () {
      final same = result([('张三李四王五', 0.9)]);
      final candidates = {0: same, 90: same, 180: same, 270: same};
      expect(pickBestOrientation(candidates), 0);
    });

    test('都认不出时返回 0°（保持原图）', () {
      final candidates = {
        0: const OcrResult(status: OcrStatus.empty),
        90: const OcrResult(status: OcrStatus.empty),
        180: const OcrResult(status: OcrStatus.empty),
        270: const OcrResult(status: OcrStatus.empty),
      };
      expect(pickBestOrientation(candidates), 0);
    });
  });
}
