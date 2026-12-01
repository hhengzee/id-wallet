import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_flow.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/ocr_service.dart';
import 'package:id_wallet/services/ocr/validators.dart';

/// Luhn-valid test card numbers, generated at runtime from a fixed test
/// prefix (never a real card number); failing variants flip the check
/// digit (guaranteed Luhn failure).
String _withCheckDigit(String prefix) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $prefix');
}

String _flipCheckDigit(String number, int by) =>
    '${number.substring(0, number.length - 1)}'
    '${(int.parse(number[number.length - 1]) + by) % 10}';

final _icbcValid = _withCheckDigit('622202123456789');
final _icbcFailA = _flipCheckDigit(_icbcValid, 1);
final _icbcFailB = _flipCheckDigit(_icbcValid, 2);

/// OcrFlow 的 180° 校验驱动重认测试：关键号码校验失败（疑似照片上下颠倒）
/// 时，把图片转 180° 重认一次，通过则采用新结果，否则转回原样。
///
/// 背景（用户实测截图）：银行卡照片上下颠倒后入库，卡号倒置误读、
/// Luhn 校验失败；倒置文字在几何上与正向完全相同，autoOrient 的
/// 几何判断拦不住，分数也过线——校验失败是唯一可靠的信号。
/// mock 通道：首次 recognizeText 返回倒置误读的行；rotateImage(180)
/// 成功后，再次 recognizeText 返回正向重读的行。

Map<String, Object> line(String text, double confidence) => {
      'text': text,
      'confidence': confidence,
      'x': 0.1,
      'y': 0.5,
      'width': 0.5,
      'height': 0.08,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.home.idwallet/vision_ocr');

  setUp(() {
    OcrService.debugOverrideSupported = true;
  });

  tearDown(() {
    OcrService.debugOverrideSupported = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// mock 通道：首次 recognizeText 返回 [firstLines]；
  /// rotateImage 成功后，再次 recognizeText 返回 [retryLines]。
  void mockChannel({
    required List<Map<String, Object>> firstLines,
    required List<Map<String, Object>> retryLines,
    required List<(String, int?)> calls,
  }) {
    var rotated = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map?;
      calls.add((call.method, args?['degrees'] as int?));
      switch (call.method) {
        case 'imageOrientation':
          return 1;
        case 'recognizeText':
          return rotated ? retryLines : firstLines;
        case 'rotateImage':
          rotated = true;
          return true;
        default:
          return null;
      }
    });
  }

  int rotateCount(List<(String, int?)> calls) =>
      calls.where((c) => c.$1 == 'rotateImage').length;

  /// 泵一个带按钮的页面，点按钮跑一次 recognizePhoto，返回解析结果。
  Future<ParsedDocument?> runRecognize(
    WidgetTester tester, {
    required String typeKey,
  }) async {
    ParsedDocument? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await OcrFlow.recognizePhoto(
                  context,
                  typeKey: typeKey,
                  photoPath: '/tmp/retry.jpg',
                );
              },
              child: const Text('识别'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('识别'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('银行卡：卡号 Luhn 失败时转 180° 重认，通过则采用新结果',
      (tester) async {
    final calls = <(String, int?)>[];
    mockChannel(
      firstLines: [
        line('中国工商银行', 0.9),
        line(_icbcFailA, 0.9), // Luhn 失败（倒置误读）
      ],
      retryLines: [
        line('中国工商银行', 0.92),
        line(_icbcValid, 0.93), // Luhn 通过
      ],
      calls: calls,
    );
    final result = await runRecognize(tester, typeKey: 'bank_card');
    expect(result, isNotNull);
    expect(result!.valueOf('card_number'), _icbcValid);
    expect(result.field('card_number')?.hasIssue, isFalse);
    // 只转了一次 180°（没转回去）。
    expect(rotateCount(calls), 1);
    expect(
      calls.any((c) => c.$1 == 'rotateImage' && c.$2 == 180),
      isTrue,
    );
  });

  testWidgets('银行卡：重认后仍不通过时转回原样、保留原结果', (tester) async {
    final calls = <(String, int?)>[];
    mockChannel(
      firstLines: [
        line('中国工商银行', 0.9),
        line(_icbcFailA, 0.9), // Luhn 失败
      ],
      retryLines: [
        line('中国工商银行', 0.9),
        line(_icbcFailB, 0.9), // 仍 Luhn 失败
      ],
      calls: calls,
    );
    final result = await runRecognize(tester, typeKey: 'bank_card');
    expect(result, isNotNull);
    expect(result!.valueOf('card_number'), _icbcFailA);
    expect(result.field('card_number')?.hasIssue, isTrue);
    // 转过去一次、转回来一次。
    expect(rotateCount(calls), 2);
  });

  testWidgets('身份证：校验码失败时转 180° 重认，通过则采用新结果',
      (tester) async {
    final calls = <(String, int?)>[];
    mockChannel(
      firstLines: [
        line('姓名张三', 0.9),
        line('公民身份号码110101199001011238', 0.9), // 校验码不正确
      ],
      retryLines: [
        line('姓名张三', 0.92),
        line('公民身份号码110101199001011237', 0.93), // 校验码通过
      ],
      calls: calls,
    );
    final result = await runRecognize(tester, typeKey: 'id_card');
    expect(result, isNotNull);
    expect(result!.valueOf('id_number'), '110101199001011237');
    expect(result.field('id_number')?.hasIssue, isFalse);
    expect(rotateCount(calls), 1);
  });

  testWidgets('关键号码本来就通过时不旋转', (tester) async {
    final calls = <(String, int?)>[];
    mockChannel(
      firstLines: [
        line('中国工商银行', 0.9),
        line(_icbcValid, 0.93), // Luhn 通过
      ],
      retryLines: [
        line('中国工商银行', 0.9),
        line(_icbcValid, 0.93),
      ],
      calls: calls,
    );
    final result = await runRecognize(tester, typeKey: 'bank_card');
    expect(result, isNotNull);
    expect(result!.valueOf('card_number'), _icbcValid);
    expect(rotateCount(calls), 0);
  });
}
