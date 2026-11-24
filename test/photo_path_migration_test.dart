import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 照片旧绝对路径迁移测试（第 8 条）：读照片时自动修正记录，
/// 文件确实不存在时不崩溃、不改库。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late String dbPath;
  late Directory photosDir;

  setUp(() {
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    photosDir = Directory.systemTemp.createTempSync('id_wallet_mig_test');
    PhotoService.photosDirOverride = photosDir;
  });

  tearDown(() async {
    final service = DatabaseService.instance;
    final db = await service.database;
    await db.close();
    service.debugReset();
    DatabaseService.debugDatabasePath = null;
    PhotoService.photosDirOverride = null;
    final file = File(dbPath);
    if (await file.exists()) await file.delete();
    if (photosDir.existsSync()) photosDir.deleteSync(recursive: true);
  });

  DocumentRecord doc(String id) {
    final now = DateTime.now();
    return DocumentRecord(
      id: id,
      typeId: 'id_card',
      label: '身份证',
      createdAt: now,
      updatedAt: now,
    );
  }

  DocumentPhoto photo(String id, String docId, String path) =>
      DocumentPhoto(
        id: id,
        documentId: docId,
        path: path,
        label: '正面',
        createdAt: DateTime.now(),
      );

  Future<String> storedPath(String photoId) async {
    final db = await DatabaseService.instance.database;
    final rows = await db.query(
      'photos',
      columns: ['path'],
      where: 'id = ?',
      whereArgs: [photoId],
    );
    return rows.first['path'] as String;
  }

  test('旧绝对路径：文件在当前沙盒找得到，读时自动写回相对路径', () async {
    final service = DatabaseService.instance;
    await service.insertDocument(doc('d1'));
    // 文件实际在当前 photos 目录；库里记的是旧沙盒绝对路径。
    final realFile = File(p.join(photosDir.path, 'abc.jpg'));
    await realFile.writeAsBytes([1, 2, 3]);
    const legacyPath =
        '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/photos/abc.jpg';
    await service.insertPhoto(photo('p1', 'd1', legacyPath));

    // insertPhoto 已归一化入库：库里应是相对路径（第 8 条写入规则）。
    expect(await storedPath('p1'), 'abc.jpg');

    // 模拟旧库：直接把库里的路径改回旧绝对路径，再读。
    final db = await service.database;
    await db.update(
      'photos',
      {'path': legacyPath},
      where: 'id = ?',
      whereArgs: ['p1'],
    );

    final photos = await DocumentRepository.instance.getPhotos('d1');
    expect(photos, hasLength(1));
    // 内存里是解析后的当前沙盒绝对路径。
    expect(photos.first.path, realFile.path);
    // 库里已自动修正为相对路径。
    expect(await storedPath('p1'), 'abc.jpg');
  });

  test('旧绝对路径：文件确实不存在时不崩溃、不改库', () async {
    final service = DatabaseService.instance;
    await service.insertDocument(doc('d1'));
    const legacyPath =
        '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/photos/gone.jpg';
    final db = await service.database;
    await db.insert('photos', {
      'id': 'p1',
      'document_id': 'd1',
      'path': legacyPath,
      'label': '正面',
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });

    final photos = await DocumentRepository.instance.getPhotos('d1');
    expect(photos, hasLength(1));
    // 解析后指向当前沙盒下的同名路径（文件不存在，显示缺失占位）。
    expect(photos.first.path, p.join(photosDir.path, 'gone.jpg'));
    // 库里原样保留，不改。
    expect(await storedPath('p1'), legacyPath);
  });

  test('相对路径记录：读时解析为当前沙盒路径，库里不动', () async {
    final service = DatabaseService.instance;
    await service.insertDocument(doc('d1'));
    final realFile = File(p.join(photosDir.path, 'rel.jpg'));
    await realFile.writeAsBytes([1, 2, 3]);
    await service.insertPhoto(photo('p1', 'd1', 'rel.jpg'));

    final photos = await DocumentRepository.instance.getPhotos('d1');
    expect(photos.first.path, realFile.path);
    expect(await storedPath('p1'), 'rel.jpg');
  });
}
