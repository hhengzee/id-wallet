import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/screens/document_edit_screen.dart';
import 'package:id_wallet/services/ocr/image_enhance.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/ocr_service.dart';
import 'package:image/image.dart' as img;

/// “识别原文”诊断出口测试：
///
/// - 双路合并时每行标来源（原图/增强图），调试文本里能看出
///   最终进解析器的那组行是哪路读出的；
/// - recognizeEnhanced 后服务侧记下调试文本，失败/回落时也有
///   一行原因说明，不静默；
/// - 弹窗可查看原文、一键复制（剪贴板收到同一份文本）。
///
/// 注意：测试里不用真实卡号，只用通用文字行。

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OcrLine.source', () {
    test('fromMap 默认来源是原图', () {
      final parsed = OcrLine.fromMap({
        'text': '中国银行',
        'confidence': 0.9,
      });
      expect(parsed.source, 'raw');
    });

    test('copyWith 可改来源，其他字段不变', () {
      final original = line('中国银行', 0.9);
      final copied = original.copyWith(source: 'enhanced');
      expect(copied.source, 'enhanced');
      expect(copied.text, '中国银行');
      expect(copied.confidence, 0.9);
    });
  });

  group('mergeOcrLines 来源标记', () {
    test('保留的原图行标原图，胜出的增强行与补入的行标增强', () {
      final base = [
        line('中国银行', 0.9, y: 0.7),
        line('VALID THRU 06/31', 0.55, y: 0.3),
      ];
      final enhanced = [
        line('中国银行', 0.9, y: 0.7),
        // 同位置、置信度高出 0.05 以上：替换并标增强。
        line('VALID THRU 06/31', 0.93, y: 0.3),
        // 原图没有的新行：补入并标增强。
        line('VISA', 0.8, y: 0.1),
      ];
      final merged = mergeOcrLines(base, enhanced);
      expect(merged.map((l) => l.text).toList(), [
        '中国银行',
        'VALID THRU 06/31',
        'VISA',
      ]);
      final byText = {for (final l in merged) l.text: l.source};
      expect(byText['中国银行'], 'raw');
      expect(byText['VALID THRU 06/31'], 'enhanced');
      expect(byText['VISA'], 'enhanced');
    });
  });

  group('recognizeEnhanced 调试文本', () {
    const channel = MethodChannel('com.home.idwallet/vision_ocr');

    setUp(() {
      OcrService.debugOverrideSupported = true;
    });

    tearDown(() {
      OcrService.debugOverrideSupported = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('合并后记下调试文本：每行来源与置信度齐全', () async {
      final dir = await Directory.systemTemp.createTemp('ocr_debug');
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
            return [
              {
                'text': 'VALID THRU 06/31',
                'confidence': 0.93,
                'x': 0.1,
                'y': 0.3,
                'width': 0.5,
                'height': 0.08,
              },
            ];
          }
          return [
            {
              'text': '中国银行',
              'confidence': 0.9,
              'x': 0.1,
              'y': 0.7,
              'width': 0.5,
              'height': 0.08,
            },
            {
              'text': 'VALID THRU 06/31',
              'confidence': 0.55,
              'x': 0.1,
              'y': 0.3,
              'width': 0.5,
              'height': 0.08,
            },
          ];
        });

        final result = await OcrService.instance.recognizeEnhanced(path);
        expect(result.status, OcrStatus.ok);
        final debug = OcrService.instance.recognitionDebug(path);
        expect(debug, isNotNull);
        // 标题含两路行数，行含来源与置信度。
        expect(debug, contains('合并后 2 行（原图 2 行，增强图 1 行）'));
        expect(debug, contains('[原图 0.90] 中国银行'));
        expect(debug, contains('[增强 0.93] VALID THRU 06/31'));
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('增强失败时也有调试文本，写明未做合并', () async {
      final dir = await Directory.systemTemp.createTemp('ocr_debug_fail');
      try {
        // 无法解码的图片：增强返回 null，回落原图结果。
        final path = '${dir.path}/bad.jpg';
        await File(path).writeAsBytes([1, 2, 3, 4]);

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

        final result = await OcrService.instance.recognizeEnhanced(path);
        expect(result.status, OcrStatus.ok);
        final debug = OcrService.instance.recognitionDebug(path);
        expect(debug, contains('增强失败，未做合并'));
        expect(debug, contains('[原图 0.90] 中国银行'));
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('showOcrDebugDialog', () {
    testWidgets('弹窗展示原文，点复制后剪贴板收到同一份文本', (tester) async {
      const debugText = '合并后 2 行（原图 2 行，增强图 1 行）\n'
          '[原图 0.90] 中国银行\n'
          '[增强 0.93] VALID THRU 06/31';
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showOcrDebugDialog(context, debugText),
                child: const Text('识别原文'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('识别原文'));
      await tester.pumpAndSettle();
      expect(find.textContaining('中国银行'), findsOneWidget);
      expect(find.textContaining('增强 0.93'), findsOneWidget);
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(copied, debugText);
      expect(find.text('已复制识别原文'), findsOneWidget);
    });
  });
}
