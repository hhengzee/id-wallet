import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_service.dart';

/// autoOrient 全流程测试：mock 平台通道 `com.home.idwallet/vision_ocr`，
/// 按脚本返回 Vision 的识别结果，验证方向判断 → 旋转 → 缓存的整条链路。
///
/// 背景：上一轮只测了纯函数，没测 autoOrient 本身；用户实测转正没生效。
/// 这轮用 mock 通道把倒置 / 横置 / 正向 / 无文字四种照片都走一遍。

Map<String, Object> line(
  String text,
  double confidence, {
  double width = 0.5,
  double height = 0.08,
}) => {
      'text': text,
      'confidence': confidence,
      'x': 0.1,
      'y': 0.5,
      'width': width,
      'height': height,
    };

List<Map<String, Object>> goodHorizontal() => [
      line('中华人民共和国居民身份证', 0.92),
      line('姓名张三性别男', 0.9),
      line('公民身份号码110101199001011234', 0.93),
    ];

/// 同 goodHorizontal，但置信度可调（用于“只好约 1.1×”的临界用例）。
List<Map<String, Object>> goodHorizontalAt(double conf) => [
      line('中华人民共和国居民身份证', conf),
      line('姓名张三性别男', conf),
      line('公民身份号码110101199001011234', conf),
    ];

List<Map<String, Object>> poorGarbage() => [
      line('张三', 0.4),
      line('X', 0.3),
    ];

List<Map<String, Object>> tallVertical() => [
      line('中华人民共和国居民身份证', 0.9, width: 0.06, height: 0.4),
      line('姓名张三性别男', 0.88, width: 0.05, height: 0.35),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.home.idwallet/vision_ocr');

  late List<(String, int?)> calls;

  setUp(() {
    OcrService.debugOverrideSupported = true;
    calls = [];
  });

  tearDown(() {
    OcrService.debugOverrideSupported = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// 按 [script] 搭 mock 通道：
  /// - [recognize]：第一次 recognizeText 的返回；
  /// - [recognizeAfterRotate]：rotateImage 成功后，再次 recognizeText 的返回；
  /// - [oriented]：recognizeTextWithOrientation 按角度的返回；
  /// - [rotateOk]：rotateImage 的返回；
  /// - [exif]：imageOrientation 返回的 EXIF 方向值（1 正向、6 顺时针 90°、
  ///   3 倒置、8 逆时针 90°）。
  void mockChannel({
    required List<Map<String, Object>> Function() recognize,
    required List<Map<String, Object>> Function(int degrees) oriented,
    List<Map<String, Object>> Function()? recognizeAfterRotate,
    bool rotateOk = true,
    int exif = 1,
  }) {
    var rotated = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      // 注意：arguments 解码后是 Map<Object?, Object?>，
      // 不能直接 as Map<String, dynamic>（会抛 TypeError）。
      final args = call.arguments as Map?;
      calls.add((call.method, args?['degrees'] as int?));
      switch (call.method) {
        case 'imageOrientation':
          return exif;
        case 'recognizeText':
          return rotated && recognizeAfterRotate != null
              ? recognizeAfterRotate()
              : recognize();
        case 'recognizeTextWithOrientation':
          final degrees = (call.arguments as Map)['degrees'] as int;
          return oriented(degrees);
        case 'rotateImage':
          rotated = true;
          return rotateOk;
        default:
          return null;
      }
    });
  }

  bool rotateCalledWith(int degrees) => calls.any((c) =>
      c.$1 == 'rotateImage' && c.$2 == degrees);

  test('倒置照片：先认不好、180° 认得好 → 转 180° 并重认', () async {
    mockChannel(
      recognize: poorGarbage,
      oriented: (degrees) =>
          degrees == 180 ? goodHorizontal() : poorGarbage(),
      recognizeAfterRotate: goodHorizontal,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/upside_down.jpg');
    expect(rotated, 180);
    expect(rotateCalledWith(180), isTrue);
    // 旋转后重新识别的结果进了缓存，随后的 recognize 直接用它。
    final fresh =
        await OcrService.instance.recognize('/tmp/upside_down.jpg');
    expect(fresh.text, contains('居民身份证'));
  });

  test('横置照片：分数够但行是竖的 → 转 90°', () async {
    mockChannel(
      recognize: tallVertical,
      oriented: (degrees) =>
          degrees == 90 ? goodHorizontal() : poorGarbage(),
      recognizeAfterRotate: goodHorizontal,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/sideways.jpg');
    expect(rotated, 90);
    expect(rotateCalledWith(90), isTrue);
  });

  test('横置照片：270° 认得好 → 转 270°', () async {
    mockChannel(
      recognize: tallVertical,
      oriented: (degrees) =>
          degrees == 270 ? goodHorizontal() : poorGarbage(),
      recognizeAfterRotate: goodHorizontal,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/sideways270.jpg');
    expect(rotated, 270);
    expect(rotateCalledWith(270), isTrue);
  });

  test('正向照片：试认照常跑、认得好且行横向 → 不转，不调 rotateImage', () async {
    mockChannel(
      recognize: goodHorizontal,
      oriented: (_) => poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/upright.jpg');
    expect(rotated, 0);
    expect(
        calls.any((c) => c.$1 == 'rotateImage'), isFalse);
    // 快路径已删：即使首认看着正向，也要跑完三个方向的试认再定。
    expect(
        calls.any((c) => c.$1 == 'recognizeTextWithOrientation'),
        isTrue);
    // 返回的是首认结果（缓存）。
    final fresh = await OcrService.instance.recognize('/tmp/upright.jpg');
    expect(fresh.text, contains('居民身份证'));
  });

  test('无文字照片：各方向都认不出 → 不转，保持原图', () async {
    mockChannel(
      recognize: () => [],
      oriented: (_) => [],
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/blank.jpg');
    expect(rotated, 0);
    expect(calls.any((c) => c.$1 == 'rotateImage'), isFalse);
  });

  test('旋转失败时保持原图、不抛错，返回 0', () async {
    mockChannel(
      recognize: poorGarbage,
      oriented: (degrees) =>
          degrees == 180 ? goodHorizontal() : poorGarbage(),
      rotateOk: false,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/rotate_fail.jpg');
    expect(rotated, 0);
    expect(rotateCalledWith(180), isTrue);
  });

  test('EXIF=6 陷阱：原始像素已正向、0° 试认最好 → 只修正 EXIF（rotateImage 0°），并用 0° 试认结果做后续识别', () async {
    // 首认（显示方向）是侧的：行是竖的；0° 试认（原始像素）横向认得好。
    mockChannel(
      exif: 6,
      recognize: tallVertical,
      oriented: (degrees) =>
          degrees == 0 ? goodHorizontal() : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/exif_trap6.jpg');
    expect(rotated, 0);
    expect(rotateCalledWith(0), isTrue);
    expect(calls.where((c) => c.$1 == 'rotateImage').length, 1);
    // 随后识别用的是 0° 试认的好结果（3 行、带证件号行），
    // 不是侧置的首认结果（2 行、无证件号行）。
    final fresh =
        await OcrService.instance.recognize('/tmp/exif_trap6.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('公民身份号码'));
  });

  test('EXIF=8 陷阱：0° 试认最好 → 只修正 EXIF，并用 0° 试认结果', () async {
    mockChannel(
      exif: 8,
      recognize: tallVertical,
      oriented: (degrees) =>
          degrees == 0 ? goodHorizontal() : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/exif_trap8.jpg');
    expect(rotated, 0);
    expect(rotateCalledWith(0), isTrue);
    final fresh =
        await OcrService.instance.recognize('/tmp/exif_trap8.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('公民身份号码'));
  });

  test('EXIF=6 但显示已正向：0° 试认更差 → 不修正 EXIF，不调 rotateImage', () async {
    mockChannel(
      exif: 6,
      recognize: goodHorizontal,
      oriented: (_) => poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/exif6_upright.jpg');
    expect(rotated, 0);
    expect(calls.any((c) => c.$1 == 'rotateImage'), isFalse);
    final fresh =
        await OcrService.instance.recognize('/tmp/exif6_upright.jpg');
    expect(fresh.text, contains('居民身份证'));
  });

  test('首认看着正向但 EXIF=3：0° 试认明显更好 → 修正 EXIF，不直接返回', () async {
    // 首认：倒置文字，几何上照样横向、分数过线（看着正向）；
    // 0° 试认：原始像素正向，分数明显更高（多一行、置信度更高）。
    mockChannel(
      exif: 3,
      recognize: () => [
            line('中华人民共和国居民身份证', 0.7),
            line('姓名张三性别男', 0.7),
            line('公民身份号码110101199001011234', 0.7),
          ],
      oriented: (degrees) => degrees == 0
          ? [
              line('中华人民共和国居民身份证', 0.95),
              line('姓名张三性别男', 0.95),
              line('公民身份号码110101199001011234', 0.95),
              line('住址北京市东城区东华门大街1号', 0.95),
            ]
          : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/upside_down_exif3.jpg');
    expect(rotated, 0);
    expect(rotateCalledWith(0), isTrue);
    final fresh =
        await OcrService.instance.recognize('/tmp/upside_down_exif3.jpg');
    expect(fresh.text, contains('住址'));
  });

  test('EXIF 修正失败时保留首认结果、不抛错，返回 0', () async {
    mockChannel(
      exif: 6,
      recognize: tallVertical,
      oriented: (degrees) =>
          degrees == 0 ? goodHorizontal() : poorGarbage(),
      rotateOk: false,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/exif_trap_fail.jpg');
    expect(rotated, 0);
    expect(rotateCalledWith(0), isTrue);
    // 修正失败：随后识别退回首认结果（2 行）。
    final fresh =
        await OcrService.instance.recognize('/tmp/exif_trap_fail.jpg');
    expect(fresh.lines.length, 2);
  });

  test('正面情况：EXIF=6、首认高分横行、0° 试认只好约 1.1× → 仍修正 EXIF（0° 豁免 1.25× 门槛）', () async {
    // 首认 42 字 × 0.85 = 35.7 分；0° 试认 42 字 × 0.95 = 39.9 分（约 1.12×）。
    // 没有 0° 豁免会被 1.25× 门槛拦住；没有 Fix 1 的快路径删除，
    // 首认看着正向会直接返回、连试认都不跑。
    mockChannel(
      exif: 6,
      recognize: () => goodHorizontalAt(0.85),
      oriented: (degrees) =>
          degrees == 0 ? goodHorizontalAt(0.95) : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/front_case.jpg');
    expect(rotated, 0);
    expect(calls.where((c) => c.$1 == 'rotateImage').length, 1);
    expect(rotateCalledWith(0), isTrue);
    final fresh =
        await OcrService.instance.recognize('/tmp/front_case.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('公民身份号码'));
  });

  test('EXIF=1 洞：首认高分横行、90° 试认明显更好 → 转 90°', () async {
    mockChannel(
      exif: 1,
      recognize: () => goodHorizontalAt(0.85),
      oriented: (degrees) => degrees == 90
          ? [
              line('中华人民共和国居民身份证', 0.95),
              line('姓名张三性别男', 0.95),
              line('公民身份号码110101199001011234', 0.95),
              line('住址北京市东城区东华门大街1号', 0.95),
            ]
          : poorGarbage(),
      recognizeAfterRotate: goodHorizontal,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/exif1_hole.jpg');
    expect(rotated, 90);
    expect(rotateCalledWith(90), isTrue);
  });

  test('EXIF=8 对称：首认高分横行、0° 试认只好约 1.1× → 仍修正 EXIF', () async {
    mockChannel(
      exif: 8,
      recognize: () => goodHorizontalAt(0.85),
      oriented: (degrees) =>
          degrees == 0 ? goodHorizontalAt(0.95) : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/front_case8.jpg');
    expect(rotated, 0);
    expect(calls.where((c) => c.$1 == 'rotateImage').length, 1);
    expect(rotateCalledWith(0), isTrue);
    final fresh =
        await OcrService.instance.recognize('/tmp/front_case8.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('公民身份号码'));
  });

  test('一正一侧对照：正面（首认高分横行）与反面（首认侧置）都触发 EXIF 修正', () async {
    // 正反两面同一次添加：正面首认看着正向、反面首认侧置；1.0.11 只修了反面。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map?;
      final path = args?['path'] as String? ?? '';
      calls.add((call.method, args?['degrees'] as int?));
      final isFront = path.contains('front');
      switch (call.method) {
        case 'imageOrientation':
          return 6;
        case 'recognizeText':
          return isFront ? goodHorizontalAt(0.85) : tallVertical();
        case 'recognizeTextWithOrientation':
          final degrees = (call.arguments as Map)['degrees'] as int;
          return degrees == 0 ? goodHorizontal() : poorGarbage();
        case 'rotateImage':
          return true;
        default:
          return null;
      }
    });
    final frontRotated =
        await OcrService.instance.autoOrient('/tmp/front_pair.jpg');
    expect(frontRotated, 0);
    final backRotated =
        await OcrService.instance.autoOrient('/tmp/back_pair.jpg');
    expect(backRotated, 0);
    expect(
        calls.where((c) => c.$1 == 'rotateImage' && c.$2 == 0).length, 2);
  });
}
