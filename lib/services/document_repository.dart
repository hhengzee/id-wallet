import 'dart:io';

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

  // ---------- 成员 ----------

  Future<List<Member>> getMembers() => _db.getAllMembers();

  /// 主成员：is_primary 的那位；没有时返回第一位；都没有返回 null。
  Future<Member?> getPrimaryMember() async {
    final members = await _db.getAllMembers();
    if (members.isEmpty) return null;
    return members.where((m) => m.isPrimary).firstOrNull ?? members.first;
  }

  /// 确保有主成员：没有成员时创建“我”作为主成员并返回。
  Future<Member> ensurePrimaryMember() async {
    final primary = await getPrimaryMember();
    if (primary != null) return primary;
    return createMember(Member.seedPrimaryName);
  }

  /// 主用户的真实姓名（第 6 条：银行卡持卡人姓名的默认值）：
  /// - 主成员名字本身不是“我”时直接用它；
  /// - 名字是自动建的“我”时，取该成员已存身份证件上的姓名；
  /// - 都取不到返回 null（调用方留空，绝不把字面“我”填进持卡人姓名）。
  Future<String?> primaryMemberRealName() async {
    final primary = await getPrimaryMember();
    if (primary == null) return null;
    final memberName = primary.name.trim();
    if (memberName.isNotEmpty && memberName != Member.seedPrimaryName) {
      return memberName;
    }
    final docs = await _db.getAllDocuments();
    for (final doc in docs) {
      if (doc.memberId == primary.id && doc.typeId == 'id_card') {
        final name = (doc.fields['name'] ?? '').trim();
        if (name.isNotEmpty) return name;
      }
    }
    return null;
  }

  /// 创建成员：当前没有任何成员时，新成员自动成为主成员。
  Future<Member> createMember(String name) async {
    final members = await _db.getAllMembers();
    final member = Member(
      id: _uuid.v4(),
      name: name.trim(),
      isPrimary: members.isEmpty,
      createdAt: DateTime.now(),
    );
    await _db.insertMember(member);
    return member;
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
    String? memberId,
    String? sourcePdfPath,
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
      // 不指定成员时默认归属主成员（没有成员时先创建“我”）。
      memberId: memberId ?? (await ensurePrimaryMember()).id,
      sourcePdfPath: sourcePdfPath,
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

  /// 删除（第 14 条，软删除）：只写删除时间、取消到期提醒，
  /// 证件与照片文件都保留，放进“最近删除”，30 天内可恢复；
  /// 彻底销毁走 [permanentlyDelete]。
  Future<void> delete(DocumentRecord doc) async {
    await _notifications.cancelFor(doc.id);
    await _db.softDeleteDocument(
      doc.id,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 彻底删除（第 14 条）：删库记录、全部照片文件与原 PDF 文件，不可恢复。
  /// “最近删除”里的手动彻底删除与过期自动清理都走这里。
  /// 软删除不删文件（只写删除时间），恢复时原 PDF 还在。
  Future<void> permanentlyDelete(DocumentRecord doc) async {
    final photos = await _db.getPhotos(doc.id);
    await _notifications.cancelFor(doc.id);
    await _db.deleteDocument(doc.id);
    await _photos.deleteAllFilesForDocument(photos);
    if (doc.sourcePdfPath != null) {
      await _photos.deleteSourcePdfFile(doc.sourcePdfPath!);
    }
  }

  /// 隐藏 / 取消隐藏（第 13 条）：只改标记，不动记录与照片。
  Future<void> setHidden(DocumentRecord doc, bool hidden) async {
    await _db.setDocumentHidden(doc.id, hidden);
  }

  /// 已隐藏的证件（设置－已隐藏列表用）。
  Future<List<DocumentRecord>> getHidden() => _db.getHiddenDocuments();

  /// “最近删除”里的证件：先清理过期（超过 30 天）的再返回列表。
  Future<List<DocumentRecord>> getRecentlyDeleted() async {
    await purgeExpiredDeleted();
    return _db.getDeletedDocuments();
  }

  /// 从“最近删除”恢复回首页（第 14 条）；有有效期时按开关重新排期。
  Future<void> restoreDocument(DocumentRecord doc) async {
    await _db.restoreDocument(doc.id);
    final restored = doc.copyWith(clearDeletedAt: true, hidden: false);
    await _scheduleIfEnabled(restored);
  }

  /// 清理“最近删除”里超过 30 天的证件（含照片文件，第 14 条）：
  /// App 启动时与打开“最近删除”列表时调用。返回清理掉的张数。
  Future<int> purgeExpiredDeleted({DateTime? now}) async {
    final cutoff = (now ?? DateTime.now()).subtract(
      const Duration(days: kTrashRetentionDays),
    );
    final ids = await _db.getExpiredDeletedIds(
      cutoff.millisecondsSinceEpoch,
    );
    for (final id in ids) {
      final doc = await _db.getDocument(id);
      if (doc != null) await permanentlyDelete(doc);
    }
    return ids.length;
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

  /// 读某证件的全部照片。返回的 [DocumentPhoto.path] 始终是解析后的
  /// 当前沙盒绝对路径（第 8 条）：
  /// - 库里存的是相对文件名：拼上当前 photos 目录；
  /// - 旧绝对路径记录（全能签重装前存的）：取 basename 在当前 photos
  ///   目录下找得到就自动修正该条记录（写回相对路径），找不到文件时
  ///   不改库、不崩溃——调用方按缺失占位展示，用户可删除该条或重传。
  Future<List<DocumentPhoto>> getPhotos(String documentId) async {
    final stored = await _db.getPhotos(documentId);
    final resolved = <DocumentPhoto>[];
    for (final photo in stored) {
      final path = await _photos.resolvePhotoPath(photo.path);
      if (PhotoService.needsMigration(photo.path)) {
        if (await File(path).exists()) {
          await _db.updatePhotoPath(
            photo.id,
            PhotoService.toStoredPath(photo.path),
          );
        }
      }
      resolved.add(photo.copyWith(path: path));
    }
    return resolved;
  }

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

  /// 从相册多选照片并入库；用户取消返回空列表。
  /// 照片数量不设上限。
  /// [firstIndex] 为本次第一张照片的序号（用于“正面/反面/照片 N”标注）。
  Future<List<DocumentPhoto>> addPhotosFromGallery(
    String documentId,
    int firstIndex,
  ) async {
    final photos = await _photos.pickMultipleFromGalleryToSandbox(
        documentId, firstIndex);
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
    await _photos.deleteAllSourcePdfFiles();
  }
}
