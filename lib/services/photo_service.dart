import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/document.dart';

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
  Future<DocumentPhoto> copyToSandbox(
      XFile picked, String documentId, String label) async {
    final dir = await _photoDir;
    final ext = p.extension(picked.path).isEmpty
        ? '.jpg'
        : p.extension(picked.path);
    final fileName = '${_uuid.v4()}$ext';
    final target = File(p.join(dir.path, fileName));
    await File(picked.path).copy(target.path);
    return DocumentPhoto(
      id: _uuid.v4(),
      documentId: documentId,
      path: target.path,
      label: label,
      createdAt: DateTime.now(),
    );
  }

  /// 从相机拍照并存入沙盒；用户取消返回 null（不写数据库）。
  Future<DocumentPhoto?> takePhotoToSandbox(
      String documentId, String label) async {
    final picked =
        await _picker.pickImage(source: ImageSource.camera, imageQuality: 85);
    if (picked == null) return null;
    return copyToSandbox(picked, documentId, label);
  }

  /// 从相册选择并存入沙盒；用户取消返回 null（不写数据库）。
  Future<DocumentPhoto?> pickFromGalleryToSandbox(
      String documentId, String label) async {
    final picked =
        await _picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (picked == null) return null;
    return copyToSandbox(picked, documentId, label);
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
