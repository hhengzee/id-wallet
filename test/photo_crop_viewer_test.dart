import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/photo_crop_screen.dart';
import 'package:id_wallet/screens/photo_viewer.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:id_wallet/widgets/apple_design.dart';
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

  /// 放大态下滑关闭（第 10 条）：照片放大后用下滑返回/关闭，
  /// 未放大时右滑返回照常。先以 widget 测试复现手势冲突再修：
  /// 照片区的单指拖动先到 InteractiveViewer 的 ScaleGestureRecognizer，
  /// 祖先的右滑返回抢不到（探针 P1–P6 实测：照片区右滑在 scale=1
  /// 时也不返回，放大后右滑同样不返回；纵向下拖放大后能平移照片、
  /// 到边界被夹住）。修复走 InteractiveViewer 自己的
  /// onInteractionUpdate：照片还能平移就平移，推到边界推不动了，
  /// 剩下的下滑量才交给整页跟手下移；松手按 1/3 屏高判定关闭或回弹。
  group('PhotoViewer zoomed swipe-down to dismiss', () {
    /// 经 ApplePageRoute 打开查看器（带右滑返回手势），两张照片。
    Future<void> openViewer(WidgetTester tester) async {
      final path = makePng(400, 300);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return TextButton(
                key: const ValueKey('open-viewer'),
                onPressed: () {
                  Navigator.of(context).push(
                    ApplePageRoute(
                      builder: (_) => PhotoViewer(
                        photos: [
                          fakePhoto(path),
                          fakePhoto(path, label: '反面'),
                        ],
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
      await tester.tap(find.byKey(const ValueKey('open-viewer')));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
    }

    /// 双指由中心 ±60px 向外张到 ±120px：约放大到 1.5x。
    Future<void> pinchZoomIn(WidgetTester tester) async {
      const center = Offset(400, 300);
      final g1 = await tester.startGesture(center + const Offset(-60, 0));
      final g2 = await tester.startGesture(center + const Offset(60, 0));
      for (var i = 1; i <= 6; i++) {
        await g1.moveBy(const Offset(-10, 0));
        await g2.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g1.up();
      await g2.up();
      await tester.pump();
    }

    /// 单指从 [from] 起沿 [delta] 分步拖动（timedDrag 短距离横拖
    /// 赢不了手势竞技场，必须手动分步）。
    Future<TestGesture> dragFrom(
      WidgetTester tester,
      Offset from,
      Offset delta, {
      int steps = 8,
    }) async {
      final gesture = await tester.startGesture(from);
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(delta / steps.toDouble());
        await tester.pump(const Duration(milliseconds: 16));
      }
      return gesture;
    }

    /// 照片的变换矩阵（InteractiveViewer 内部的 Transform，scale>1 时
    /// 唯一可辨：整页下滑的 Transform 与返回手势的 Transform 都是 1.0）。
    Matrix4 viewerMatrix(WidgetTester tester) {
      final transforms = find.byType(Transform).evaluate();
      for (final e in transforms) {
        final m = (e.widget as Transform).transform;
        if (m.getMaxScaleOnAxis() > 1.0) return m;
      }
      throw StateError('no zoomed transform found');
    }

    /// 整页下滑关闭的当前位移（PhotoViewer 自身包的 Transform.translate，
    /// 位移存在变换矩阵的平移分量里）。
    double dismissDy(WidgetTester tester) {
      final t = tester.widget<Transform>(
        find.byKey(const ValueKey('photo-viewer-dismiss')),
      );
      return t.transform.getTranslation().y;
    }

    testWidgets('放大后下滑超 1/3 屏高松手关闭', (tester) async {
      await openViewer(tester);
      await pinchZoomIn(tester);
      expect(viewerMatrix(tester).getMaxScaleOnAxis(), greaterThan(1.2));
      final gesture = await dragFrom(
        tester,
        const Offset(400, 300),
        const Offset(0, 700),
        steps: 28,
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsNothing);
      expect(find.byKey(const ValueKey('open-viewer')), findsOneWidget);
    });

    testWidgets('放大后右滑不返回、仍在第 1 张', (tester) async {
      await openViewer(tester);
      await pinchZoomIn(tester);
      final gesture = await dragFrom(
        tester,
        const Offset(400, 300),
        const Offset(500, 0),
        steps: 20,
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
    });

    testWidgets('未放大时 AppBar 区右滑返回仍正常', (tester) async {
      await openViewer(tester);
      final from = tester.getCenter(find.text('1 / 2'));
      final gesture = await dragFrom(tester, from, const Offset(500, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsNothing);
      expect(find.byKey(const ValueKey('open-viewer')), findsOneWidget);
    });

    testWidgets('放大后小幅下滑只平移照片、不下移整页', (tester) async {
      await openViewer(tester);
      await pinchZoomIn(tester);
      final before = viewerMatrix(tester).getTranslation().y;
      final gesture = await dragFrom(
        tester,
        const Offset(400, 300),
        const Offset(0, 100),
        steps: 4,
      );
      await gesture.up();
      // 100px 全被照片平移吃掉，整页没动。
      expect(dismissDy(tester), 0);
      expect(viewerMatrix(tester).getTranslation().y, greaterThan(before));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
    });

    testWidgets('放大后下滑到边界整页跟手、未超阈值松手回弹', (tester) async {
      await openViewer(tester);
      await pinchZoomIn(tester);
      final gesture = await dragFrom(
        tester,
        const Offset(400, 300),
        const Offset(0, 350),
        steps: 14,
      );
      // 照片已推到下边界，剩余下滑量交给整页：跟手下移 > 0，
      // 但未超 1/3 屏高（200px）阈值。
      expect(dismissDy(tester), greaterThan(0));
      expect(dismissDy(tester), lessThan(200));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(dismissDy(tester), 0);
      expect(find.text('1 / 2'), findsOneWidget);
    });
    testWidgets('下滑松手滑出中途抓住上拉、不关闭', (tester) async {
      await openViewer(tester);
      await pinchZoomIn(tester);
      final gesture = await dragFrom(
        tester,
        const Offset(400, 300),
        const Offset(0, 500),
        steps: 20,
      );
      await gesture.up();
      // 滑出弹簧刚起跑一帧就抓住页面往回拉：旧动画必须收手，不能
      // 在拉回后醒来又把页面滑走关掉。注意抓取点：页面已下滑约 330px，
      // 原来的 (400, 300) 已不在页面上（落在底下的页面上），要抓
      // 滑后仍可见的照片区（约 y 384–600），否则手势根本落不到
      // 查看器上、旧动画会照常滑完关闭。
      await tester.pump(const Duration(milliseconds: 16));
      expect(dismissDy(tester), greaterThan(200));
      final grab = await dragFrom(
        tester,
        const Offset(400, 450),
        const Offset(0, -500),
        steps: 20,
      );
      await grab.up();
      await tester.pumpAndSettle();
      expect(dismissDy(tester), 0);
      expect(find.text('1 / 2'), findsOneWidget);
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

  group('resizeCropRectToAspect', () {
    test('斜向拖动：沿对角线投影、宽高按比例联动', () {
      final rect = resizeCropRectToAspect(
        anchor: const Offset(0, 0),
        target: const Offset(100, 60),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
      );
      expect(rect.left, closeTo(0, 0.5));
      expect(rect.top, closeTo(0, 0.5));
      expect(rect.width, closeTo(104, 0.5));
      expect(rect.height, closeTo(52, 0.5));
    });

    test('主要向下拖：仍按对角线放大、不只按宽算高', () {
      // 旧 fitCropRectToAspect 只按宽算高：目标 (10, 200) 只会得到
      // 10×5 的框；投影后宽高都跟着变。
      final rect = resizeCropRectToAspect(
        anchor: const Offset(0, 0),
        target: const Offset(10, 200),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
      );
      expect(rect.width, closeTo(88, 0.5));
      expect(rect.height, closeTo(44, 0.5));
    });

    test('左上角拖动：对角锚点右下不动', () {
      final rect = resizeCropRectToAspect(
        anchor: const Offset(200, 100),
        target: const Offset(50, 20),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
      );
      expect(rect.left, closeTo(48, 0.5));
      expect(rect.top, closeTo(24, 0.5));
      expect(rect.width, closeTo(152, 0.5));
      expect(rect.height, closeTo(76, 0.5));
      expect(rect.bottomRight, const Offset(200, 100));
    });

    test('超出边界：按边界反推、锚点不动', () {
      final rect = resizeCropRectToAspect(
        anchor: const Offset(0, 0),
        target: const Offset(500, 300),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
      );
      expect(rect, const Rect.fromLTWH(0, 0, 400, 200));
    });

    test('拖过锚点：不翻面、按最小宽夹住', () {
      final rect = resizeCropRectToAspect(
        anchor: const Offset(100, 100),
        target: const Offset(90, 90),
        aspect: 2,
        bounds: const Rect.fromLTWH(0, 0, 400, 300),
      );
      expect(rect, const Rect.fromLTWH(52, 76, 48, 24));
    });
  });

  /// 裁剪页手势（v1.0.27）：先以 widget 测试复现三条反馈再修——
  /// ①横向拖动被右滑返回抢走、页面滑走；②拖角竖向不起作用、
  /// 命中半径 28px 太小、锚点取夹紧后的角会跳变；③双指捏合缺失。
  /// 修复：裁剪区改用抢先认领的缩放识别器（单指移框/调角、
  /// 双指捏合缩放+拖动移照片），拖角沿对角线投影，命中半径 40px。
  group('PhotoCropScreen gestures', () {
    /// 裁剪页返回的结果。
    final probe = _CropProbe();

    /// 打开裁剪页：[appleRoute] 走 ApplePageRoute（带右滑返回），
    /// 否则走 MaterialPageRoute（确认按钮点按在测试里更稳）。
    Future<void> openCrop(
      WidgetTester tester,
      String path, {
      bool appleRoute = true,
      double? aspect,
    }) async {
      probe.reset();
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              ctx = context;
              return TextButton(
                key: const ValueKey('open-crop'),
                onPressed: () async {
                  final result = await Navigator.of(context).push(
                    appleRoute
                        ? ApplePageRoute(
                            builder: (_) => PhotoCropScreen(
                              imagePath: path,
                              cardAspectRatio: aspect,
                            ),
                          )
                        : MaterialPageRoute(
                            builder: (_) => PhotoCropScreen(
                              imagePath: path,
                              cardAspectRatio: aspect,
                            ),
                          ),
                  );
                  if (result != null) {
                    probe.rect = result.rect;
                    probe.quarterTurns = result.quarterTurns;
                  }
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
      await tester.tap(find.byKey(const ValueKey('open-crop')));
      await tester.pumpAndSettle();
      expect(find.text('裁剪照片'), findsOneWidget);
    }

    /// 单指从 [from] 起沿 [delta] 分步拖动。
    Future<TestGesture> dragFrom(
      WidgetTester tester,
      Offset from,
      Offset delta, {
      int steps = 8,
    }) async {
      final gesture = await tester.startGesture(from);
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(delta / steps.toDouble());
        await tester.pump(const Duration(milliseconds: 16));
      }
      return gesture;
    }

    /// 双指从中心 ±[startSpan] 张到 ±[endSpan]（或反向捏回）。
    Future<void> pinch(
      WidgetTester tester,
      double startSpan,
      double endSpan,
    ) async {
      const center = Offset(400, 300);
      final g1 = await tester.startGesture(
        center + Offset(-startSpan, 0),
      );
      final g2 = await tester.startGesture(
        center + Offset(startSpan, 0),
      );
      final steps = 6;
      for (var i = 0; i < steps; i++) {
        final step = (endSpan - startSpan) / steps;
        // 左指往左、右指往右是张开（放大）；反向是捏合（缩小）。
        await g1.moveBy(Offset(-step, 0));
        await g2.moveBy(Offset(step, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g1.up();
      await g2.up();
      await tester.pump();
    }

    /// 裁剪框在屏幕上的位置（四角手柄的中心连成的矩形）。
    Rect cropRectOnScreen(WidgetTester tester) {
      final topLeft = tester.getCenter(
        find.byKey(const ValueKey('crop-handle-topLeft')),
      );
      final bottomRight = tester.getCenter(
        find.byKey(const ValueKey('crop-handle-bottomRight')),
      );
      return Rect.fromPoints(topLeft, bottomRight);
    }

    /// 照片在屏幕上的显示区域。
    Rect imageRectOnScreen(WidgetTester tester) =>
        tester.getRect(find.byType(Image));

    testWidgets('横向拖动框内：框跟手右移、页面不滑走', (tester) async {
      final path = makePng(600, 300);
      await openCrop(
        tester,
        path,
        appleRoute: true,
        aspect: kId1CardAspectRatio,
      );
      final before = cropRectOnScreen(tester);
      // 相对标题的横向位置：页面整体滑动时标题与框一起动，
      // 差值只反映框自身的移动。
      final titleLeft = tester.getTopLeft(find.text('裁剪照片')).dx;
      final relBefore = before.left - titleLeft;
      final gesture = await dragFrom(
        tester,
        before.center,
        const Offset(60, 0),
        steps: 3,
      );
      await gesture.up();
      await tester.pump();
      // 页面没被滑走。
      expect(find.text('裁剪照片'), findsOneWidget);
      final after = cropRectOnScreen(tester);
      final relAfter = after.left - titleLeft;
      expect(relAfter - relBefore, greaterThan(50));
      expect(relAfter - relBefore, lessThan(70));
      expect(after.width, closeTo(before.width, 2));
      expect(after.height, closeTo(before.height, 2));
    });

    testWidgets('拖右下角主要向下：框沿对角线缩小、锚点不动', (tester) async {
      final path = makePng(600, 300);
      await openCrop(
        tester,
        path,
        appleRoute: false,
        aspect: kId1CardAspectRatio,
      );
      final before = cropRectOnScreen(tester);
      final gesture = await dragFrom(
        tester,
        before.bottomRight,
        const Offset(-5, -60),
        steps: 5,
      );
      await gesture.up();
      await tester.pump();
      final after = cropRectOnScreen(tester);
      // 旧实现只按宽算高：竖向为主的拖动高度变化为 0。
      expect(before.height - after.height, greaterThan(10));
      expect(before.width - after.width, greaterThan(10));
      expect(
        after.width / after.height,
        closeTo(kId1CardAspectRatio, 0.05),
      );
      // 对角锚点（左上角）不动。
      expect(
        (after.topLeft - before.topLeft).distance,
        lessThan(3),
      );
      // 确认返回的像素矩形仍按比例。
      await tester.tap(find.text('确认裁剪'));
      await tester.pumpAndSettle();
      expect(probe.rect, isNotNull);
      expect(
        probe.rect!.width / probe.rect!.height,
        closeTo(kId1CardAspectRatio, 0.05),
      );
    });

    testWidgets('框内竖向拖动平滑跟随', (tester) async {
      final path = makePng(300, 400);
      await openCrop(
        tester,
        path,
        appleRoute: false,
        aspect: kId1CardAspectRatio,
      );
      final before = cropRectOnScreen(tester);
      final gesture = await dragFrom(
        tester,
        before.center,
        const Offset(0, 40),
        steps: 2,
      );
      await gesture.up();
      await tester.pump();
      final after = cropRectOnScreen(tester);
      expect(after.top - before.top, greaterThan(25));
      expect(after.top - before.top, lessThan(55));
      expect((after.left - before.left).abs(), lessThan(3));
    });

    testWidgets('双指捏合放大照片、确认换算按缩放后图片区', (tester) async {
      final path = makePng(600, 300);
      await openCrop(
        tester,
        path,
        appleRoute: false,
        aspect: kId1CardAspectRatio,
      );
      final before = imageRectOnScreen(tester);
      await pinch(tester, 60, 120);
      final zoomed = imageRectOnScreen(tester);
      expect(zoomed.width, greaterThan(before.width * 1.5));
      // 确认时按缩放/平移后的实际图片区换算：放大 2x 后同一裁剪框
      // 对应的像素区域约为未缩放时的一半（未缩放约 475×300）。
      await tester.tap(find.text('确认裁剪'));
      await tester.pumpAndSettle();
      expect(probe.rect, isNotNull);
      expect(probe.rect!.width, lessThan(250));
      expect(probe.rect!.height, lessThan(200));
    });

    testWidgets('双指捏回照片回到 1x、不会缩得比裁剪框小', (tester) async {
      final path = makePng(600, 300);
      await openCrop(
        tester,
        path,
        appleRoute: false,
        aspect: kId1CardAspectRatio,
      );
      final before = imageRectOnScreen(tester);
      await pinch(tester, 60, 120);
      expect(
        imageRectOnScreen(tester).width,
        greaterThan(before.width * 1.5),
      );
      await pinch(tester, 120, 60);
      final back = imageRectOnScreen(tester);
      expect(back.width, closeTo(before.width, before.width * 0.1));
      expect(back.height, closeTo(before.height, before.height * 0.1));
    });

    testWidgets('双指捏合缩小到 1x 即停、照片不缩出裁剪框', (tester) async {
      final path = makePng(600, 300);
      await openCrop(
        tester,
        path,
        appleRoute: false,
        aspect: kId1CardAspectRatio,
      );
      final before = imageRectOnScreen(tester);
      await pinch(tester, 120, 30);
      final after = imageRectOnScreen(tester);
      expect(after.width, closeTo(before.width, before.width * 0.1));
      expect(after.height, closeTo(before.height, before.height * 0.1));
    });

    testWidgets('距角 32px 处起拖：判定为调大小', (tester) async {
      final path = makePng(600, 300);
      await openCrop(
        tester,
        path,
        appleRoute: false,
        aspect: kId1CardAspectRatio,
      );
      final before = cropRectOnScreen(tester);
      // 距角 32px（欧氏距离，(-23,-23) 约 32.5px）处起拖：
      // 40px 命中半径内，应判定为调大小。
      final gesture = await dragFrom(
        tester,
        before.bottomRight + const Offset(-23, -23),
        const Offset(-30, -30),
        steps: 2,
      );
      await gesture.up();
      await tester.pump();
      final after = cropRectOnScreen(tester);
      // 旧 28px 命中半径会把这次起拖判成移动框，宽高不变。
      expect(before.width - after.width, greaterThan(5));
      expect(before.height - after.height, greaterThan(5));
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

/// 裁剪页手势测试用的结果容器：确认返回的像素矩形与旋转圈数。
class _CropProbe {
  math.Rectangle<int>? rect;
  int quarterTurns = 0;

  void reset() {
    rect = null;
    quarterTurns = 0;
  }
}
