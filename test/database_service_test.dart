import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 数据库迁移测试：v2→v3（老库无 sort_order 列）与 v3→v4
/// （老库无 members 表、无 member_id 列）升级后，现有证件保持
/// 原来的展示顺序，随后 reorderDocuments 能改顺序、重启后仍有效；
/// v4 升级时有证件则建一位主成员“我”并把老证件归给他，
/// 无证件时不预建成员。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late String dbPath;

  setUp(() {
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
  });

  tearDown(() async {
    final service = DatabaseService.instance;
    final db = await service.database;
    await db.close();
    service.debugReset();
    DatabaseService.debugDatabasePath = null;
    final file = File(dbPath);
    if (await file.exists()) await file.delete();
  });

  /// 建一个 v2 结构的库：documents 表没有 sort_order 列。
  Future<void> createV2Database(List<Map<String, Object?>> docs) async {
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 2,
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
              FOREIGN KEY (type_id) REFERENCES document_types (id)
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
        },
      ),
    );
    await db.insert('document_types', {
      'id': 'id_card',
      'name': '身份证',
      'icon': 'id',
      'is_builtin': 1,
      'sort_order': 1,
    });
    for (final doc in docs) {
      await db.insert('documents', doc);
    }
    await db.close();
  }

  Map<String, Object?> docRow(String id, int updatedAt) => {
        'id': id,
        'type_id': 'id_card',
        'label': id,
        'number': '',
        'fields_json': '{}',
        'created_at': 1000,
        'updated_at': updatedAt,
      };

  /// 建一个 v3 结构的库：documents 表有 sort_order 列，
  /// 但没有 members 表、没有 member_id 列。
  Future<void> createV3Database(List<Map<String, Object?>> docs) async {
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 3,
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
              FOREIGN KEY (type_id) REFERENCES document_types (id)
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
        },
      ),
    );
    await db.insert('document_types', {
      'id': 'id_card',
      'name': '身份证',
      'icon': 'id',
      'is_builtin': 1,
      'sort_order': 1,
    });
    for (final doc in docs) {
      await db.insert('documents', doc);
    }
    await db.close();
  }

  /// 建一个 v4 结构的库：v3 结构 + members 表与 member_id 列，
  /// 但没有“保险”类型（v5 才补）。
  Future<void> createV4Database(List<Map<String, Object?>> docs) async {
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 4,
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
            CREATE TABLE members (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              is_primary INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL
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
              FOREIGN KEY (type_id) REFERENCES document_types (id)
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
        },
      ),
    );
    await db.insert('document_types', {
      'id': 'id_card',
      'name': '身份证',
      'icon': 'id',
      'is_builtin': 1,
      'sort_order': 1,
    });
    for (final doc in docs) {
      await db.insert('documents', doc);
    }
    await db.close();
  }

  /// 建一个 v5 结构的库：v4 结构 + “保险”类型已补插，
  /// 但 documents 表没有 hidden / deleted_at 列（v6 才加）。
  Future<void> createV5Database(List<Map<String, Object?>> docs) async {
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 5,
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
            CREATE TABLE members (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              is_primary INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL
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
              FOREIGN KEY (type_id) REFERENCES document_types (id)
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
        },
      ),
    );
    await db.insert('document_types', {
      'id': 'id_card',
      'name': '身份证',
      'icon': 'id',
      'is_builtin': 1,
      'sort_order': 1,
    });
    await db.insert('document_types', {
      'id': 'insurance',
      'name': '保险',
      'icon': 'insurance',
      'is_builtin': 1,
      'sort_order': 7,
    });
    for (final doc in docs) {
      await db.insert('documents', doc);
    }
    await db.close();
  }

  test('v3 升级到 v4：有证件时建一位主成员“我”，老证件全归他', () async {
    await createV3Database([
      docRow('A', 3000),
      docRow('B', 2000),
    ]);

    final service = DatabaseService.instance;
    final members = await service.getAllMembers();
    final docs = await service.getAllDocuments();

    expect(members, hasLength(1));
    expect(members.first.isPrimary, isTrue);
    expect(members.first.name, '我');
    expect(
      docs.map((d) => d.memberId).toSet(),
      {members.first.id},
    );
  });

  test('v3 升级到 v4：没有证件时不预建成员', () async {
    await createV3Database([]);

    final service = DatabaseService.instance;
    expect(await service.getAllMembers(), isEmpty);
  });

  test('v4 升级到 v5：补插内置类型“保险”，老证件不受影响', () async {
    await createV4Database([docRow('A', 3000)]);

    final service = DatabaseService.instance;
    final types = await service.getAllTypes();
    final insurance =
        types.where((t) => t.id == 'insurance').toList();
    expect(insurance, hasLength(1));
    expect(insurance.first.name, '保险');
    expect(insurance.first.icon, 'insurance');
    expect(insurance.first.isBuiltin, isTrue);
    expect(insurance.first.sortOrder, 7);
    // 老证件还在。
    expect((await service.getAllDocuments()).map((d) => d.id), ['A']);

    // 模拟重启再打开一次：补插幂等，不重复建。
    final db = await service.database;
    await db.close();
    service.debugReset();
    final typesAgain = await service.getAllTypes();
    expect(typesAgain.where((t) => t.id == 'insurance'), hasLength(1));
  });

  test('v5 升级到 v6：加 hidden/deleted_at 列，老证件默认可见、未删除', () async {
    await createV5Database([
      docRow('A', 3000),
      docRow('B', 2000),
    ]);

    final service = DatabaseService.instance;
    final docs = await service.getAllDocuments();
    expect(docs.map((d) => d.id), ['A', 'B']);
    expect(docs.every((d) => !d.hidden), isTrue);
    expect(docs.every((d) => d.deletedAt == null), isTrue);
    expect(await service.getHiddenDocuments(), isEmpty);
    expect(await service.getDeletedDocuments(), isEmpty);

    // 模拟重启再打开一次：v6 迁移幂等，不重复加列、不报错。
    final db = await service.database;
    await db.close();
    service.debugReset();
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['A', 'B'],
    );
  });

  /// 建一个 v6 结构的库：v5 结构 + hidden / deleted_at 列，
  /// 但 documents 表没有 source_pdf_path 列（v7 才加）。
  Future<void> createV6Database(List<Map<String, Object?>> docs) async {
    final db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 6,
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
            CREATE TABLE members (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              is_primary INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL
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
              FOREIGN KEY (type_id) REFERENCES document_types (id)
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
        },
      ),
    );
    await db.insert('document_types', {
      'id': 'id_card',
      'name': '身份证',
      'icon': 'id',
      'is_builtin': 1,
      'sort_order': 1,
    });
    await db.insert('document_types', {
      'id': 'insurance',
      'name': '保险',
      'icon': 'insurance',
      'is_builtin': 1,
      'sort_order': 7,
    });
    for (final doc in docs) {
      await db.insert('documents', doc);
    }
    await db.close();
  }

  test('v6 升级到 v7：加 source_pdf_path 列，老证件默认无原 PDF', () async {
    await createV6Database([
      docRow('A', 3000),
      docRow('B', 2000),
    ]);

    final service = DatabaseService.instance;
    final docs = await service.getAllDocuments();
    expect(docs.map((d) => d.id), ['A', 'B']);
    expect(docs.every((d) => d.sourcePdfPath == null), isTrue);

    // 新字段可写入、读回一致。
    final now = DateTime.now();
    await service.insertDocument(DocumentRecord(
      id: 'C',
      typeId: 'insurance',
      label: '保险',
      createdAt: now,
      updatedAt: now,
      sourcePdfPath: 'abc123.pdf',
    ));
    expect(
      (await service.getDocument('C'))?.sourcePdfPath,
      'abc123.pdf',
    );

    // 模拟重启再打开一次：v7 迁移幂等，不重复加列、不报错，老证件还在。
    final db = await service.database;
    await db.close();
    service.debugReset();
    // 三个证件的 sort_order 都是 0（未手动排序），getAllDocuments 按
    // sort_order ASC、updated_at DESC 排：刚写入的 C（updated_at 最新）
    // 在最前，A（3000）先于 B（2000）。
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['C', 'A', 'B'],
    );
    expect(
      (await service.getDocument('C'))?.sourcePdfPath,
      'abc123.pdf',
    );
  });

  test('隐藏：getAll 排除、getHidden 包含，取消隐藏回首页', () async {
    await createV5Database([docRow('A', 3000), docRow('B', 2000)]);
    final service = DatabaseService.instance;
    await service.getAllDocuments(); // 触发升级

    await service.setDocumentHidden('A', true);
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['B'],
    );
    expect(
      (await service.getHiddenDocuments()).map((d) => d.id).toList(),
      ['A'],
    );
    // 已隐藏的不进到期提醒：给 A 一个 10 天后到期的有效期也不出现。
    await service.updateDocument(
      (await service.getDocument('A'))!.copyWith(
        expiryDate: DateTime.now().add(const Duration(days: 10)),
      ),
    );
    expect(
      (await service.getExpiringSoon()).map((d) => d.id).toList(),
      isEmpty,
    );

    await service.setDocumentHidden('A', false);
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['A', 'B'],
    );
    expect(await service.getHiddenDocuments(), isEmpty);
  });

  test('软删除：getAll 与到期提醒排除、getDeleted 包含，恢复回首页', () async {
    await createV5Database([docRow('A', 3000), docRow('B', 2000)]);
    final service = DatabaseService.instance;
    await service.getAllDocuments(); // 触发升级
    await service.updateDocument(
      (await service.getDocument('A'))!.copyWith(
        expiryDate: DateTime.now().add(const Duration(days: 10)),
      ),
    );

    final deletedAt = DateTime.now().millisecondsSinceEpoch;
    await service.softDeleteDocument('A', deletedAt);
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['B'],
    );
    expect(
      (await service.getDeletedDocuments()).map((d) => d.id).toList(),
      ['A'],
    );
    expect(
      (await service.getExpiringSoon()).map((d) => d.id).toList(),
      isEmpty,
    );
    // 已删除的不在已隐藏里。
    expect(await service.getHiddenDocuments(), isEmpty);

    await service.restoreDocument('A');
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['A', 'B'],
    );
    expect(await service.getDeletedDocuments(), isEmpty);
  });

  test('reorderDocuments 改顺序后，重新打开仍是新顺序', () async {
    await createV2Database([
      docRow('A', 3000),
      docRow('B', 2000),
      docRow('C', 1000),
    ]);
    final service = DatabaseService.instance;
    await service.getAllDocuments(); // 触发升级

    await service.updateDocumentSortOrders(['C', 'A', 'B']);
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['C', 'A', 'B'],
    );

    // 模拟重启：关库、丢缓存、再打开。
    final db = await service.database;
    await db.close();
    service.debugReset();
    expect(
      (await service.getAllDocuments()).map((d) => d.id).toList(),
      ['C', 'A', 'B'],
    );
    expect(await service.getMaxDocumentSortOrder(), 3);
  });

  test('过期清理：deleted_at 超过 30 天的 id 能查到，30 天内的查不到', () async {
    await createV5Database([docRow('A', 3000), docRow('B', 2000)]);
    final service = DatabaseService.instance;
    await service.getAllDocuments(); // 触发升级
    final now = DateTime.now();
    await service.softDeleteDocument(
      'A',
      now.subtract(const Duration(days: 31)).millisecondsSinceEpoch,
    );
    await service.softDeleteDocument(
      'B',
      now.subtract(const Duration(days: 29)).millisecondsSinceEpoch,
    );

    final expired = await service.getExpiredDeletedIds(
      now.subtract(const Duration(days: 30)).millisecondsSinceEpoch,
    );
    expect(expired, ['A']);
  });
}
