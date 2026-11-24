import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/photo_crop_screen.dart';
import 'package:id_wallet/screens/photo_viewer.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:image/image.dart' as img;

/// 照片裁剪与全屏查看（第 4 条）：纯 Dart 裁剪、坐标换算、查看器渲染。
/// 测试图片用 image 包现场生成，不用任何真实证件照片。
void main() {
  late Directory tmpDir;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('id_wallet_crop_test');
  });

  tearDown(() {
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  /// 生成一张 width×height 的纯色 PNG，返回路径。
  String makePng(int width, int height, {String name = 'test.png'}) {
    final image = img.Image(width: width, height: height);
    img.fill(image, color: img.ColorRgb8(200, 30, 30));
    final file = File('${tmpDir.path}/$name');
    file.writeAsBytesSync(img.encodePng(image));
    return file.path;
  }

  DocumentPhoto fakePhoto(String path, {String label = '正面'}) =>
      DocumentPhoto(
        id: 'p1',
        documentId: 'd1',
        path: path,
        label: label,
        createdAt: DateTime(2026, 1, 1),
      );

  group('cropRectToPixels', () {
    test('图片与布局同尺寸：坐标一一对应', () {
      final rect = cropRectToPixels(
        cropRect: const Rect.fromLTWH(100, 60, 200, 120),
        imageRect: const Rect.fromLTWH(0, 0, 400, 300),
        imageSize: const Size(400, 300),
      );
      expect(rect, const math.Rectangle<int>(100, 60, 200, 120));
    });

    test('上下留白的 contain 显示：整框裁剪得到整图', () {
      // 400×300 的图放在 400×200 的布局里：按 contain 缩放后
      // 显示为 266×200，左右各留白约 67。
      final rect = cropRectToPixels(
        cropRect: const Rect.fromLTWH(67, 0, 266, 200),
        imageRect: const Rect.fromLTWH(67, 0, 266, 200),
        imageSize: const Size(400, 300),
      );
      expect(rect.left, 0);
      expect(rect.top, 0);
      expect(rect.width, 400);
      expect(rect.height, 300);
    });

    test('超出图片的裁剪框被夹到图片内', () {
      final rect = cropRectToPixels(
        cropRect: const Rect.fromLTWH(-50, -20, 500, 400),
        imageRect: const Rect.fromLTWH(0, 0, 400, 300),
        imageSize: const Size(400, 300),
      );
      expect(rect, const math.Rectangle<int>(0, 0, 400, 300));
    });
  });

  group('PhotoService.cropImageFile', () {
    test('裁剪后尺寸正确、文件仍可解码', () async {
      final path = makePng(100, 80);
      final size = await PhotoService.instance.cropImageFile(
        path,
        const math.Rectangle<int>(10, 10, 50, 40),
      );
      expect(size.width, 50);
      expect(size.height, 40);
      final decoded =
          img.decodeImage(await File(path).readAsBytes());
      expect(decoded?.width, 50);
      expect(decoded?.height, 40);
    });

    test('超出范围的裁剪框被夹到图片内', () async {
      final path = makePng(100, 80);
      final size = await PhotoService.instance.cropImageFile(
        path,
        const math.Rectangle<int>(80, 60, 100, 100),
      );
      expect(size.width, 20);
      expect(size.height, 20);
    });
  });

  group('PhotoViewer', () {
    testWidgets('显示页码与标注、支持缩放查看', (tester) async {
      final path = makePng(100, 80);
      await tester.pumpWidget(
        MaterialApp(
          home: PhotoViewer(photos: [fakePhoto(path)]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 / 1'), findsOneWidget);
      expect(find.text('正面'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      // 不传 onCropPhoto 时不显示裁剪按钮。
      expect(find.byIcon(Icons.crop_outlined), findsNothing);
    });

    testWidgets('传入 onCropPhoto 时显示裁剪按钮', (tester) async {
      final path = makePng(100, 80);
      await tester.pumpWidget(
        MaterialApp(
          home: PhotoViewer(
            photos: [fakePhoto(path)],
            onCropPhoto: (_) async => false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.crop_outlined), findsOneWidget);
    });
  });

  group('PhotoCropScreen', () {
    testWidgets('加载图片后显示标题与确认按钮', (tester) async {
      final path = makePng(400, 300);
      await tester.pumpWidget(
        MaterialApp(
          home: PhotoCropScreen(imagePath: path),
        ),
      );
      // 加载中的转圈是无限动画，pumpAndSettle 永远等不到安静帧：
      // 按帧 pump，直到图片尺寸读完、确认按钮出现。
      for (var i = 0;
          i < 10 && find.text('确认裁剪').evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('裁剪照片'), findsOneWidget);
      expect(find.text('确认裁剪'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
    });

    testWidgets('旋转按钮顺时针转 90°、确认返回圈数；固定比例框按竖框算',
        (tester) async {
      final path = makePng(400, 300);
      ({math.Rectangle<int> rect, int quarterTurns})? result;
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              ctx = context;
              return TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PhotoCropScreen(
                        imagePath: path,
                        cardAspectRatio: kId1CardAspectRatio,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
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
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('点右上角旋转照片'), findsOneWidget);
      expect(find.byIcon(Icons.rotate_right), findsOneWidget);
      await tester.tap(find.byIcon(Icons.rotate_right));
      // 旋转后裁剪框在布局阶段重建、再补一次重建才启用确认按钮。
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认裁剪'));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.quarterTurns, 1);
      // 转 90° 后图片是竖向（300×400），固定比例框取竖框 1/1.586。
      final ratio = result!.rect.width / result!.rect.height;
      expect(ratio, closeTo(1 / kId1CardAspectRatio, 0.02));
    });
  });

  group('fitCropRectToAspect', () {
    test('比例已合：框不动，只换锚点', () {
      final rect = fitCropRectToAspect(
        rect: const Rect.fromLTWH(0, 0, 200, 100),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
        fixedCorner: const Offset(200, 100),
      );
      expect(rect, const Rect.fromLTWH(0, 0, 200, 100));
    });

    test('高超比例：按宽算高、锚点不动', () {
      final rect = fitCropRectToAspect(
        rect: const Rect.fromLTWH(0, 0, 100, 100),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
        fixedCorner: const Offset(100, 100),
      );
      expect(rect, const Rect.fromLTWH(0, 50, 100, 50));
    });

    test('超出边界：按边界反推', () {
      final rect = fitCropRectToAspect(
        rect: const Rect.fromLTWH(0, 0, 300, 100),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 120),
        fixedCorner: const Offset(300, 100),
      );
      expect(rect, const Rect.fromLTWH(100, 0, 200, 100));
    });

    test('左上角锚点：框向右下伸展', () {
      final rect = fitCropRectToAspect(
        rect: const Rect.fromLTWH(100, 100, 100, 100),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
        fixedCorner: const Offset(100, 100),
      );
      expect(rect, const Rect.fromLTWH(100, 100, 100, 50));
    });
  });

  group('PhotoService.rotateImageFile', () {
    test('顺时针转 90°：左像素到顶、右像素到底，尺寸互换', () async {
      final image = img.Image(width: 2, height: 1);
      image.setPixelRgb(0, 0, 255, 0, 0);
      image.setPixelRgb(1, 0, 0, 0, 255);
      final file = File('${tmpDir.path}/rot.png');
      file.writeAsBytesSync(img.encodePng(image));
      final size = await PhotoService.instance.rotateImageFile(file.path, 1);
      expect(size.width, 1);
      expect(size.height, 2);
      final decoded = img.decodeImage(await file.readAsBytes())!;
      // JPG 有损：用阈值判断颜色方向，不比精确值。
      expect(decoded.getPixel(0, 0).r, greaterThan(200));
      expect(decoded.getPixel(0, 0).b, lessThan(50));
      expect(decoded.getPixel(0, 1).b, greaterThan(200));
      expect(decoded.getPixel(0, 1).r, lessThan(50));
    });

    test('转 0 圈不改文件', () async {
      final path = makePng(10, 5);
      final before = await File(path).readAsBytes();
      final size = await PhotoService.instance.rotateImageFile(path, 0);
      expect(size.width, 10);
      expect(size.height, 5);
      expect(await File(path).readAsBytes(), before);
    });
  });
}
