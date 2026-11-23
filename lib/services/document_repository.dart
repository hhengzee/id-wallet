import 'package:uuid/uuid.dart';

import '../models/document.dart';
import 'database_service.dart';
import 'lock_service.dart';
import 'notification_service.dart';
import 'photo_service.dart';

/// 证件业务层：组合数据库、照片文件与到期提醒，供界面调用。
class DocumentRepository {
  DocumentRepository._();

  static final DocumentRepository instance = DocumentRepository._();

  final _db = DatabaseService.instance;
  final _photos = PhotoService.instance;
  final _notifications = NotificationService.instance;
  final _uuid = const Uuid();

  // ---------- 类型 ----------

  Future<List<DocumentType>> getTypes() => _db.getAllTypes();

  Future<DocumentType> createCustomType(String name, String icon) async {
    final types = await _db.getAllTypes();
    final maxOrder = types.isEmpty
        ? BuiltinTypes.all.length
        : types.map((t) => t.sortOrder).reduce((a, b) => a > b ? a : b);
    final type = DocumentType(
      id: _uuid.v4(),
      name: name.trim(),
      icon: icon,
      isBuiltin: false,
      sortOrder: maxOrder + 1,
    );
    await _db.insertType(type);
    return type;
  }

  Future<void> renameCustomType(DocumentType type, String name) async {
    await _db.updateType(type.copyWith(name: name.trim()));
  }

  Future<void> deleteCustomType(String typeId) async {
    final count = await _db.countDocumentsOfType(typeId);
    if (count > 0) {
      throw StateError('该类型下还有证件，无法删除');
    }
    await _db.deleteType(typeId);
  }

  // ---------- 证件 ----------

  Future<List<DocumentRecord>> getAll() => _db.getAllDocuments();

  Future<List<DocumentRecord>> search(String keyword) {
    if (keyword.trim().isEmpty) return _db.getAllDocuments();
    return _db.searchDocuments(keyword.trim());
  }

  Future<List<DocumentRecord>> getExpiringSoon() => _db.getExpiringSoon();

  Future<DocumentRecord> create({
    required String typeId,
    required String label,
    String number = '',
    DateTime? issueDate,
    DateTime? expiryDate,
    String notes = '',
    Map<String, String> fields = const {},
    Map<String, double> fieldConfidence = const {},
    String? ocrText,
  }) async {
    final now = DateTime.now();
    final doc = DocumentRecord(
      id: _uuid.v4(),
      typeId: typeId,
      label: label.trim(),
      number: number.trim(),
      issueDate: issueDate,
      expiryDate: expiryDate,
      notes: notes.trim(),
      fields: fields,
      fieldConfidence: fieldConfidence,
      ocrText: ocrText,
      createdAt: now,
      updatedAt: now,
      // 新证件排到最后。
      sortOrder: await _db.getMaxDocumentSortOrder() + 1,
    );
    await _db.insertDocument(doc);
    await _scheduleIfEnabled(doc);
    return doc;
  }

  Future<DocumentRecord> update(DocumentRecord doc) async {
    final updated = doc.copyWith(updatedAt: DateTime.now());
    await _db.updateDocument(updated);
    await _scheduleIfEnabled(updated);
    return updated;
  }

  Future<void> delete(DocumentRecord doc) async {
    final photos = await _db.getPhotos(doc.id);
    await _notifications.cancelFor(doc.id);
    await _db.deleteDocument(doc.id);
    await _photos.deleteAllFilesForDocument(photos);
  }

  /// 按 [orderedIds] 的顺序重排证件（首页长按拖动排序后调用），
  /// 写库后下次打开仍是这个顺序。
  Future<void> reorderDocuments(List<String> orderedIds) async {
    await _db.updateDocumentSortOrders(orderedIds);
  }

  Future<void> _scheduleIfEnabled(DocumentRecord doc) async {
    if (await SettingsService.instance.remindersEnabled) {
      await _notifications.scheduleFor(doc);
    } else {
      await _notifications.cancelFor(doc.id);
    }
  }

  Future<void> rescheduleAllReminders() async {
    if (await SettingsService.instance.remindersEnabled) {
      await _notifications.rescheduleAll();
    } else {
      await _notifications.cancelAll();
    }
  }

  // ---------- 照片 ----------

  Future<List<DocumentPhoto>> getPhotos(String documentId) =>
      _db.getPhotos(documentId);

  Future<DocumentPhoto?> addPhotoFromCamera(
      String documentId, String label) async {
    final photo = await _photos.takePhoto(documentId, label);
    if (photo == null) return null;
    await _db.insertPhoto(photo);
    return photo;
  }

  Future<DocumentPhoto?> addPhotoFromGallery(
      String documentId, String label) async {
    final photo = await _photos.pickFromGallery(documentId, label);
    if (photo == null) return null;
    await _db.insertPhoto(photo);
    return photo;
  }

  /// 从相册多选 [maxCount] 张照片并入库；用户取消返回空列表。
  /// [firstIndex] 为本次第一张照片的序号（用于“正面/反面/照片 N”标注）。
  Future<List<DocumentPhoto>> addPhotosFromGallery(
      String documentId, int firstIndex,
      {required int maxCount}) async {
    final photos = await _photos.pickMultipleFromGalleryToSandbox(
        documentId, firstIndex,
        maxCount: maxCount);
    for (final photo in photos) {
      await _db.insertPhoto(photo);
    }
    return photos;
  }

  /// 把已存入沙盒的照片写入数据库（编辑页暂存照片入库时使用）。
  Future<void> addStagedPhoto(DocumentPhoto photo) async {
    await _db.insertPhoto(photo);
  }

  Future<void> deletePhoto(DocumentPhoto photo) async {
    await _db.deletePhoto(photo.id);
    await _photos.deleteFile(photo.path);
  }

  Future<void> renamePhoto(DocumentPhoto photo, String label) async {
    await _db.updatePhotoLabel(photo.id, label);
  }

  // ---------- 清空 ----------

  Future<void> deleteAllData() async {
    await _notifications.cancelAll();
    await _db.deleteAll();
    await _photos.deleteAllFiles();
  }
}
