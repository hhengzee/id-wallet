import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/backup_service.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 数据迁移往返测试：用两套临时目录模拟旧手机（source）与新手机（target），
/// 全部用假数据（假证件名、假号码、假照片/PDF 字节）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempRoot;
  late _Phone source;
  late _Phone target;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('backup_test_');
    source = _Phone(Directory(p.join(tempRoot.path, 'source'))
      ..createSync(recursive: true));
    target = _Phone(Directory(p.join(tempRoot.path, 'target'))
      ..createSync(recursive: true));
    await usePhone(source);
    await seedSource(source);
  });

  tearDown(() async {
    await DatabaseService.instance.close();
    DatabaseService.instance.debugReset();
    DatabaseService.debugDatabasePath = null;
    BackupService.databasePathOverride = null;
    BackupService.tempDirOverride = null;
    BackupService.safetyBackupDirOverride = null;
    PhotoService.photosDirOverride = null;
    PhotoService.sourcePdfDirOverride = null;
    try {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    } catch (_) {}
  });

  test('导出文件名带日期', () {
    expect(
      BackupService.backupFileName(DateTime(2026, 12, 7)),
      'id-wallet-backup-20261207.zip',
    );
  });

  test('导出的 zip 里有数据库、照片、原 PDF 与 manifest', () async {
    final zipFile = await BackupService.instance.exportBackup(
      appVersion: _fakeAppVersion,
    );
    expect(
      p.basename(zipFile.path),
      matches(RegExp(r'^id-wallet-backup-\d{8}\.zip$')),
    );
    final archive =
        ZipDecoder().decodeBytes(await zipFile.readAsBytes(), verify: true);
    final names = {for (final f in archive.files) f.name};
    expect(names, contains('manifest.json'));
    expect(names, contains('id_wallet.db'));
    expect(names, contains('photos/test-photo.jpg'));
    expect(names, contains('source_pdfs/test-doc.pdf'));

    final manifestEntry =
        archive.files.firstWhere((f) => f.name == 'manifest.json');
    final manifest = BackupManifest.fromJson(
      jsonDecode(utf8.decode(manifestEntry.content)) as Map<String, dynamic>,
    );
    expect(manifest.formatVersion, BackupService.backupFormatVersion);
    expect(manifest.appVersion, _fakeAppVersion);
    expect(manifest.dbVersion, BackupService.currentDbVersion);
    expect(manifest.counts.documents, 1);
    expect(manifest.counts.photos, 1);
    expect(manifest.counts.sourcePdfs, 1);
  });

  test('导入后证件、照片、原 PDF 都恢复，收到的 zip 被删除', () async {
    final zipFile = await BackupService.instance.exportBackup(
      appVersion: _fakeAppVersion,
    );

    // 切到“新手机”：空库、空目录。
    await usePhone(target);
    expect(await BackupService.instance.countExistingDocuments(), 0);

    final result = await BackupService.instance.importBackup(zipFile);
    expect(result.documents, 1);
    expect(result.photos, 1);
    expect(result.sourcePdfs, 1);
    expect(result.manifest.counts.documents, 1);

    // 证件记录（含原 PDF 引用）都在。
    final doc = await DatabaseService.instance.getDocument('doc_test');
    expect(doc, isNotNull);
    expect(doc!.label, '测试证件');
    expect(doc.number, 'FAKE000001');
    expect(doc.fields['name'], '测试甲');
    expect(doc.sourcePdfPath, 'test-doc.pdf');

    // 照片与原 PDF 文件都在，字节与旧手机一致。
    final photoFile = File(p.join(target.photosDir.path, 'test-photo.jpg'));
    expect(await photoFile.exists(), isTrue);
    expect(await photoFile.readAsBytes(), _fakePhotoBytes);
    final pdfFile = File(p.join(target.pdfsDir.path, 'test-doc.pdf'));
    expect(await pdfFile.exists(), isTrue);
    expect(await pdfFile.readAsBytes(), _fakePdfBytes);

    // 收到的 zip 已删除。
    expect(await zipFile.exists(), isFalse);
  });

  test('manifest 版本不对时拒绝导入，目标数据不动', () async {
    // 手工拼一个格式版本 99 的备份 zip（数据库用旧手机的真库）。
    final goodZip = await BackupService.instance.exportBackup(
      appVersion: _fakeAppVersion,
    );
    final goodArchive =
        ZipDecoder().decodeBytes(await goodZip.readAsBytes(), verify: true);
    final badManifest = BackupManifest(
      formatVersion: 99,
      appVersion: _fakeAppVersion,
      dbVersion: BackupService.currentDbVersion,
      exportedAt: DateTime(2026, 12, 7),
      counts: const BackupCounts(documents: 1, photos: 1, sourcePdfs: 1),
    );
    final badArchive = Archive();
    for (final entry in goodArchive.files) {
      if (entry.name == 'manifest.json') continue;
      badArchive.addFile(entry);
    }
    final badManifestBytes = utf8.encode(jsonEncode(badManifest.toJson()));
    badArchive.addFile(ArchiveFile(
      'manifest.json',
      badManifestBytes.length,
      badManifestBytes,
    ));
    final badZip = File(p.join(source.tempDir.path, 'bad-version.zip'));
    await badZip.writeAsBytes(ZipEncoder().encode(badArchive));

    // 目标先有一张旧证件。
    await usePhone(target);
    await seedTarget(target);

    await expectLater(
      BackupService.instance.importBackup(badZip),
      throwsA(isA<BackupError>()),
    );
    // 目标的旧证件还在，坏 zip 没被删（只有成功才删）。
    final kept = await DatabaseService.instance.getDocument('doc_target');
    expect(kept, isNotNull);
    expect(kept!.label, '目标旧证件');
    expect(await DatabaseService.instance.getDocument('doc_test'), isNull);
    expect(await badZip.exists(), isTrue);
  });

  test('目标已有数据时先备份再覆盖；坏库导入失败后从安全备份恢复', () async {
    // 目标先有一张旧证件。
    await usePhone(target);
    await seedTarget(target);
    expect(await BackupService.instance.countExistingDocuments(), 1);

    // 拼一个坏库备份：manifest 合法，数据库是垃圾字节。
    final badArchive = Archive();
    final manifest = BackupManifest(
      formatVersion: BackupService.backupFormatVersion,
      appVersion: _fakeAppVersion,
      dbVersion: BackupService.currentDbVersion,
      exportedAt: DateTime(2026, 12, 7),
      counts: const BackupCounts(documents: 1, photos: 0, sourcePdfs: 0),
    );
    final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
    badArchive.addFile(
        ArchiveFile('manifest.json', manifestBytes.length, manifestBytes));
    final garbage = utf8.encode('this is not a sqlite database');
    badArchive.addFile(ArchiveFile('id_wallet.db', garbage.length, garbage));
    final badZip = File(p.join(target.tempDir.path, 'bad-db.zip'));
    await badZip.writeAsBytes(ZipEncoder().encode(badArchive));

    await expectLater(
      BackupService.instance.importBackup(badZip),
      throwsA(isA<BackupError>()),
    );
    // 失败后目标的旧证件恢复回来了（安全备份起了作用），
    // 坏库的证件没进来。
    final kept = await DatabaseService.instance.getDocument('doc_target');
    expect(kept, isNotNull);
    expect(kept!.label, '目标旧证件');
    expect(await DatabaseService.instance.getDocument('doc_test'), isNull);
  });

  test('目标已有数据时正常导入会覆盖旧证件', () async {
    final zipFile = await BackupService.instance.exportBackup(
      appVersion: _fakeAppVersion,
    );
    await usePhone(target);
    await seedTarget(target);

    final result = await BackupService.instance.importBackup(zipFile);
    expect(result.documents, 1);
    expect(await DatabaseService.instance.getDocument('doc_test'), isNotNull);
    expect(await DatabaseService.instance.getDocument('doc_target'), isNull);
  });
}

const _fakeAppVersion = '9.9.9-test';
final _fakePhotoBytes =
    Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5]);
final _fakePdfBytes = utf8.encode('%PDF-1.4 fake-pdf-bytes-for-test');

/// 把全部服务指向某一台“手机”的目录。
Future<void> usePhone(_Phone phone) async {
  await DatabaseService.instance.close();
  DatabaseService.instance.debugReset();
  DatabaseService.debugDatabasePath = phone.dbPath;
  BackupService.databasePathOverride = phone.dbPath;
  BackupService.tempDirOverride = phone.tempDir;
  BackupService.safetyBackupDirOverride = phone.safetyDir;
  PhotoService.photosDirOverride = phone.photosDir;
  PhotoService.sourcePdfDirOverride = phone.pdfsDir;
}

/// 旧手机种子数据：一张证件（假名、假号）+ 一张照片 + 一个原 PDF。
Future<void> seedSource(_Phone phone) async {
  final db = DatabaseService.instance;
  final now = DateTime(2026, 12, 7);
  await db.insertMember(Member(
    id: 'member_test',
    name: '测试成员',
    isPrimary: true,
    createdAt: now,
  ));
  await db.insertDocument(DocumentRecord(
    id: 'doc_test',
    typeId: 'id_card',
    label: '测试证件',
    number: 'FAKE000001',
    fields: {'name': '测试甲'},
    createdAt: now,
    updatedAt: now,
    sortOrder: 1,
    memberId: 'member_test',
    sourcePdfPath: 'test-doc.pdf',
  ));
  await db.insertPhoto(DocumentPhoto(
    id: 'photo_test',
    documentId: 'doc_test',
    path: 'test-photo.jpg',
    label: '正面',
    createdAt: now,
  ));
  await File(p.join(phone.photosDir.path, 'test-photo.jpg'))
      .writeAsBytes(_fakePhotoBytes);
  await File(p.join(phone.pdfsDir.path, 'test-doc.pdf'))
      .writeAsBytes(_fakePdfBytes);
}

/// 新手机原有数据：一张旧证件（无照片、无原 PDF）。
Future<void> seedTarget(_Phone phone) async {
  final db = DatabaseService.instance;
  final now = DateTime(2026, 12, 7);
  await db.insertMember(Member(
    id: 'member_target',
    name: '目标成员',
    isPrimary: true,
    createdAt: now,
  ));
  await db.insertDocument(DocumentRecord(
    id: 'doc_target',
    typeId: 'id_card',
    label: '目标旧证件',
    number: 'FAKE000002',
    createdAt: now,
    updatedAt: now,
    sortOrder: 1,
    memberId: 'member_target',
  ));
}

/// 一台“手机”的目录集合（数据库、照片、原 PDF、临时目录、安全备份目录）。
class _Phone {
  _Phone(this.root) {
    dbPath = p.join(root.path, 'id_wallet.db');
    photosDir = Directory(p.join(root.path, 'photos'))
      ..createSync(recursive: true);
    pdfsDir = Directory(p.join(root.path, 'source_pdfs'))
      ..createSync(recursive: true);
    tempDir = Directory(p.join(root.path, 'tmp'))
      ..createSync(recursive: true);
    safetyDir = Directory(p.join(root.path, 'docs'))
      ..createSync(recursive: true);
  }

  final Directory root;
  late final String dbPath;
  late final Directory photosDir;
  late final Directory pdfsDir;
  late final Directory tempDir;
  late final Directory safetyDir;
}
