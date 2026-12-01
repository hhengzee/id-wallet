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

/// 身份证反面（国徽面）文字稀疏：三行、置信度偏低（可调），
/// 41 字 × 0.55 ≈ 22.6 分——与 1.0.13 真机反面首认 26.3 分同量级，
/// 低于 looksUpright 门槛（置信度 < 0.6）。
List<Map<String, Object>> sparseBackSideAt(double conf) => [
      line('中华人民共和国居民身份证', conf),
      line('签发机关北京市公安局', conf),
      line('有效期限2020.01-2040.01', conf),
    ];

List<Map<String, Object>> sparseBackSide() => sparseBackSideAt(0.55);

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
    var rotatedDegrees = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      // 注意：arguments 解码后是 Map<Object?, Object?>，
      // 不能直接 as Map<String, dynamic>（会抛 TypeError）。
      final args = call.arguments as Map?;
      calls.add((call.method, args?['degrees'] as int?));
      switch (call.method) {
        case 'imageOrientation':
          return exif;
        case 'imageSize':
          // 模拟真实像素尺寸：旋转前 100×200；90°/270° 旋转后
          // 宽高互换，0°/180° 不变。供 rotateImageBy 的旋转后验。
          if (rotated &&
              (rotatedDegrees == 90 || rotatedDegrees == 270)) {
            return <int>[200, 100];
          }
          return <int>[100, 200];
        case 'recognizeText':
          return rotated && recognizeAfterRotate != null
              ? recognizeAfterRotate()
              : recognize();
        case 'recognizeTextWithOrientation':
          final degrees = (call.arguments as Map)['degrees'] as int;
          return oriented(degrees);
        case 'rotateImage':
          rotated = true;
          rotatedDegrees = (call.arguments as Map)['degrees'] as int;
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
    // 调试行注明原因：首认文字不足。
    final debug = OcrService.instance.orientationDebug('/tmp/blank.jpg');
    expect(debug, contains('文字不足'));
    expect(debug, contains('无法确认方向'));
  });

  test('首认文字不足：即使几何证据指向 0°，也不修正 EXIF', () async {
    // 首认只有一两个字（2 字 × 0.3），行是横的、两个侧置试认
    // 的行也不是横的——几何上像 0°，但文字太少，可能是噪声，
    // 不能凭此修正 EXIF；保持原图、不调 rotateImage。
    mockChannel(
      exif: 6,
      recognize: () => [line('张', 0.3), line('X', 0.3)],
      oriented: (degrees) => degrees == 180
          ? poorGarbage()
          : [line('张三', 0.4, width: 0.06, height: 0.4)],
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/too_few_chars.jpg');
    expect(rotated, 0);
    expect(calls.any((c) => c.$1 == 'rotateImage'), isFalse);
    final debug =
        OcrService.instance.orientationDebug('/tmp/too_few_chars.jpg');
    expect(debug, contains('文字不足'));
    expect(debug, contains('无法确认方向'));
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

  test('EXIF=8：原始像素已正向 → 只修正 EXIF（rotateImage 0°），并用首认结果做后续识别', () async {
    // Fix G 后首认看原始像素（正向、横向高分），不再看侧置的显示图；
    // 试认 {90°, 180°, 270°} 都是侧置/倒置、认得差 → 只修正 EXIF。
    mockChannel(
      exif: 8,
      recognize: goodHorizontal,
      oriented: (_) => poorGarbage(),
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

  test('EXIF=3：原始像素倒置、180° 试认明显更好 → 转 180°', () async {
    // EXIF=3 的照片：显示 = 原始像素转 180°。原始像素是倒置的，
    // 首认（原始像素视图）是倒置文字——几何上照样横向、分数过线；
    // 180° 试认（原始像素转 180° = 正向）分数明显更高（多一行、
    // 置信度更高）→ 转 180°。
    mockChannel(
      exif: 3,
      recognize: () => [
            line('中华人民共和国居民身份证', 0.7),
            line('姓名张三性别男', 0.7),
            line('公民身份号码110101199001011234', 0.7),
          ],
      oriented: (degrees) => degrees == 180
          ? [
              line('中华人民共和国居民身份证', 0.95),
              line('姓名张三性别男', 0.95),
              line('公民身份号码110101199001011234', 0.95),
              line('住址北京市东城区东华门大街1号', 0.95),
            ]
          : poorGarbage(),
      recognizeAfterRotate: () => [
            line('中华人民共和国居民身份证', 0.95),
            line('姓名张三性别男', 0.95),
            line('公民身份号码110101199001011234', 0.95),
            line('住址北京市东城区东华门大街1号', 0.95),
          ],
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/upside_down_exif3.jpg');
    expect(rotated, 180);
    expect(rotateCalledWith(180), isTrue);
    final fresh =
        await OcrService.instance.recognize('/tmp/upside_down_exif3.jpg');
    expect(fresh.text, contains('住址'));
  });

  test('倒置银行卡正面：180° 只比首认好约 1.17×（不到 1.25×）→ 仍转 180°', () async {
    // 复现 2026-12-01 真机：民生银行信用卡正面倒置进裁剪页。
    // 首认（倒置文字）38 字 × 0.75 = 28.5 分，行横向；
    // 180° 试认 44 字 × 0.8 = 35.2 分，约 1.17×，不到旧规则的 1.25×——
    // 旧规则返回 0，裁剪页里卡一直是倒的。180° 与 0° 是仅有的两个
    // 横向方向，180° 试认够好且明显胜出就该转。
    mockChannel(
      exif: 1,
      recognize: () => [
            line('中国民生银行标准白金信用卡', 0.75),
            line('CHINAMINSHENGBANK', 0.75),
            line('PLATINUM', 0.75),
          ],
      oriented: (degrees) => degrees == 180
          ? [
              line('中国民生银行标准白金信用卡', 0.8),
              line('CHINAMINSHENGBANK', 0.8),
              line('PLATINUM', 0.8),
              line('山姆会员商店', 0.8),
            ]
          : poorGarbage(),
      recognizeAfterRotate: () => [
            line('中国民生银行标准白金信用卡', 0.8),
            line('CHINAMINSHENGBANK', 0.8),
            line('PLATINUM', 0.8),
            line('山姆会员商店', 0.8),
          ],
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/upside_down_card.jpg');
    expect(rotated, 180);
    expect(rotateCalledWith(180), isTrue);
    final fresh =
        await OcrService.instance.recognize('/tmp/upside_down_card.jpg');
    expect(fresh.text, contains('山姆会员商店'));
  });

  test('正向银行卡正面：180° 试认略低于首认 → 不转，不误翻', () async {
    // 正向照片：首认 44 字 × 0.8 = 35.2 分；180° 试认（倒置文字）
    // 38 字 × 0.75 = 28.5 分，低于首认 → 不转；EXIF 已是 1，
    // rotateImage 一次也不调。
    mockChannel(
      exif: 1,
      recognize: () => [
            line('中国民生银行标准白金信用卡', 0.8),
            line('CHINAMINSHENGBANK', 0.8),
            line('PLATINUM', 0.8),
            line('山姆会员商店', 0.8),
          ],
      oriented: (degrees) => degrees == 180
          ? [
              line('中国民生银行标准白金信用卡', 0.75),
              line('CHINAMINSHENGBANK', 0.75),
              line('PLATINUM', 0.75),
            ]
          : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/upright_card.jpg');
    expect(rotated, 0);
    expect(calls.any((c) => c.$1 == 'rotateImage'), isFalse);
  });

  test('EXIF 修正失败时保留首认结果、不抛错，返回 0', () async {
    // 原始像素已正向（首认横向高分），EXIF=6 待修正；rotateImage(0)
    // 返回失败 → 保留首认结果。
    mockChannel(
      exif: 6,
      recognize: goodHorizontal,
      oriented: (_) => poorGarbage(),
      rotateOk: false,
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/exif_trap_fail.jpg');
    expect(rotated, 0);
    expect(rotateCalledWith(0), isTrue);
    // 修正失败：随后识别退回首认结果（3 行、带证件号行）。
    final fresh =
        await OcrService.instance.recognize('/tmp/exif_trap_fail.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('公民身份号码'));
  });

  test('分数分支：某试认明显更好 → 转过去（决策逻辑用例）', () async {
    // 首认（原始像素视图）横向认得好；90° 试认分数明显更高
    // （多一行、置信度更高）且够好 → 转 90°。
    // 注：这是分数分支的决策逻辑用例；真实照片里原始像素正向时
    // 旋转后的试认不会比首认更好。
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

  test('一正一侧对照：正面（原始像素正向）只修正 EXIF，反面（原始像素侧置）转 90°', () async {
    // 正反两面同一次添加：正面原始像素已正向、反面原始像素侧置。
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
          // 正面：各方向试认都差（原始像素已正向）；反面：90° 试认正向。
          if (!isFront && degrees == 90) return goodHorizontal();
          return poorGarbage();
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
    expect(backRotated, 90);
    expect(
        calls.where((c) => c.$1 == 'rotateImage' && c.$2 == 0).length, 1);
    expect(
        calls.where((c) => c.$1 == 'rotateImage' && c.$2 == 90).length, 1);
  });

  test('侧置试认抢第一：侧置试认分数高于当前但置信度不达标 → 仍返回 0°（不转）', () async {
    // 首认（原始像素视图）横向认得好（42 字 × 0.7 = 29.4 分）；
    // 90° 试认是侧置文字：72 字 × 0.55 = 39.6 分，分数高于首认
    // 且超过 1.25×（36.8 分），但平均置信度 0.55 没过 0.6 →
    // 不采纳，仍返回 0°。
    mockChannel(
      exif: 1,
      recognize: () => goodHorizontalAt(0.7),
      oriented: (degrees) => degrees == 90
          ? List.generate(
              8,
              (_) => line('侧置文字内容填充行', 0.55,
                  width: 0.06, height: 0.4),
            )
          : poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/sideways_steals.jpg');
    expect(rotated, 0);
    expect(calls.any((c) => c.$1 == 'rotateImage'), isFalse);
  });

  test('正面用例（1.0.12 真机，修正后）：EXIF=6、原始像素已正向 → 首认即正向，只修正 EXIF', () async {
    // 1.0.12 真机调试行：正面 EXIF=6，首认 35.9 分横向=false，
    // best=90°（当前方向）不转。修正后的诊断：正面原始像素是正的，
    // 错的只是 EXIF=6 标签——和反面一样，只修正 EXIF 即可。
    // Fix G 后首认看原始像素（正向、横向高分），不再看侧置的显示图；
    // 试认 {90°, 180°, 270°} 都是侧置/倒置、认得差。
    // 注意：上一轮按“原始像素上下颠倒、只能 180°”写的用例是错的，
    // 已按主代理实测（逆时针转 90° 即正）重写为 0°。
    mockChannel(
      exif: 6,
      recognize: goodHorizontal,
      oriented: (_) => poorGarbage(),
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/front_1_0_12.jpg');
    expect(rotated, 0);
    expect(calls.where((c) => c.$1 == 'rotateImage').length, 1);
    expect(rotateCalledWith(0), isTrue);
    // 随后识别用的是首认（原始像素视图）的好结果（3 行、带证件号行）。
    final fresh =
        await OcrService.instance.recognize('/tmp/front_1_0_12.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('公民身份号码'));
    // 调试行含 best=0°（且不再是误导的 best=90° 当前方向），
    // 含各路试认分数、走的分支是分数分支。
    final debug =
        OcrService.instance.orientationDebug('/tmp/front_1_0_12.jpg');
    expect(debug, contains('best=0°'));
    expect(debug, isNot(contains('best=90°')));
    expect(debug, contains('分数分支'));
    expect(debug, contains('180°='));
    expect(debug, contains('原始像素首认'));
  });

  test('反面用例（1.0.13 真机）：国徽面文字稀疏、首认低分但几何证据明确 → 只修正 EXIF', () async {
    // 1.0.13 真机调试行：反面 EXIF=6，原始像素首认 26.3 分 横向=true，
    // 试认 90°=24.3 分 横向=false / 180°=25.2 分 横向=true /
    // 270°=26.5 分 横向=false，[分数分支] best=0° 但首认不够好，
    // 无法确认方向，保持原图——反面照片没转过来。
    // 根因：分数分支的 looksUpright 门槛（置信度≥0.6）把首认拦住了，
    // 尽管方向证据明确：只有首认的行是横的，两个侧置试认的行都
    // 不是横的。原始像素本身正向，错的只是 EXIF=6 标签，和正面
    // 一样只修正 EXIF 即可。
    mockChannel(
      exif: 6,
      recognize: sparseBackSide,
      oriented: (degrees) {
        switch (degrees) {
          // 侧置试认：行是竖的；270° 分数甚至高于首认 1.25×（真实数据
          // 26.5 > 26.3），但置信度 0.55 不达标——decideRotation 先卡
          // 置信度，bestAngle 仍为 0。
          case 90:
            return List.generate(
              5,
              (_) => line('侧置文字内容填充行', 0.55,
                  width: 0.06, height: 0.4),
            );
          case 180:
            // 180° 试认行横向、分数略低于首认（真实数据 25.2 < 26.3）。
            return sparseBackSideAt(0.5);
          case 270:
            return List.generate(
              6,
              (_) => line('侧置文字内容填充行', 0.55,
                  width: 0.06, height: 0.4),
            );
          default:
            return poorGarbage();
        }
      },
    );
    final rotated =
        await OcrService.instance.autoOrient('/tmp/back_1_0_13.jpg');
    expect(rotated, 0);
    expect(calls.where((c) => c.$1 == 'rotateImage').length, 1);
    expect(rotateCalledWith(0), isTrue);
    // 随后识别用的是首认（原始像素视图）的结果。
    final fresh =
        await OcrService.instance.recognize('/tmp/back_1_0_13.jpg');
    expect(fresh.lines.length, 3);
    expect(fresh.text, contains('签发机关'));
    // 调试行含 best=0° 与“已修正 EXIF”，以及每路的字符数/置信度。
    final debug =
        OcrService.instance.orientationDebug('/tmp/back_1_0_13.jpg');
    expect(debug, contains('best=0°'));
    expect(debug, contains('已修正 EXIF'));
    expect(debug, contains('分数分支'));
    expect(debug, contains('41字'));
    expect(debug, contains('0.55'));
    expect(debug, contains('270°='));
  });
}
