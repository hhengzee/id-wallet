import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker_darwin/file_picker_darwin.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:id_wallet/services/pdf_render_service.dart';
import 'package:image/image.dart' as img;

/// PDF 渲染与导入测试（第 7 条，v1.0.17 改走字节路线）：用 fake 渲染器，
/// 不依赖真实 PDF 文件与平台通道；渲染出的页面字节是 image 包编码的
/// 真 JPEG。假 PDF 文件内容只是 '%PDF-1.4' 几个字节的占位，不解析。
class FakePdfRenderer implements PdfRenderer {
  FakePdfRenderer({required this.pages, required this.totalPages});

  final List<Uint8List> pages;
  final int totalPages;

  /// 最近一次收到的 PDF 字节（验证字节路线用）。
  Uint8List? lastData;

  @override
  Future<({List<Uint8List> pages, int totalPages})> renderData(
    Uint8List data, {
    int? maxPages,
    double scale = 2.0,
  }) async {
    lastData = data;
    final take = maxPages == null
        ? pages.length
        : (pages.length < maxPages ? pages.length : maxPages);
    return (pages: pages.sublist(0, take), totalPages: totalPages);
  }
}

/// 生成一张 8x10 的纯色 JPEG（测试用假页面）。
Uint8List fakePageBytes(int r, int g, int b) {
  final image = img.Image(width: 8, height: 10);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return img.encodeJpg(image);
}

/// 按指定异常失败的渲染器（验证底层错误到文案的映射）。
class _ErrorRenderer implements PdfRenderer {
  _ErrorRenderer(this.error);

  final Object error;

  @override
  Future<({List<Uint8List> pages, int totalPages})> renderData(
    Uint8List data, {
    int? maxPages,
    double scale = 2.0,
  }) async =>
      throw error;
}

/// 返回固定文件的假文件选择器（验证 pickPdfPath 的 null-path 处理）。
class _FakeFilePicker extends FilePickerPlatform {
  _FakeFilePicker(this.file);

  final PlatformFile? file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async =>
      file;
}

void main() {
  late Directory photosDir;
  late File fakePdfFile;
  late Uint8List fakePdfBytes;
  late FilePickerPlatform originalPicker;

  setUp(() {
    photosDir = Directory.systemTemp.createTempSync('id_wallet_pdf_test');
    PhotoService.photosDirOverride = photosDir;
    // importPdfPages 会把原 PDF 存进 source_pdfs/：同样用临时目录
    // 覆盖，否则 _sourcePdfDir 会走 path_provider（纯 test 里没有
    // binding，会抛 Binding has not yet been initialized）。
    PhotoService.sourcePdfDirOverride =
        Directory('${photosDir.path}/source_pdfs')
          ..createSync(recursive: true);
    fakePdfBytes = Uint8List.fromList(
        [0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34]); // '%PDF-1.4'
    fakePdfFile = File('${photosDir.path}/fake.pdf')
      ..writeAsBytesSync(fakePdfBytes);
    originalPicker = FilePickerPlatform.instance;
  });

  tearDown(() {
    PhotoService.photosDirOverride = null;
    PhotoService.sourcePdfDirOverride = null;
    PhotoService.instance.pdfRenderService.renderer = PdfxPdfRenderer();
    FilePickerPlatform.instance = originalPicker;
    if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
  });

  group('PDF 导入（第 7 条，v1.0.17 字节路线）', () {
    test('多页 PDF 全部导入、不截断，按页标注、文件落盘', () async {
      PhotoService.instance.pdfRenderService.renderer = FakePdfRenderer(
        pages: [
          fakePageBytes(255, 0, 0),
          fakePageBytes(0, 255, 0),
          fakePageBytes(0, 0, 255),
        ],
        totalPages: 3,
      );
      final result = await PhotoService.instance.importPdfPages(
        fakePdfFile.path,
        'doc-1',
        0,
      );
      expect(result.photos, hasLength(3));
      expect(result.totalPages, 3);
      expect(result.photos[0].label, '第 1 页');
      expect(result.photos[1].label, '第 2 页');
      expect(result.photos[2].label, '第 3 页');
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
        fakePdfFile.path,
        'doc-1',
        2,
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
          fakePdfFile.path,
          'doc-1',
          0,
        ),
        throwsA(isA<PhotoAddFailure>()),
      );
    });

    test('渲染失败抛 PhotoAddFailure', () async {
      PhotoService.instance.pdfRenderService.renderer =
          _ErrorRenderer(Exception('render failed'));
      expect(
        () => PhotoService.instance.importPdfPages(
          fakePdfFile.path,
          'doc-1',
          0,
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

    test('字节路线：渲染器收到文件原样字节', () async {
      final fake = FakePdfRenderer(
        pages: [fakePageBytes(1, 2, 3)],
        totalPages: 1,
      );
      PhotoService.instance.pdfRenderService.renderer = fake;
      await PhotoService.instance.importPdfPages(
        fakePdfFile.path,
        'doc-1',
        0,
      );
      expect(fake.lastData, isNotNull);
      expect(fake.lastData, fakePdfBytes);
    });

    test('文件不存在 → iCloud 文案（未下载到本机）', () async {
      PhotoService.instance.pdfRenderService.renderer = FakePdfRenderer(
        pages: [fakePageBytes(1, 2, 3)],
        totalPages: 1,
      );
      final missingPath =
          '${photosDir.path}/not-downloaded-${DateTime.now().microsecondsSinceEpoch}.pdf';
      expect(
        () => PhotoService.instance.importPdfPages(
          missingPath,
          'doc-1',
          0,
        ),
        throwsA(isA<PhotoAddFailure>()
            .having((e) => e.kind, 'kind', PhotoAddFailureKind.icloud)
            .having((e) => e.message, 'message',
                PhotoAddFailure.icloudPdfMessage)),
      );
    });

    test('空文件（0 字节）→ 空文件文案', () async {
      PhotoService.instance.pdfRenderService.renderer = FakePdfRenderer(
        pages: [fakePageBytes(1, 2, 3)],
        totalPages: 1,
      );
      final empty = File('${photosDir.path}/empty.pdf')..createSync();
      expect(
        () => PhotoService.instance.importPdfPages(
          empty.path,
          'doc-1',
          0,
        ),
        throwsA(isA<PhotoAddFailure>().having(
            (e) => e.message, 'message', PhotoAddFailure.pdfEmptyMessage)),
      );
    });

    test('渲染抛 RENDER_ERROR → 文件无法打开文案', () async {
      PhotoService.instance.pdfRenderService.renderer = _ErrorRenderer(
        PlatformException(
          code: 'RENDER_ERROR',
          message: 'Invalid PDF format',
        ),
      );
      expect(
        () => PhotoService.instance.importPdfPages(
          fakePdfFile.path,
          'doc-1',
          0,
        ),
        throwsA(isA<PhotoAddFailure>().having(
            (e) => e.message,
            'message',
            PhotoAddFailure.pdfUnreadableMessage)),
      );
    });

    test('渲染抛 MissingPluginException → 组件加载失败文案', () async {
      PhotoService.instance.pdfRenderService.renderer = _ErrorRenderer(
        MissingPluginException(
            'No implementation found for method openDocumentData'),
      );
      expect(
        () => PhotoService.instance.importPdfPages(
          fakePdfFile.path,
          'doc-1',
          0,
        ),
        throwsA(isA<PhotoAddFailure>().having(
            (e) => e.message,
            'message',
            PhotoAddFailure.pdfComponentMessage)),
      );
    });
  });

  group('pickPdfPath（第 7 条，v1.0.17）', () {
    test('平台返回文件但 path 为 null → 抛“未能读取所选文件”', () async {
      FilePickerPlatform.instance = _FakeFilePicker(
        // 非 file scheme 的 uri：path 为 null（模拟平台只给了引用没给路径）。
        DarwinPlatformFile(
          name: 'policy.pdf',
          uri: Uri.parse('content://test/policy.pdf'),
        ),
      );
      expect(
        () => PhotoService.instance.pickPdfPath(),
        throwsA(isA<PhotoAddFailure>().having(
            (e) => e.message,
            'message',
            PhotoAddFailure.pdfNoPathMessage)),
      );
    });

    test('用户取消（返回 null）→ 返回 null，不抛错', () async {
      FilePickerPlatform.instance = _FakeFilePicker(null);
      expect(await PhotoService.instance.pickPdfPath(), isNull);
    });

    test('正常返回路径', () async {
      FilePickerPlatform.instance = _FakeFilePicker(
        DarwinPlatformFile(
          name: 'policy.pdf',
          uri: Uri.file('/tmp/x.pdf'),
        ),
      );
      expect(await PhotoService.instance.pickPdfPath(), '/tmp/x.pdf');
    });
  });
}
