import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/document.dart';
import 'photo_service.dart';

/// 本地 SQLite 数据库（sqflite），全部数据只保存在本机。
class DatabaseService {
  DatabaseService._();

  static final DatabaseService instance = DatabaseService._();

  /// 测试用：覆盖数据库文件路径（仅测试使用）。
  @visibleForTesting
  static String? debugDatabasePath;

  /// 测试用：丢弃已打开的数据库连接（仅测试使用）。
  @visibleForTesting
  void debugReset() {
    _db = null;
  }

  Database? _db;

  Future<Database> get database async {
    final db = _db;
    if (db != null) return db;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    final path = debugDatabasePath ?? p.join(dir, 'id_wallet.db');
    return openDatabase(
      path,
      version: 7,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE document_types (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            icon TEXT NOT NULL,
            is_builtin INTEGER NOT NULL DEFAULT 0,
            sort_order INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE documents (
            id TEXT PRIMARY KEY,
            type_id TEXT NOT NULL,
            label TEXT NOT NULL,
            number TEXT NOT NULL DEFAULT '',
            issue_date INTEGER,
            expiry_date INTEGER,
            notes TEXT NOT NULL DEFAULT '',
            fields_json TEXT NOT NULL DEFAULT '{}',
            ocr_text TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            sort_order INTEGER NOT NULL DEFAULT 0,
            member_id TEXT,
            hidden INTEGER NOT NULL DEFAULT 0,
            deleted_at INTEGER,
            source_pdf_path TEXT,
            FOREIGN KEY (type_id) REFERENCES document_types (id)
          )
        ''');
        await db.execute('''
          CREATE TABLE members (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            is_primary INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE photos (
            id TEXT PRIMARY KEY,
            document_id TEXT NOT NULL,
            path TEXT NOT NULL,
            label TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
          )
        ''');
        await db.execute(
            'CREATE INDEX idx_documents_type ON documents (type_id)');
        await db.execute(
            'CREATE INDEX idx_documents_member ON documents (member_id)');
        await db.execute(
            'CREATE INDEX idx_documents_expiry ON documents (expiry_date)');
        await db.execute(
            'CREATE INDEX idx_documents_deleted ON documents (deleted_at)');
        await db.execute(
            'CREATE INDEX idx_photos_document ON photos (document_id)');

        // 写入内置证件类型。
        for (final t in BuiltinTypes.all) {
          await db.insert('document_types', t.toMap());
        }
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          // v2：OCR 结构化字段（JSON）与识别全文。
          await db.execute(
              "ALTER TABLE documents ADD COLUMN fields_json TEXT NOT NULL DEFAULT '{}'");
          await db.execute('ALTER TABLE documents ADD COLUMN ocr_text TEXT');
        }
        if (oldVersion < 3) {
          // v3：卡片手动排序。先加列，再按现有展示顺序（updated_at 倒序，
          // 即老用户现在看到的顺序）回填 sort_order，保证升级后顺序不变。
          await db.execute(
              'ALTER TABLE documents ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0');
          final rows = await db.query(
            'documents',
            columns: ['id'],
            orderBy: 'updated_at DESC',
          );
          for (var i = 0; i < rows.length; i++) {
            await db.update(
              'documents',
              {'sort_order': i + 1},
              where: 'id = ?',
              whereArgs: [rows[i]['id']],
            );
          }
        }
        if (oldVersion < 4) {
          // v4：家庭成员。新建 members 表、证件加 member_id 列；
          // 已有证件全部归属自动创建的主成员“我”（固定 id，幂等）。
          await db.execute('''
            CREATE TABLE members (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              is_primary INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute(
              'ALTER TABLE documents ADD COLUMN member_id TEXT');
          await db.execute(
              'CREATE INDEX idx_documents_member ON documents (member_id)');
          final countRows = await db.rawQuery(
              'SELECT COUNT(*) AS c FROM documents');
          final docCount = (countRows.first['c'] as int?) ?? 0;
          if (docCount > 0) {
            final now = DateTime.now().millisecondsSinceEpoch;
            await db.insert(
              'members',
              {
                'id': Member.seedPrimaryId,
                'name': Member.seedPrimaryName,
                'is_primary': 1,
                'created_at': now,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            await db.update(
              'documents',
              {'member_id': Member.seedPrimaryId},
              where: 'member_id IS NULL',
            );
          }
        }
        if (oldVersion < 5) {
          // v5：新增内置类型“保险”（第 7 条）。onCreate 已按 BuiltinTypes.all
          // 全量写入（新装直接有）；老库在这里补插，幂等（重复升级不重复建）。
          final insurance = BuiltinTypes.all.firstWhere(
            (t) => t.id == 'insurance',
          );
          await db.insert(
            'document_types',
            insurance.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        if (oldVersion < 6) {
          // v6（第 13、14 条，一次迁移加两列）：
          // - hidden：左滑“隐藏”标记，已隐藏的卡只在设置－已隐藏中出现；
          // - deleted_at：软删除时间戳（毫秒），删除后 30 天内可恢复。
          // 两列默认都是“未隐藏、未删除”，老证件升级后原样留在首页。
          // 先查 PRAGMA 再加列：升级中途被打断后重进也不重复加列。
          final columns = await db.rawQuery(
            'PRAGMA table_info(documents)',
          );
          final names = {
            for (final c in columns) c['name'] as String?,
          };
          if (!names.contains('hidden')) {
            await db.execute(
                'ALTER TABLE documents ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0');
          }
          if (!names.contains('deleted_at')) {
            await db.execute(
                'ALTER TABLE documents ADD COLUMN deleted_at INTEGER');
          }
          await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_documents_deleted ON documents (deleted_at)');
        }
        if (oldVersion < 7) {
          // v7（第 15 条）：原 PDF 文件引用。上传 PDF 时除渲染图外另存
          // 一份原 PDF，只存相对文件名（与照片同款做法）；老记录默认
          // 没有原 PDF（NULL）。先查 PRAGMA 再加列：升级中途被打断后
          // 重进也不重复加列。
          final columns = await db.rawQuery(
            'PRAGMA table_info(documents)',
          );
          final names = {
            for (final c in columns) c['name'] as String?,
          };
          if (!names.contains('source_pdf_path')) {
            await db.execute(
                'ALTER TABLE documents ADD COLUMN source_pdf_path TEXT');
          }
        }
      },
    );
  }

  // ---------- 证件类型 ----------

  Future<List<DocumentType>> getAllTypes() async {
    final db = await database;
    final rows = await db.query('document_types', orderBy: 'sort_order ASC');
    return rows.map(DocumentType.fromMap).toList();
  }

  Future<DocumentType?> getType(String id) async {
    final db = await database;
    final rows =
        await db.query('document_types', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return DocumentType.fromMap(rows.first);
  }

  Future<void> insertType(DocumentType type) async {
    final db = await database;
    await db.insert('document_types', type.toMap());
  }

  Future<void> updateType(DocumentType type) async {
    final db = await database;
    await db.update('document_types', type.toMap(),
        where: 'id = ?', whereArgs: [type.id]);
  }

  /// 仅允许删除自定义类型；删除前该类型下的证件须已清空或改换类型。
  Future<int> deleteType(String id) async {
    final db = await database;
    return db.delete('document_types',
        where: 'id = ? AND is_builtin = 0', whereArgs: [id]);
  }

  Future<int> countDocumentsOfType(String typeId) async {
    final db = await database;
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM documents WHERE type_id = ?', [typeId]);
    return (rows.first['c'] as int?) ?? 0;
  }

  // ---------- 成员 ----------

  /// 全部成员：主成员在最前，其余按创建时间。
  Future<List<Member>> getAllMembers() async {
    final db = await database;
    final rows = await db.query('members',
        orderBy: 'is_primary DESC, created_at ASC');
    return rows.map(Member.fromMap).toList();
  }

  Future<void> insertMember(Member member) async {
    final db = await database;
    await db.insert('members', member.toMap());
  }

  // ---------- 证件记录 ----------

  /// 首页堆叠用的全部证件：已隐藏、已删除（最近删除）的都不在内
  /// （第 13、14 条）；到期提醒的重新排期也走这里，自动排除。
  Future<List<DocumentRecord>> getAllDocuments() async {
    final db = await database;
    // 手动顺序优先（sort_order 越小越靠前）；未排过序的（0）按更新时间倒序。
    final rows = await db.query('documents',
        where: 'hidden = 0 AND deleted_at IS NULL',
        orderBy: 'sort_order ASC, updated_at DESC');
    return rows.map(DocumentRecord.fromMap).toList();
  }

  /// 已隐藏的证件（第 13 条）：设置－已隐藏列表用；已删除的不在内。
  Future<List<DocumentRecord>> getHiddenDocuments() async {
    final db = await database;
    final rows = await db.query('documents',
        where: 'hidden = 1 AND deleted_at IS NULL',
        orderBy: 'sort_order ASC, updated_at DESC');
    return rows.map(DocumentRecord.fromMap).toList();
  }

  /// “最近删除”里的证件（第 14 条）：按删除时间倒序（最近删除的在最前）。
  Future<List<DocumentRecord>> getDeletedDocuments() async {
    final db = await database;
    final rows = await db.query('documents',
        where: 'deleted_at IS NOT NULL',
        orderBy: 'deleted_at DESC');
    return rows.map(DocumentRecord.fromMap).toList();
  }

  /// 设置隐藏/取消隐藏（第 13 条）。
  Future<void> setDocumentHidden(String id, bool hidden) async {
    final db = await database;
    await db.update('documents', {'hidden': hidden ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  /// 软删除（第 14 条）：只写删除时间，不删记录、不删照片；
  /// 恢复前照片文件保留，彻底删除时才一并删文件。
  Future<void> softDeleteDocument(String id, int deletedAtMs) async {
    final db = await database;
    await db.update('documents', {'deleted_at': deletedAtMs},
        where: 'id = ?', whereArgs: [id]);
  }

  /// 从“最近删除”恢复（第 14 条）：清删除时间，并回到首页
  /// （同时清隐藏标记——恢复即回首页）。
  Future<void> restoreDocument(String id) async {
    final db = await database;
    await db.update('documents', {'deleted_at': null, 'hidden': 0},
        where: 'id = ?', whereArgs: [id]);
  }

  /// 已超过保留期的“最近删除”证件 id（第 14 条自动清理用）：
  /// [beforeMs] 之前删除的全部算过期。
  Future<List<String>> getExpiredDeletedIds(int beforeMs) async {
    final db = await database;
    final rows = await db.query('documents',
        columns: ['id'],
        where: 'deleted_at IS NOT NULL AND deleted_at < ?',
        whereArgs: [beforeMs]);
    return [for (final r in rows) r['id'] as String];
  }

  Future<DocumentRecord?> getDocument(String id) async {
    final db = await database;
    final rows =
        await db.query('documents', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return DocumentRecord.fromMap(rows.first);
  }

  Future<void> insertDocument(DocumentRecord doc) async {
    final db = await database;
    await db.insert('documents', doc.toMap());
  }

  Future<void> updateDocument(DocumentRecord doc) async {
    final db = await database;
    await db.update('documents', doc.toMap(),
        where: 'id = ?', whereArgs: [doc.id]);
  }

  Future<void> deleteDocument(String id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('photos', where: 'document_id = ?', whereArgs: [id]);
      await txn.delete('documents', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<List<DocumentRecord>> searchDocuments(String keyword) async {
    final db = await database;
    final like = '%$keyword%';
    final rows = await db.query('documents',
        where:
            '(label LIKE ? OR number LIKE ?) AND hidden = 0 AND deleted_at IS NULL',
        whereArgs: [like, like],
        orderBy: 'sort_order ASC, updated_at DESC');
    return rows.map(DocumentRecord.fromMap).toList();
  }

  /// 当前最大的 sort_order（新证件排到最后时用）。
  Future<int> getMaxDocumentSortOrder() async {
    final db = await database;
    final rows = await db
        .rawQuery('SELECT MAX(sort_order) AS m FROM documents');
    return (rows.first['m'] as int?) ?? 0;
  }

  /// 按 [orderedIds] 的顺序重排证件（长按拖动排序后调用）：
  /// 第 1 个 sort_order = 1，第 2 个 = 2……一次事务内写完。
  Future<void> updateDocumentSortOrders(List<String> orderedIds) async {
    final db = await database;
    await db.transaction((txn) async {
      for (var i = 0; i < orderedIds.length; i++) {
        await txn.update(
          'documents',
          {'sort_order': i + 1},
          where: 'id = ?',
          whereArgs: [orderedIds[i]],
        );
      }
    });
  }

  Future<List<DocumentRecord>> getExpiringSoon() async {
    final db = await database;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final limit = today.add(const Duration(days: 30));
    final rows = await db.query('documents',
        where:
            'expiry_date IS NOT NULL AND expiry_date <= ? AND hidden = 0 AND deleted_at IS NULL',
        whereArgs: [limit.millisecondsSinceEpoch],
        orderBy: 'expiry_date ASC');
    return rows.map(DocumentRecord.fromMap).toList();
  }

  // ---------- 照片 ----------

  Future<List<DocumentPhoto>> getPhotos(String documentId) async {
    final db = await database;
    final rows = await db.query('photos',
        where: 'document_id = ?',
        whereArgs: [documentId],
        orderBy: 'created_at ASC');
    return rows.map(DocumentPhoto.fromMap).toList();
  }

  Future<void> insertPhoto(DocumentPhoto photo) async {
    final db = await database;
    // 第 8 条：库里只存相对路径（文件名），不存绝对路径——全能签重装
    // 会换沙盒目录，绝对路径会失效。
    final map = photo.toMap();
    map['path'] = PhotoService.toStoredPath(photo.path);
    await db.insert('photos', map);
  }

  /// 更新某张照片的存储路径（第 8 条迁移：旧绝对路径记录在文件于
  /// 当前沙盒找得到时写回相对路径）。
  Future<void> updatePhotoPath(String id, String storedPath) async {
    final db = await database;
    await db.update('photos', {'path': storedPath},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deletePhoto(String id) async {
    final db = await database;
    await db.delete('photos', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updatePhotoLabel(String id, String label) async {
    final db = await database;
    await db.update('photos', {'label': label},
        where: 'id = ?', whereArgs: [id]);
  }

  // ---------- 其他 ----------

  /// 清空全部数据（设置页“删除全部数据”使用）。
  Future<void> deleteAll() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('photos');
      await txn.delete('documents');
      await txn.delete('members');
      await txn.delete('document_types',
          where: 'is_builtin = 0', whereArgs: []);
    });
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    await db?.close();
  }
}
