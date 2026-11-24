import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:id_wallet/services/pdf_render_service.dart';
import 'package:image/image.dart' as img;

/// PDF 渲染与导入测试（第 7 条）：用 fake 渲染器，不依赖真实 PDF 文件
/// 与平台通道；渲染出的页面字节是 image 包编码的真 JPEG。
class FakePdfRenderer implements PdfRenderer {
  FakePdfRenderer({required this.pages, required this.totalPages});

  final List<Uint8List> pages;
  final int totalPages;

  @override
  Future<({List<Uint8List> pages, int totalPages})> renderPages(
    String pdfPath, {
    required int maxPages,
    double scale = 2.0,
  }) async {
    final take = pages.length < maxPages ? pages.length : maxPages;
    return (pages: pages.sublist(0, take), totalPages: totalPages);
  }
}

/// 生成一张 8x10 的纯色 JPEG（测试用假页面）。
Uint8List fakePageBytes(int r, int g, int b) {
  final image = img.Image(width: 8, height: 10);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return img.encodeJpg(image);
}

void main() {
  late Directory photosDir;

  setUp(() {
    photosDir = Directory.systemTemp.createTempSync('id_wallet_pdf_test');
    PhotoService.photosDirOverride = photosDir;
  });

  tearDown(() {
    PhotoService.photosDirOverride = null;
    PhotoService.instance.pdfRenderService.renderer = PdfxPdfRenderer();
    if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
  });

  group('PDF 导入（第 7 条）', () {
    test('多页 PDF 按 maxCount 截断、按页标注、文件落盘', () async {
      PhotoService.instance.pdfRenderService.renderer = FakePdfRenderer(
        pages: [
          fakePageBytes(255, 0, 0),
          fakePageBytes(0, 255, 0),
          fakePageBytes(0, 0, 255),
        ],
        totalPages: 3,
      );
      final result = await PhotoService.instance.importPdfPages(
        '/tmp/fake.pdf',
        'doc-1',
        0,
        maxCount: 2,
      );
      expect(result.photos, hasLength(2));
      expect(result.totalPages, 3);
      expect(result.photos[0].label, '第 1 页');
      expect(result.photos[1].label, '第 2 页');
      for (final photo in result.photos) {
        expect(await File(photo.path).exists(), isTrue);
        // 存入沙盒的文件是真 JPEG，可解码。
        final decoded =
            img.decodeImage(await File(photo.path).readAsBytes());
        expect(decoded, isNotNull);
        expect(decoded!.width, 8);
      }
    });

    test('页数不超过上限时全部导入', () async {
      PhotoService.instance.pdfRenderService.renderer = FakePdfRenderer(
        pages: [fakePageBytes(1, 2, 3)],
        totalPages: 1,
      );
      final result = await PhotoService.instance.importPdfPages(
        '/tmp/fake.pdf',
        'doc-1',
        2,
        maxCount: 10,
      );
      expect(result.photos, hasLength(1));
      expect(result.photos.first.label, '第 3 页');
      expect(result.totalPages, 1);
    });

    test('空 PDF（0 页）抛错', () async {
      PhotoService.instance.pdfRenderService.renderer = FakePdfRenderer(
        pages: [],
        totalPages: 0,
      );
      expect(
        () => PhotoService.instance.importPdfPages(
          '/tmp/fake.pdf',
          'doc-1',
          0,
          maxCount: 10,
        ),
        throwsA(isA<PhotoAddFailure>()),
      );
    });

    test('渲染失败抛 PhotoAddFailure', () async {
      PhotoService.instance.pdfRenderService.renderer = _ThrowingRenderer();
      expect(
        () => PhotoService.instance.importPdfPages(
          '/tmp/fake.pdf',
          'doc-1',
          0,
          maxCount: 10,
        ),
        throwsA(isA<PhotoAddFailure>()),
      );
    });

    test('saveBytesToSandbox 写入 JPEG 并返回沙盒路径', () async {
      final photo = await PhotoService.instance.saveBytesToSandbox(
        fakePageBytes(9, 9, 9),
        'doc-1',
        '第 1 页',
      );
      expect(photo.label, '第 1 页');
      expect(photo.path.startsWith(photosDir.path), isTrue);
      expect(await File(photo.path).exists(), isTrue);
    });
  });
}

class _ThrowingRenderer implements PdfRenderer {
  @override
  Future<({List<Uint8List> pages, int totalPages})> renderPages(
    String pdfPath, {
    required int maxPages,
    double scale = 2.0,
  }) async {
    throw Exception('render failed');
  }
}
