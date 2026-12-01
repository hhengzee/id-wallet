import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/screens/photo_crop_screen.dart';
import 'package:id_wallet/services/photo_add_flow.dart';
import 'package:image/image.dart' as img;

/// 确认裁剪的等待反馈：点确认瞬间出现转圈、按钮置灰不可再点，
/// 裁剪 + 识别做完后才进入下一步。
/// 测试图片用 image 包现场生成，不用任何真实证件照片。
void main() {
  late Directory tmpDir;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('id_wallet_crop_spinner');
  });

  tearDown(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 生成一张 width×height 的纯色 PNG，返回路径。
  String makePng(int width, int height) {
    final image = img.Image(width: width, height: height);
    img.fill(image, color: img.ColorRgb8(200, 30, 30));
    final file = File('${tmpDir.path}/test.png');
    file.writeAsBytesSync(img.encodePng(image));
    return file.path;
  }

  testWidgets('点确认裁剪：转圈立刻出现、确认按钮置灰，完成后返回裁剪结果',
      (tester) async {
    final path = makePng(400, 300);
    ({math.Rectangle<int> rect, int quarterTurns})? result;
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return ElevatedButton(
              onPressed: () async {
                result = await Navigator.of(context).push<
                    ({math.Rectangle<int> rect, int quarterTurns})>(
                  MaterialPageRoute(
                    builder: (_) => PhotoCropScreen(imagePath: path),
                  ),
                );
              },
              child: const Text('open crop'),
            );
          },
        ),
      ),
    );
    // FileImage 解析是真实异步 I/O，FakeAsync 区里等不到：
    // 先在 runAsync 里 precache 进图片缓存，裁剪页解析时命中缓存。
    await tester.runAsync(() async {
      await precacheImage(FileImage(File(path)), ctx);
    });
    await tester.tap(find.text('open crop'));
    await tester.pumpAndSettle();
    // 图片尺寸读完、裁剪框初始化后，确认按钮可用。
    final confirmButton = find.widgetWithText(TextButton, '确认裁剪');
    expect(confirmButton, findsOneWidget);
    expect(tester.widget<TextButton>(confirmButton).onPressed, isNotNull);
    expect(
        find.byKey(const ValueKey('crop-confirming-indicator')),
        findsNothing);

    await tester.tap(confirmButton);
    await tester.pump();
    // 点下瞬间：转圈出现、确认按钮置灰不可再点（退出动画进行中）。
    expect(find.byKey(const ValueKey('crop-confirming-indicator')),
        findsOneWidget);
    expect(tester.widget<TextButton>(confirmButton).onPressed, isNull);

    await tester.pumpAndSettle();
    // 工作完成：裁剪页退出、返回裁剪结果（自由裁剪默认整图框）。
    expect(result, isNotNull);
    expect(result!.rect.width, 400);
    expect(result!.rect.height, 300);
    expect(result!.quarterTurns, 0);
  });

  testWidgets('pickWithProgress 进度延迟为 0 时立即显示等待框',
      (tester) async {
    var picked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              await PhotoAddFlow.pickWithProgress<bool>(
                context,
                progressLabel: '正在裁剪照片…',
                progressDelay: Duration.zero,
                pick: () async {
                  await Future.delayed(const Duration(milliseconds: 300));
                  picked = true;
                  return true;
                },
              );
            },
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    // 推进一点 FakeAsync 时间触发零延迟定时器，再一帧建出对话框。
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('正在裁剪照片…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    // 工作完成：等待框消失。
    expect(picked, isTrue);
    expect(find.text('正在裁剪照片…'), findsNothing);
  });

  testWidgets('pickWithProgress 默认延迟 600ms 内不闪等待框', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => PhotoAddFlow.pickWithProgress<bool>(
              context,
              progressLabel: '正在处理照片…',
              pick: () async {
                await Future.delayed(const Duration(milliseconds: 300));
                return true;
              },
            ),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 300ms 就做完：600ms 延迟的等待框全程没出现过。
    expect(find.text('正在处理照片…'), findsNothing);
    await tester.pumpAndSettle();
  });
}
