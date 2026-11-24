import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/document.dart';
import 'ocr/ocr_service.dart';

/// 按证件类型的一次可上传照片上限：
/// 身份证 / 护照 / 驾驶证 / 银行卡 / 社保卡各 2 张（正反面），
/// 户口本与自定义类型 10 张（多页）。
const Map<String, int> maxPhotosByType = {
  'id_card': 2,
  'passport': 2,
  'driver_license': 2,
  'bank_card': 2,
  'social_security': 2,
  'household': 10,
};

/// 某证件类型最多可添加几张照片（未列出的类型默认 10 张）。
int maxPhotosForType(String typeId) => maxPhotosByType[typeId] ?? 10;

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

  /// 把 image_picker / 文件系统的底层错误翻译成用户能看懂的原因。
  /// image_picker iOS 端的错误码（image_picker_ios 0.8.13）：
  /// photo_access_denied / camera_access_denied 为权限拒绝；
  /// invalid_image 为取图数据失败——相册里只有缩略图、原图在 iCloud 上
  /// 下不来时走的就是这条（loadDataRepresentation 报错）。
  factory PhotoAddFailure.fromPickError(Object error) {
    if (error is PhotoAddFailure) return error;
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
class PhotoService {
  PhotoService._();

  static final PhotoService instance = PhotoService._();

  final ImagePicker _picker = ImagePicker();
  final _uuid = const Uuid();

  Future<Directory> get _photoDir async {
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(appDir.path, 'photos'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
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
  /// [maxCount] 为本次最多选几张（调用方按类型上限与已添加数算出剩余量传入，
  /// image_picker 在 iOS 上用系统多选框限制可选数量）。
  /// iCloud 原图需要下载：失败时抛 [PhotoAddFailure]（含 iCloud 指引），
  /// 不静默失败；已选中的前几张已存入沙盒，失败不回滚（调用方提示用户）。
  Future<List<DocumentPhoto>> pickMultipleFromGalleryToSandbox(
      String documentId, int firstIndex,
      {required int maxCount}) async {
    try {
      final picked = await _picker.pickMultiImage(
          imageQuality: 85, limit: maxCount);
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

  /// 把 [path] 处的图片按 [rect]（显示坐标下的像素矩形）裁剪后写回原文件，
  /// 返回裁剪后的尺寸。纯 Dart 实现（`image` 包，无原生代码），全离线。
  /// 解码前先 [img.bakeOrientation]：Flutter 显示图片时会按 EXIF 方向
  /// 呈现，裁剪框的坐标是显示坐标；先把像素烘焙到与显示一致的方向，
  /// 裁剪才不会错位。裁剪后的文件不再带方向 EXIF（像素已是正向）。
  /// rect 超出图片范围时夹到图片内；解码失败时抛 [PhotoAddFailure]。
  Future<({int width, int height})> cropImageFile(
    String path,
    math.Rectangle<int> rect,
  ) async {
    final bytes = await File(path).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const PhotoAddFailure(
          PhotoAddFailureKind.unknown, '这张照片无法读取，请换一张照片试试。');
    }
    final oriented = img.bakeOrientation(decoded);
    final x = rect.left.clamp(0, oriented.width - 1).toInt();
    final y = rect.top.clamp(0, oriented.height - 1).toInt();
    final w = rect.width.clamp(1, oriented.width - x).toInt();
    final h = rect.height.clamp(1, oriented.height - y).toInt();
    final cropped = img.copyCrop(oriented, x: x, y: y, width: w, height: h);
    await File(path).writeAsBytes(img.encodeJpg(cropped, quality: 90));
    return (width: cropped.width, height: cropped.height);
  }

  /// 删除沙盒中的照片文件（忽略不存在的情况）。
  Future<void> deleteFile(String path) async {
    try {
      final file = File(path);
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
