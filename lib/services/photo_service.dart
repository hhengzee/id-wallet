import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/document.dart';
import 'ocr/ocr_service.dart';
import 'pdf_render_service.dart';

/// 按照片序号给标注：0 正面、1 反面，其余“照片 N”。
String photoLabelForIndex(int index) {
  if (index == 0) return '正面';
  if (index == 1) return '反面';
  return '照片 ${index + 1}';
}

/// 添加照片失败的原因分类。
enum PhotoAddFailureKind {
  /// 原图在 iCloud 上、尚未下载到本地（开了“优化 iPhone 储存空间”时常见）。
  icloud,

  /// 相册 / 相机权限被拒绝或受限。
  permission,

  /// 其他原因。
  unknown,
}

/// 添加照片失败：带明确原因与处理办法，不静默失败。
class PhotoAddFailure implements Exception {
  const PhotoAddFailure(this.kind, this.message);

  final PhotoAddFailureKind kind;

  /// 展示给用户的中文说明（含处理办法）。
  final String message;

  static const String icloudMessage =
      '这张照片的原图还在 iCloud 上，没有下载成功。请先在相册里打开这张照片、等原图下载完成后再添加；也可以连上网络后重试。';
  static const String icloudMissingFileMessage =
      '没有取到这张照片的文件。这张照片的原图可能还在 iCloud 上，请先在相册里打开它、等原图下载完成后再添加。';
  static const String galleryPermissionMessage =
      '没有相册访问权限。请在系统设置 → 证件夹夹里允许访问相册，然后再试一次。';
  static const String cameraPermissionMessage =
      '没有相机权限。请在系统设置 → 证件夹夹里允许使用相机，然后再试一次。';

  /// PDF 文件在选择器给出的路径上不存在：文件还没下载到本机
  /// （存在 iCloud 云盘里时常见），先在“文件”App 里打开它下载。
  static const String icloudPdfMessage =
      '这个 PDF 文件还没有下载到本机。请先在“文件”App 里打开这个 PDF，等它下载完成后再导入。';

  /// PDF 渲染组件（pdfx 插件）未加载：平台通道没有该插件的实现。
  static const String pdfComponentMessage =
      'PDF 组件加载失败，请尝试重新安装应用。';

  /// pdfx 打开失败（RENDER_ERROR）：CGPDFDocument 打不开——文件已损坏
  /// 或格式不受支持（加密文件也会走到这里）。
  static const String pdfUnreadableMessage =
      '这个 PDF 文件无法打开，可能已损坏或格式不受支持，请换一个 PDF 试试。';

  /// 读到的 PDF 文件是空的（0 字节）。
  static const String pdfEmptyMessage =
      '这个 PDF 文件是空的，请换一个 PDF 试试。';

  /// 文件存在但读字节失败（权限或文件在读取前被移走等）。
  static const String pdfReadFailedMessage =
      '无法读取这个 PDF 文件，请重试或换一个 PDF 试试。';

  /// 文件选择器返回了文件但没有给路径：没拿到可读的文件。
  static const String pdfNoPathMessage =
      '未能读取所选文件，请重试。';

  /// 把 image_picker / 文件系统的底层错误翻译成用户能看懂的原因。
  /// image_picker iOS 端的错误码（image_picker_ios 0.8.13）：
  /// photo_access_denied / camera_access_denied 为权限拒绝；
  /// invalid_image 为取图数据失败——相册里只有缩略图、原图在 iCloud 上
  /// 下不来时走的就是这条（loadDataRepresentation 报错）。
  factory PhotoAddFailure.fromPickError(Object error) {
    if (error is PhotoAddFailure) return error;
    // MissingPluginException 不继承 PlatformException，要先单独认：
    // 某个插件的平台实现没注册时，方法通道调用就抛它。
    if (error is MissingPluginException) {
      return const PhotoAddFailure(
          PhotoAddFailureKind.unknown, pdfComponentMessage);
    }
    if (error is PlatformException) {
      switch (error.code) {
        case 'photo_access_denied':
        case 'photo_access_restricted':
          return const PhotoAddFailure(
              PhotoAddFailureKind.permission, galleryPermissionMessage);
        case 'camera_access_denied':
        case 'camera_access_restricted':
          return const PhotoAddFailure(
              PhotoAddFailureKind.permission, cameraPermissionMessage);
        case 'RENDER_ERROR':
          // pdfx 原生侧打不开 PDF（CGPDFDocument 返回 nil：文件已损坏、
          // 格式不受支持，或加密文件）。
          return const PhotoAddFailure(
              PhotoAddFailureKind.unknown, pdfUnreadableMessage);
        case 'invalid_image':
          final detail = error.message ?? '';
          if (detail.contains('Could not decode image data')) {
            return const PhotoAddFailure(PhotoAddFailureKind.unknown,
                '这张照片无法读取，请换一张照片试试。');
          }
          return const PhotoAddFailure(
              PhotoAddFailureKind.icloud, icloudMessage);
        default:
          if (_looksLikeCloudError(error.message ?? '')) {
            return const PhotoAddFailure(
                PhotoAddFailureKind.icloud, icloudMessage);
          }
          return const PhotoAddFailure(
              PhotoAddFailureKind.unknown, '照片添加失败，请重试。');
      }
    }
    if (error is FileSystemException) {
      return const PhotoAddFailure(
          PhotoAddFailureKind.icloud, icloudMissingFileMessage);
    }
    return const PhotoAddFailure(
        PhotoAddFailureKind.unknown, '照片添加失败，请重试。');
  }

  static bool _looksLikeCloudError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('icloud') ||
        lower.contains('cloud') ||
        lower.contains('download') ||
        lower.contains('下载') ||
        lower.contains('network') ||
        lower.contains('网络') ||
        lower.contains('phphotoserror');
  }

  @override
  String toString() => 'PhotoAddFailure($kind): $message';
}

/// 证件照片管理：照片只保存在应用沙盒内，不写入系统相册。
///
/// 第 8 条（路径存储）：数据库里只存相对路径（文件名，如
/// `<uuid>.jpg`），内存里的 [DocumentPhoto.path] 始终是解析后的
/// 当前沙盒绝对路径。每次用全能签装新版，iOS 会换一个新的沙盒目录
/// （UUID 变了），旧版存的绝对路径会失效——因此：
/// - 写入：[DatabaseService.insertPhoto] 入库前用 [toStoredPath]
///   只存文件名；
/// - 读取：[DocumentRepository.getPhotos] 用 [resolvePhotoPath]
///   拼上当前 photos 目录，旧绝对路径的记录在文件找得到时自动
///   写回相对路径（迁移），找不到时不崩溃、显示缺失占位；
/// - 读/删/裁剪/旋转/分享等文件操作一律先经 [resolvePhotoPath]
///   解析，不再有任何地方直接用库里的原始 path 拼文件。
class PhotoService {
  PhotoService._();

  static final PhotoService instance = PhotoService._();

  final ImagePicker _picker = ImagePicker();
  final _uuid = const Uuid();

  /// PDF 渲染服务（renderer 可替换，测试注入 fake）。
  final PdfRenderService pdfRenderService = PdfRenderService();

  /// 测试用：覆盖 photos 目录（生产代码始终用 path_provider）。
  @visibleForTesting
  static Directory? photosDirOverride;

  /// 测试用：覆盖原 PDF 目录（生产代码始终用 path_provider）。
  @visibleForTesting
  static Directory? sourcePdfDirOverride;

  /// 存入数据库的相对路径形式：只留文件名。
  /// 旧绝对路径与 `photos/<uuid>.jpg` 形式的相对路径都归一化为文件名。
  static String toStoredPath(String path) => p.basename(path);

  /// 该条记录是否还是旧的绝对路径写法，需要迁移。
  static bool needsMigration(String storedPath) => p.isAbsolute(storedPath);

  /// 把库里存的路径（相对文件名，或旧的绝对路径）解析为当前
  /// 沙盒下的绝对路径：
  /// - 绝对路径且文件就在该处（当前沙盒、或测试用的临时文件）：
  ///   直接用，不改动；
  /// - 绝对路径但文件已不在该处（旧版全能签重装后沙盒 UUID 变了）：
  ///   取 basename 拼上当前 photos 目录；
  /// - 相对路径（文件名）：拼上当前 photos 目录。
  Future<String> resolvePhotoPath(String storedPath) async {
    if (p.isAbsolute(storedPath)) {
      if (await File(storedPath).exists()) return storedPath;
    }
    final dir = await _photoDir;
    return p.join(dir.path, p.basename(storedPath));
  }

  /// 解析后的照片文件。
  Future<File> resolvePhotoFile(String storedPath) async =>
      File(await resolvePhotoPath(storedPath));

  /// 解析后的照片文件是否存在。
  Future<bool> photoFileExists(String storedPath) async =>
      await (await resolvePhotoFile(storedPath)).exists();

  /// 证件照片目录（备份导出/导入用；测试可用 photosDirOverride 覆盖）。
  Future<Directory> get photosDirectory async => _photoDir;

  /// 原 PDF 文件目录（备份导出/导入用；测试可用 sourcePdfDirOverride 覆盖）。
  Future<Directory> get sourcePdfDirectory async => _sourcePdfDir;

  Future<Directory> get _photoDir async {
    if (photosDirOverride != null) return photosDirOverride!;
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'photos'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 原 PDF 文件目录（第 15 条）：与 photos 分开放，避免清空照片时
  /// 误删原 PDF；文件名同样只存相对名（`<uuid>.pdf`）。
  Future<Directory> get _sourcePdfDir async {
    if (sourcePdfDirOverride != null) return sourcePdfDirOverride!;
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'source_pdfs'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 把 PDF 原文件字节存入沙盒 source_pdfs/ 目录，返回存入数据库的
  /// 相对文件名（`<uuid>.pdf`，与照片同款只存文件名做法）。
  Future<String> savePdfBytesToSandbox(Uint8List bytes) async {
    final dir = await _sourcePdfDir;
    final fileName = '${_uuid.v4()}.pdf';
    final target = File(p.join(dir.path, fileName));
    await target.writeAsBytes(bytes);
    return fileName;
  }

  /// 把库里存的原 PDF 路径（相对文件名，或旧的绝对路径）解析为
  /// 当前沙盒下的绝对路径（与 resolvePhotoPath 同款规则）。
  Future<String> resolveSourcePdfPath(String storedPath) async {
    if (p.isAbsolute(storedPath)) {
      if (await File(storedPath).exists()) return storedPath;
    }
    final dir = await _sourcePdfDir;
    return p.join(dir.path, p.basename(storedPath));
  }

  /// 解析后的原 PDF 文件。
  Future<File> resolveSourcePdfFile(String storedPath) async =>
      File(await resolveSourcePdfPath(storedPath));

  /// 解析后的原 PDF 文件是否存在。
  Future<bool> sourcePdfFileExists(String storedPath) async =>
      await (await resolveSourcePdfFile(storedPath)).exists();

  /// 删除沙盒中的原 PDF 文件（忽略不存在的情况）。
  Future<void> deleteSourcePdfFile(String storedPath) async {
    try {
      final file = await resolveSourcePdfFile(storedPath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // 文件删除失败不阻塞数据库记录的删除。
    }
  }

  /// 删除应用沙盒内全部原 PDF 文件（清空数据时使用）。
  Future<void> deleteAllSourcePdfFiles() async {
    try {
      final dir = await _sourcePdfDir;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // 忽略。
    }
  }

  /// 把 image_picker 得到的临时文件复制到应用沙盒 photos/ 目录，
  /// 返回 [DocumentPhoto]（不写数据库，由调用方决定何时入库）。
  /// 临时文件不存在或为空时抛 [PhotoAddFailure]（原图在 iCloud 上没下来
  /// 时常见），不静默失败。
  Future<DocumentPhoto> copyToSandbox(
      XFile picked, String documentId, String label) async {
    final dir = await _photoDir;
    final ext = p.extension(picked.path).isEmpty
        ? '.jpg'
        : p.extension(picked.path);
    final fileName = '${_uuid.v4()}$ext';
    final target = File(p.join(dir.path, fileName));
    final source = File(picked.path);
    if (!await source.exists() || await source.length() == 0) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.icloud,
          PhotoAddFailure.icloudMissingFileMessage);
    }
    try {
      await source.copy(target.path);
    } on FileSystemException catch (e) {
      throw PhotoAddFailure.fromPickError(e);
    }
    // 存入沙盒后、OCR 之前：按照片里的文字方向自动旋转到正向；
    // 方向无法确定或旋转失败时保持原图不动，不阻塞照片添加。
    try {
      await OcrService.instance.autoOrient(target.path);
    } catch (_) {
      // 保持原图。
    }
    return DocumentPhoto(
      id: _uuid.v4(),
      documentId: documentId,
      path: target.path,
      label: label,
      createdAt: DateTime.now(),
    );
  }

  /// 从相机拍照并存入沙盒；用户取消返回 null（不写数据库）。
  /// 权限拒绝等失败时抛 [PhotoAddFailure]。
  Future<DocumentPhoto?> takePhotoToSandbox(
      String documentId, String label) async {
    try {
      final picked = await _picker.pickImage(
          source: ImageSource.camera, imageQuality: 85);
      if (picked == null) return null;
      return await copyToSandbox(picked, documentId, label);
    } on PhotoAddFailure {
      rethrow;
    } catch (e) {
      throw PhotoAddFailure.fromPickError(e);
    }
  }

  /// 从相册选择并存入沙盒；用户取消返回 null（不写数据库）。
  /// iCloud 原图需要下载：pickImage 会等下载完成或失败，失败时抛
  /// [PhotoAddFailure]（含 iCloud 指引），不静默失败。
  Future<DocumentPhoto?> pickFromGalleryToSandbox(
      String documentId, String label) async {
    try {
      final picked = await _picker.pickImage(
          source: ImageSource.gallery, imageQuality: 85);
      if (picked == null) return null;
      return await copyToSandbox(picked, documentId, label);
    } on PhotoAddFailure {
      rethrow;
    } catch (e) {
      throw PhotoAddFailure.fromPickError(e);
    }
  }

  /// 从相册多选并存入沙盒；用户取消返回空列表。
  /// 照片数量不设上限（image_picker 不传 limit）。
  /// iCloud 原图需要下载：失败时抛 [PhotoAddFailure]（含 iCloud 指引），
  /// 不静默失败；已选中的前几张已存入沙盒，失败不回滚（调用方提示用户）。
  Future<List<DocumentPhoto>> pickMultipleFromGalleryToSandbox(
    String documentId,
    int firstIndex,
  ) async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 85);
      final photos = <DocumentPhoto>[];
      for (var i = 0; i < picked.length; i++) {
        photos.add(await copyToSandbox(
            picked[i], documentId, photoLabelForIndex(firstIndex + i)));
      }
      return photos;
    } on PhotoAddFailure {
      rethrow;
    } catch (e) {
      throw PhotoAddFailure.fromPickError(e);
    }
  }

  /// 从相机拍照，返回存入沙盒后的 [DocumentPhoto]；用户取消返回 null。
  Future<DocumentPhoto?> takePhoto(String documentId, String label) async {
    return takePhotoToSandbox(documentId, label);
  }

  /// 从相册选择，返回存入沙盒后的 [DocumentPhoto]；用户取消返回 null。
  Future<DocumentPhoto?> pickFromGallery(
      String documentId, String label) async {
    return pickFromGalleryToSandbox(documentId, label);
  }

  /// 把图片字节存入沙盒 photos/ 目录（PDF 渲染页用），返回 [DocumentPhoto]
  /// （不写数据库，由调用方决定何时入库；不做 autoOrient——渲染页
  /// 本来就是正向的）。返回的 path 是当前沙盒绝对路径（内存形式）。
  Future<DocumentPhoto> saveBytesToSandbox(
    Uint8List bytes,
    String documentId,
    String label,
  ) async {
    final dir = await _photoDir;
    final fileName = '${_uuid.v4()}.jpg';
    final target = File(p.join(dir.path, fileName));
    await target.writeAsBytes(bytes);
    return DocumentPhoto(
      id: _uuid.v4(),
      documentId: documentId,
      path: target.path,
      label: label,
      createdAt: DateTime.now(),
    );
  }

  /// 选一个 PDF 文件（系统文件选择器，只显示 .pdf）。
  /// 用户取消返回 null；iOS 上用 UIDocumentPickerViewController，全本地。
  /// 平台返回了文件但没给路径时抛错，不静默返回（否则调用方会当作
  /// 用户取消而没有任何提示）。
  Future<String?> pickPdfPath() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (file == null) return null;
    final path = file.path;
    if (path == null) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.unknown, PhotoAddFailure.pdfNoPathMessage);
    }
    return path;
  }

  /// 把 [pdfPath] 处的 PDF 各页渲染成图片并存入沙盒（第 7 条）：
  /// 每页一张 JPEG（2 倍点尺寸，足够 OCR），标注“第 N 页”，
  /// 全部页都导入、不截断（照片数量不设上限）。
  /// 返回存入沙盒的照片列表、PDF 总页数与原 PDF 文件名
  /// （第 15 条：渲染成功后把原 PDF 字节也存一份到 source_pdfs/，
  /// 只存相对文件名）。
  /// 渲染失败抛 [PhotoAddFailure]。
  ///
  /// v1.0.17 改走字节路线：先把文件读成字节，用
  /// [PdfRenderService.renderData] 内存渲染，不再把路径交给 pdfx——
  /// v1.0.16 的 openFile(path) 在真机上所有 PDF 都失败，原因是原生侧
  /// 打不开选择器给出的临时副本路径。文件不存在时按 iCloud 未下载
  /// 处理（路径已给出却没有文件，就是还没下载到本机）；底层错误
  /// 经 debugPrint 记录类型与详情后由 [PhotoAddFailure.fromPickError]
  /// 翻译成具体文案，不再只给通用提示。
  Future<({List<DocumentPhoto> photos, int totalPages, String? sourcePdf})>
      importPdfPages(
    String pdfPath,
    String documentId,
    int firstIndex,
  ) async {
    final file = File(pdfPath);
    if (!await file.exists()) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.icloud, PhotoAddFailure.icloudPdfMessage);
    }
    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.unknown, PhotoAddFailure.pdfReadFailedMessage);
    }
    if (bytes.isEmpty) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.unknown, PhotoAddFailure.pdfEmptyMessage);
    }
    ({List<Uint8List> pages, int totalPages}) rendered;
    try {
      rendered = await pdfRenderService.renderData(bytes);
    } catch (e) {
      debugPrint('PDF import failed: ${e.runtimeType}: $e');
      throw PhotoAddFailure.fromPickError(e);
    }
    final pages = rendered.pages;
    if (pages.isEmpty) {
      throw const PhotoAddFailure(
        PhotoAddFailureKind.unknown,
        '这个 PDF 没有可识别的页面，请换一个 PDF 试试。',
      );
    }
    // 第 15 条：渲染成功后再存原 PDF（渲染失败时不留孤儿文件）。
    final sourcePdf = await savePdfBytesToSandbox(bytes);
    final photos = <DocumentPhoto>[];
    for (var i = 0; i < pages.length; i++) {
      photos.add(await saveBytesToSandbox(
        pages[i],
        documentId,
        '第 ${firstIndex + i + 1} 页',
      ));
    }
    return (photos: photos, totalPages: rendered.totalPages, sourcePdf: sourcePdf);
  }

  /// 把 [path] 处的图片按 [rect]（显示坐标下的像素矩形）裁剪后写回原文件，
  /// 返回裁剪后的尺寸。纯 Dart 实现（`image` 包，无原生代码），全离线。
  /// 解码前先 [img.bakeOrientation]：Flutter 显示图片时会按 EXIF 方向
  /// 呈现，裁剪框的坐标是显示坐标；先把像素烘焙到与显示一致的方向，
  /// 裁剪才不会错位。裁剪后的文件不再带方向 EXIF（像素已是正向）。
  /// rect 超出图片范围时夹到图片内；解码失败时抛 [PhotoAddFailure]。
  /// [path] 先经 [resolvePhotoPath] 解析（第 8 条）：传入旧绝对路径
  /// 时也能找到当前沙盒下的文件。
  ///
  /// 解码/烘焙/裁剪/编码在后台 isolate 里做（[_cropImageBytes]）：
  /// 12MP 原图在主 isolate 上同步做要 1–3 秒，界面整个冻住、连等待
  /// 转圈都刷不出来；主线程只剩异步文件读写，转圈能正常转。
  Future<({int width, int height})> cropImageFile(
    String path,
    math.Rectangle<int> rect,
  ) async {
    final resolved = await resolvePhotoPath(path);
    final bytes = await File(resolved).readAsBytes();
    final result = await Isolate.run(
      () => _cropImageBytes(
        bytes,
        rect.left,
        rect.top,
        rect.width,
        rect.height,
      ),
    );
    if (result == null) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.unknown, '这张照片无法读取，请换一张照片试试。');
    }
    await File(resolved).writeAsBytes(result.bytes);
    return (width: result.width, height: result.height);
  }

  /// 把 [path] 处的图片顺时针旋转 90°×[quarterTurns] 后写回原文件，
  /// 返回旋转后的尺寸（第 4 条 b：裁剪页的手动旋转）。
  /// 与裁剪页的 RotatedBox 方向一致（正角顺时针）。先 bakeOrientation
  /// 再旋转，与裁剪的显示坐标一致；写回后不再带方向 EXIF。
  /// [quarterTurns] 为 0 时不做任何事、直接返回当前尺寸。
  /// 解码失败时抛 [PhotoAddFailure]。
  /// [path] 先经 [resolvePhotoPath] 解析（第 8 条）。
  ///
  /// 与 [cropImageFile] 一样，重活在后台 isolate 里做（[_rotateImageBytes]），
  /// 不冻住主线程。
  Future<({int width, int height})> rotateImageFile(
    String path,
    int quarterTurns,
  ) async {
    final resolved = await resolvePhotoPath(path);
    final turns = quarterTurns % 4;
    final bytes = await File(resolved).readAsBytes();
    final result = await Isolate.run(() => _rotateImageBytes(bytes, turns));
    if (result == null) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.unknown, '这张照片无法读取，请换一张照片试试。');
    }
    if (turns == 0) {
      // 与原来一致：不转就不写回文件，只返回烘焙后的尺寸。
      return (width: result.width, height: result.height);
    }
    await File(resolved).writeAsBytes(result.bytes);
    return (width: result.width, height: result.height);
  }

  /// 删除沙盒中的照片文件（忽略不存在的情况）。
  /// [path] 先经 [resolvePhotoPath] 解析（第 8 条）：旧绝对路径
  /// 也能删到当前沙盒下的文件；文件已不存在时静默成功。
  Future<void> deleteFile(String path) async {
    try {
      final file = await resolvePhotoFile(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // 文件删除失败不阻塞数据库记录的删除。
    }
  }

  /// 删除某证件的全部照片文件。
  Future<void> deleteAllFilesForDocument(List<DocumentPhoto> photos) async {
    for (final photo in photos) {
      await deleteFile(photo.path);
    }
  }

  /// 删除应用沙盒内全部照片文件（清空数据时使用）。
  Future<void> deleteAllFiles() async {
    try {
      final dir = await _photoDir;
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // 忽略。
    }
  }
}

/// 后台 isolate 里的图片裁剪（[PhotoService.cropImageFile] 用）：
/// 解码 → 烘焙 EXIF 方向 → 按像素矩形裁剪 → JPEG 编码。
/// 解码失败返回 null（调用方再抛 [PhotoAddFailure]；错误对象不跨
/// isolate 传）。只接可跨 isolate 传的值（字节与整数）。
({Uint8List bytes, int width, int height})? _cropImageBytes(
  Uint8List bytes,
  int left,
  int top,
  int width,
  int height,
) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final oriented = img.bakeOrientation(decoded);
  final x = left.clamp(0, oriented.width - 1);
  final y = top.clamp(0, oriented.height - 1);
  final w = width.clamp(1, oriented.width - x);
  final h = height.clamp(1, oriented.height - y);
  final cropped = img.copyCrop(oriented, x: x, y: y, width: w, height: h);
  return (
    bytes: img.encodeJpg(cropped, quality: 90),
    width: cropped.width,
    height: cropped.height,
  );
}

/// 后台 isolate 里的图片旋转（[PhotoService.rotateImageFile] 用）：
/// 解码 → 烘焙 EXIF 方向 → 顺时针旋转 90°×[quarterTurns] → JPEG 编码。
/// [quarterTurns] 为 0 时不旋转、原字节不动，只返回烘焙后的尺寸
/// （调用方也不写回文件）。解码失败返回 null。
({Uint8List bytes, int width, int height})? _rotateImageBytes(
  Uint8List bytes,
  int quarterTurns,
) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final oriented = img.bakeOrientation(decoded);
  final turns = quarterTurns % 4;
  if (turns == 0) {
    return (
      bytes: bytes,
      width: oriented.width,
      height: oriented.height,
    );
  }
  final rotated = img.copyRotate(oriented, angle: 90 * turns);
  return (
    bytes: img.encodeJpg(rotated, quality: 90),
    width: rotated.width,
    height: rotated.height,
  );
}
