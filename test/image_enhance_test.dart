import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/image_enhance.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/ocr_service.dart';
import 'package:id_wallet/services/ocr/validators.dart';
import 'package:image/image.dart' as img;

/// 识别前图像增强 + 双路合并测试（第 1 项）。
///
/// 底线：原图行一行都不少；增强图只在“同一位置、置信度明显更高”
/// 时才替换，正常印刷字的合并结果与原图一致。

OcrLine line(
  String text,
  double confidence, {
  double x = 0.1,
  double y = 0.5,
  double width = 0.5,
  double height = 0.08,
}) =>
    OcrLine(
      text: text,
      confidence: confidence,
      x: x,
      y: y,
      width: width,
      height: height,
    );

/// Luhn-valid Visa test card number, generated at runtime from a fixed
/// test prefix (never a real card number).
String _luhnValid16(String prefix15) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix15$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $prefix15');
}

String _grouped(String number) =>
    '${number.substring(0, 4)} ${number.substring(4, 8)} '
    '${number.substring(8, 12)} ${number.substring(12, 16)}';

/// 正确的测试卡号（分组形式）与一位读错的版本（末位 +1）。
final _visaCard = _luhnValid16('411111111111111');
final _visaCardGrouped = _grouped(_visaCard);
final _visaCardWrongGrouped = _grouped(
  '${_visaCard.substring(0, 15)}${(int.parse(_visaCard[15]) + 1) % 10}',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mergeOcrLines', () {
    test('增强图同位置更高置信度的行替换原图行', () {
      final base = [
        line(_visaCardGrouped, 0.55, y: 0.5),
        line('中国银行', 0.9, y: 0.7),
      ];
      final enhanced = [
        line(_visaCardGrouped, 0.93, y: 0.5),
        line('中国银行', 0.9, y: 0.7),
      ];
      final merged = mergeOcrLines(base, enhanced);
      expect(merged.length, 2);
      expect(merged[1].text, _visaCardGrouped);
      expect(merged[1].confidence, 0.93);
    });

    test('增强图置信度只高一点点时不替换（噪声级差异不换行）', () {
      final base = [line(_visaCardGrouped, 0.9, y: 0.5)];
      final enhanced = [line(_visaCardWrongGrouped, 0.92, y: 0.5)];
      final merged = mergeOcrLines(base, enhanced);
      expect(merged.length, 1);
      // 只高 0.02，没过 +0.05 的门槛：保留原图读数，不采增强版。
      expect(merged.first.text, _visaCardGrouped);
    });

    test('增强图新认出的行（原图没有）补进来，低置信度的不补', () {
      final base = [line('中国银行', 0.9, y: 0.7)];
      final enhanced = [
        line('中国银行', 0.9, y: 0.7),
        line('VALID THRU 06/31', 0.8, y: 0.3),
        line('???', 0.2, y: 0.1),
      ];
      final merged = mergeOcrLines(base, enhanced);
      expect(merged.map((l) => l.text),
          ['中国银行', 'VALID THRU 06/31']);
    });

    test('原图行一行都不少：增强图少认了也不丢', () {
      final base = [
        line('中国银行', 0.9, y: 0.7),
        line(_visaCardGrouped, 0.55, y: 0.5),
      ];
      final merged = mergeOcrLines(base, const []);
      expect(merged.length, 2);
    });

    test('正常印刷字：两路相同，合并结果与原图一致', () {
      final base = [
        line('中国银行', 0.92, y: 0.7),
        line(_visaCardGrouped, 0.91, y: 0.5),
        line('VALID THRU 06/31', 0.9, y: 0.3),
      ];
      final merged = mergeOcrLines(base, List.of(base));
      expect(merged.map((l) => l.text).toList(),
          base.map((l) => l.text).toList());
      expect(merged.map((l) => l.confidence).toList(),
          base.map((l) => l.confidence).toList());
    });

    test('合并后按从上到下、行内从左到右排序', () {
      final base = [line('第二行', 0.9, y: 0.5)];
      final enhanced = [line('第一行', 0.9, y: 0.7)];
      final merged = mergeOcrLines(base, enhanced);
      expect(merged.map((l) => l.text).toList(), ['第一行', '第二行']);
    });
  });

  group('enhanceImageBytes', () {
    test('低对比度图的亮度范围被拉开，尺寸不变', () async {
      // 左半边 120、右半边 100 的灰图（范围 20），JPEG 往返后量。
      final image = img.Image(width: 60, height: 40);
      for (var y = 0; y < image.height; y++) {
        for (var x = 0; x < image.width; x++) {
          final v = x < 30 ? 120 : 100;
          image.setPixel(x, y, img.ColorRgb8(v, v, v));
        }
      }
      int range(List<int> bytes) {
        final decoded = img.decodeImage(Uint8List.fromList(bytes))!;
        var min = 255;
        var max = 0;
        for (var y = 0; y < decoded.height; y++) {
          for (var x = 0; x < decoded.width; x++) {
            final v = decoded.getPixel(x, y).r.toInt();
            if (v < min) min = v;
            if (v > max) max = v;
          }
        }
        return max - min;
      }

      final originalBytes = img.encodeJpg(image, quality: 90);
      final enhancedBytes = await enhanceImageBytes(
        Uint8List.fromList(originalBytes),
      );
      expect(enhancedBytes, isNotNull);
      final enhanced = img.decodeImage(enhancedBytes!)!;
      expect(enhanced.width, 60);
      expect(enhanced.height, 40);
      expect(range(enhancedBytes), greaterThan(range(originalBytes)));
    });

    test('解码失败返回 null', () async {
      expect(
        await enhanceImageBytes(Uint8List.fromList([1, 2, 3, 4])),
        isNull,
      );
    });
  });

  group('recognizeEnhanced', () {
    const channel = MethodChannel('com.home.idwallet/vision_ocr');

    setUp(() {
      OcrService.debugOverrideSupported = true;
    });

    tearDown(() {
      OcrService.debugOverrideSupported = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('浮雕卡号原图读错、增强图读对时合并取读对的一路', () async {
      final dir = await Directory.systemTemp.createTemp('ocr_enhanced');
      try {
        final image = img.Image(width: 60, height: 40);
        img.fill(image, color: img.ColorRgb8(200, 200, 200));
        final path = '${dir.path}/card.jpg';
        await File(path).writeAsBytes(img.encodeJpg(image, quality: 90));

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'recognizeText') return null;
          final calledPath = (call.arguments as Map)['path'] as String;
          if (calledPath.endsWith('.enhanced.jpg')) {
            // 增强图：卡号读对且置信度高。
            return [
              {
                'text': _visaCardGrouped,
                'confidence': 0.93,
                'x': 0.1,
                'y': 0.5,
                'width': 0.5,
                'height': 0.08,
              },
            ];
          }
          // 原图：浮雕字读错一位且置信度低。
          return [
            {
              'text': _visaCardWrongGrouped,
              'confidence': 0.55,
              'x': 0.1,
              'y': 0.5,
              'width': 0.5,
              'height': 0.08,
            },
          ];
        });

        final result =
            await OcrService.instance.recognizeEnhanced(path);
        expect(result.status, OcrStatus.ok);
        expect(result.lines.length, 1);
        expect(result.lines.first.text, _visaCardGrouped);
        // 增强临时文件用完即删。
        expect(await File('$path.enhanced.jpg').exists(), isFalse);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('原图文件不存在时原样返回原图识别结果', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'recognizeText') return null;
        return [
          {
            'text': '中国银行',
            'confidence': 0.9,
            'x': 0.1,
            'y': 0.7,
            'width': 0.5,
            'height': 0.08,
          },
        ];
      });

      final result = await OcrService.instance
          .recognizeEnhanced('/nonexistent/card.jpg');
      expect(result.status, OcrStatus.ok);
      expect(result.lines.map((l) => l.text), ['中国银行']);
    });
  });
}
