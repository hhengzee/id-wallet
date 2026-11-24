import 'dart:typed_data';

import 'package:pdfx/pdfx.dart';

/// PDF 渲染抽象：把 PDF 各页渲染成图片字节，[renderPages] 按页序返回
/// 每页的 JPEG 字节，并附上 PDF 总页数（调用方可据此提示“只导入了
/// 前 N 页”）。实现可注入（测试用 fake），不依赖真实 PDF 文件。
abstract class PdfRenderer {
  Future<({List<Uint8List> pages, int totalPages})> renderPages(
    String pdfPath, {
    required int maxPages,
    double scale = 2.0,
  });
}

/// pdfx 实现：iOS 用原生 CGPDFPage 渲染、Android 用原生 PdfRenderer，
/// 全离线本机、无联网、无收费。
///
/// 选 pdfx 而不用 printing 的原因：pdfx 只做“页 → 图片”这一件事，
/// API 直接（openFile → getPage → render → bytes）；printing 主打
/// 打印/分享，光栅化只是附带 API，且 printing 5.13 已两年多没更新；
/// pdfx 最新 2.11.0（2026-08-20），SDK/Flutter 约束与本项目兼容。
class PdfxPdfRenderer implements PdfRenderer {
  @override
  Future<({List<Uint8List> pages, int totalPages})> renderPages(
    String pdfPath, {
    required int maxPages,
    double scale = 2.0,
  }) async {
    final document = await PdfDocument.openFile(pdfPath);
    try {
      final totalPages = document.pagesCount;
      final count = totalPages < maxPages ? totalPages : maxPages;
      final pages = <Uint8List>[];
      for (var i = 1; i <= count; i++) {
        final page = await document.getPage(i);
        try {
          final image = await page.render(
            width: page.width * scale,
            height: page.height * scale,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
          );
          if (image != null) pages.add(image.bytes);
        } finally {
          await page.close();
        }
      }
      return (pages: pages, totalPages: totalPages);
    } finally {
      await document.close();
    }
  }
}

/// PDF 渲染服务：renderer 可替换（测试注入 fake）。
class PdfRenderService {
  PdfRenderService({PdfRenderer? renderer})
      : _renderer = renderer ?? PdfxPdfRenderer();

  PdfRenderer _renderer;

  /// 测试用：替换渲染实现。
  set renderer(PdfRenderer renderer) => _renderer = renderer;

  Future<({List<Uint8List> pages, int totalPages})> renderPages(
    String pdfPath, {
    required int maxPages,
    double scale = 2.0,
  }) =>
      _renderer.renderPages(pdfPath, maxPages: maxPages, scale: scale);
}
