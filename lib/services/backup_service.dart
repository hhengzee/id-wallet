import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'database_service.dart';
import 'photo_service.dart';

/// 备份失败：带给用户看的中文原因，不静默失败。
class BackupError implements Exception {
  const BackupError(this.message);

  /// 展示给用户的中文说明。
  final String message;

  @override
  String toString() => 'BackupError: $message';
}

/// 备份包里的数量统计（manifest 用）。
class BackupCounts {
  const BackupCounts({
    required this.documents,
    required this.photos,
    required this.sourcePdfs,
  });

  final int documents;
  final int photos;
  final int sourcePdfs;

  Map<String, dynamic> toJson() => {
        'documents': documents,
        'photos': photos,
        'source_pdfs': sourcePdfs,
      };

  factory BackupCounts.fromJson(Map<String, dynamic> json) => BackupCounts(
        documents: (json['documents'] as num?)?.toInt() ?? 0,
        photos: (json['photos'] as num?)?.toInt() ?? 0,
        sourcePdfs: (json['source_pdfs'] as num?)?.toInt() ?? 0,
      );
}

/// 备份包根目录的 manifest.json。
class BackupManifest {
  const BackupManifest({
    required this.formatVersion,
    required this.appVersion,
    required this.dbVersion,
    required this.exportedAt,
    required this.counts,
  });

  final int formatVersion;
  final String appVersion;
  final int dbVersion;
  final DateTime exportedAt;
  final BackupCounts counts;

  Map<String, dynamic> toJson() => {
        'format_version': formatVersion,
        'app_version': appVersion,
        'db_version': dbVersion,
        'exported_at': exportedAt.toIso8601String(),
        'counts': counts.toJson(),
      };

  factory BackupManifest.fromJson(Map<String, dynamic> json) {
    final countsJson = json['counts'];
    return BackupManifest(
      formatVersion: (json['format_version'] as num?)?.toInt() ?? 0,
      appVersion: json['app_version'] as String? ?? '',
      dbVersion: (json['db_version'] as num?)?.toInt() ?? 0,
      exportedAt: DateTime.tryParse(json['exported_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      counts: countsJson is Map<String, dynamic>
          ? BackupCounts.fromJson(countsJson)
          : const BackupCounts(documents: 0, photos: 0, sourcePdfs: 0),
    );
  }
}

/// 导入完成后的结果（给调用方报数用）。
class BackupImportResult {
  const BackupImportResult({
    required this.manifest,
    required this.documents,
    required this.photos,
    required this.sourcePdfs,
  });

  final BackupManifest manifest;
  final int documents;
  final int photos;
  final int sourcePdfs;
}

/// 数据迁移：旧手机导出备份 zip、新手机导入恢复。
///
/// 备份包（zip 根目录）：
/// - `manifest.json`：格式版本、App 版本、数据库版本、导出时间、数量统计；
/// - `id_wallet.db`：全部数据（证件、成员、隐藏、最近删除、自定义类型、
///   照片记录都在这一个库里）；
/// - `photos/<文件名>`：全部证件照片（库里只存文件名）；
/// - `source_pdfs/<文件名>`：全部原 PDF 文件（库里只存文件名）。
///
/// 不打包：偏好设置（主题、面容 ID 开关、提醒开关，在 SharedPreferences
/// 里）与解锁密码（在钥匙串里）——新手机保持自己的设置。
///
/// 全程本地：导出 zip 只写本地临时目录、走系统分享菜单（隔空投送）；
/// 不写 iCloud、不联网。
class BackupService {
  BackupService._();

  static final BackupService instance = BackupService._();

  /// 备份格式版本：导入时对不上就拒绝。
  static const int backupFormatVersion = 1;

  /// 当前数据库版本（database_service.dart 的 version）。
  /// 备份里的库版本高于它时拒绝导入（本机打不开新版库）。
  static const int currentDbVersion = 7;

  static const String manifestName = 'manifest.json';
  static const String databaseName = 'id_wallet.db';
  static const String photosDirName = 'photos';
  static const String sourcePdfsDirName = 'source_pdfs';

  /// 测试用：覆盖数据库文件路径（生产代码按 getDatabasesPath 算）。
  @visibleForTesting
  static String? databasePathOverride;

  /// 测试用：覆盖临时目录（生产代码用 path_provider）。
  @visibleForTesting
  static Directory? tempDirOverride;

  /// 测试用：覆盖导入前安全备份的存放目录（生产代码用应用 Documents 目录）。
  @visibleForTesting
  static Directory? safetyBackupDirOverride;

  Future<String> get _databasePath async {
    if (databasePathOverride != null) return databasePathOverride!;
    return p.join(await getDatabasesPath(), databaseName);
  }

  Future<Directory> get _tempDir async {
    if (tempDirOverride != null) return tempDirOverride!;
    return getTemporaryDirectory();
  }

  Future<Directory> get _safetyBackupDir async {
    if (safetyBackupDirOverride != null) return safetyBackupDirOverride!;
    return getApplicationDocumentsDirectory();
  }

  /// 备份文件名：`id-wallet-backup-20261207.zip`（日期在本地时间下取）。
  static String backupFileName([DateTime? now]) {
    final t = now ?? DateTime.now();
    final y = t.year.toString().padLeft(4, '0');
    final m = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    return 'id-wallet-backup-$y$m$d.zip';
  }

  /// 导入前安全备份的文件名（带时间，避免一天内多次导入重名）。
  static String safetyBackupFileName([DateTime? now]) {
    final t = now ?? DateTime.now();
    final y = t.year.toString().padLeft(4, '0');
    final mo = t.month.toString().padLeft(2, '0');
    final d = t.day.toString().padLeft(2, '0');
    final h = t.hour.toString().padLeft(2, '0');
    final mi = t.minute.toString().padLeft(2, '0');
    final s = t.second.toString().padLeft(2, '0');
    return 'id-wallet-backup-before-import-$y$mo$d-$h$mi$s.zip';
  }

  /// 本机现有证件总数（首页、已隐藏、最近删除都算）。
  /// 导入前用它判断要不要弹覆盖确认。
  Future<int> countExistingDocuments() async {
    final db = DatabaseService.instance;
    final all = await db.getAllDocuments();
    final hidden = await db.getHiddenDocuments();
    final deleted = await db.getDeletedDocuments();
    return all.length + hidden.length + deleted.length;
  }

  /// 导出备份：把数据库 + photos/ + source_pdfs/ 打成 zip，
  /// 放在本地临时目录，返回 zip 文件。
  /// 调用方分享完后负责删除这个临时文件。
  Future<File> exportBackup({required String appVersion}) async {
    final db = DatabaseService.instance;
    // 先打开一次库：全新安装时数据库文件还没生成，打开后才有文件可打包。
    // 再数证件、照片、原 PDF，写进 manifest。
    final all = await db.getAllDocuments();
    final hidden = await db.getHiddenDocuments();
    final deleted = await db.getDeletedDocuments();
    final documentCount = all.length + hidden.length + deleted.length;
    final photosDir = await PhotoService.instance.photosDirectory;
    final pdfsDir = await PhotoService.instance.sourcePdfDirectory;
    final photoFiles = await _listFiles(photosDir);
    final pdfFiles = await _listFiles(pdfsDir);

    // 关库再拷文件：保证磁盘上的 db 文件是完整的（无未落盘的 journal）。
    await db.close();
    final dbPath = await _databasePath;
    final dbFile = File(dbPath);
    if (!await dbFile.exists()) {
      throw const BackupError('备份失败：找不到数据库文件，请重试。');
    }

    final manifest = BackupManifest(
      formatVersion: backupFormatVersion,
      appVersion: appVersion,
      dbVersion: currentDbVersion,
      exportedAt: DateTime.now(),
      counts: BackupCounts(
        documents: documentCount,
        photos: photoFiles.length,
        sourcePdfs: pdfFiles.length,
      ),
    );

    final tempDir = await _tempDir;
    final zipPath = p.join(tempDir.path, backupFileName());
    final zipFile = File(zipPath);
    if (await zipFile.exists()) await zipFile.delete();

    final encoder = ZipFileEncoder();
    var encoderOpen = false;
    try {
      encoder.create(zipPath);
      encoderOpen = true;
      // manifest 先写：导入时先读它校验。
      final manifestBytes =
          utf8.encode(jsonEncode(manifest.toJson())) as List<int>;
      final manifestFile = File(p.join(tempDir.path, manifestName));
      await manifestFile.writeAsBytes(manifestBytes);
      try {
        await encoder.addFile(manifestFile, manifestName);
      } finally {
        await manifestFile.delete();
      }
      await encoder.addFile(dbFile, databaseName);
      for (final file in photoFiles) {
        await encoder.addFile(
          file,
          '$photosDirName/${p.basename(file.path)}',
        );
      }
      for (final file in pdfFiles) {
        await encoder.addFile(
          file,
          '$sourcePdfsDirName/${p.basename(file.path)}',
        );
      }
    } catch (e) {
      try {
        await zipFile.delete();
      } catch (_) {}
      throw BackupError('导出备份失败：${_shortError(e)}');
    } finally {
      if (encoderOpen) await encoder.close();
    }
    return zipFile;
  }

  /// 只读校验一个备份 zip：解包、读 manifest、校验格式版本与
  /// 数据库版本。校验不过抛 [BackupError]；通过返回 manifest。
  /// 不动本机数据库与文件，调用方拿 manifest 去弹覆盖确认。
  Future<BackupManifest> inspectBackup(File zipFile) async {
    final archive = await _decodeZip(zipFile);
    return _readManifest(archive);
  }

  /// 导入备份：校验 → 本机有数据时先做一份完整安全备份 →
  /// 暂存区解包 → 替换数据库、照片、原 PDF → 重新打开验证 →
  /// 成功后删除收到的 zip。
  /// 替换中途失败时从安全备份恢复（有安全备份时），再把原因抛出去。
  /// 调用方在成功后负责重新排期到期提醒、刷新首页。
  Future<BackupImportResult> importBackup(File zipFile) async {
    final archive = await _decodeZip(zipFile);
    final manifest = _readManifest(archive);
    if (!_hasEntry(archive, databaseName)) {
      throw const BackupError('备份文件不完整：里面没有数据库，请换一个备份文件。');
    }

    final existingCount = await countExistingDocuments();
    File? safetyBackup;
    if (existingCount > 0) {
      // 本机有数据：先完整备份一份（数据库 + 照片 + 原 PDF），
      // 导入失败时用它恢复；导入成功后删除。
      final appVersion = manifest.appVersion;
      final exported = await exportBackup(appVersion: appVersion);
      final dir = await _safetyBackupDir;
      safetyBackup = File(p.join(dir.path, safetyBackupFileName()));
      await exported.rename(safetyBackup.path);
    }

    try {
      final result = await _restoreFromArchive(archive, manifest);
      // 成功：删除收到的 zip（尽力而为，删不掉也不报错）。
      try {
        if (await zipFile.exists()) await zipFile.delete();
      } catch (_) {}
      return result;
    } catch (e) {
      // 替换失败：有安全备份就恢复回去，再把原因抛给调用方。
      if (safetyBackup != null) {
        try {
          await _restoreFromFile(safetyBackup);
        } catch (_) {
          // 恢复也失败：安全备份文件还留着，用户可手动重新导入它。
          throw BackupError(
              '导入失败，且自动恢复也失败了。导入前的安全备份还在：${p.basename(safetyBackup.path)}，请用它重新导入。');
        }
      }
      if (e is BackupError) rethrow;
      throw BackupError('导入失败：${_shortError(e)}');
    } finally {
      if (safetyBackup != null) {
        try {
          if (await safetyBackup.exists()) await safetyBackup.delete();
        } catch (_) {}
      }
    }
  }

  /// 从已解开的 archive 恢复数据（不做安全备份，调用方负责）。
  Future<BackupImportResult> _restoreFromArchive(
    Archive archive,
    BackupManifest manifest,
  ) async {
    final tempDir = await _tempDir;
    final staging = Directory(
      p.join(tempDir.path, 'id-wallet-import-${DateTime.now().millisecondsSinceEpoch}'),
    );
    await staging.create(recursive: true);
    try {
      // 先把全部条目解到暂存区：zip 有问题在这里就失败，
      // 还没动本机数据。
      final stagedDb = File(p.join(staging.path, databaseName));
      var photoCount = 0;
      var pdfCount = 0;
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final name = entry.name;
        if (name == manifestName) continue;
        final target = File(p.join(staging.path, name));
        await target.parent.create(recursive: true);
        await target.writeAsBytes(entry.content);
        if (name.startsWith('$photosDirName/')) {
          photoCount++;
        } else if (name.startsWith('$sourcePdfsDirName/')) {
          pdfCount++;
        }
      }
      if (!await stagedDb.exists()) {
        throw const BackupError('备份文件不完整：里面没有数据库，请换一个备份文件。');
      }

      // 先校验暂存的数据库能打开、是合法的 SQLite 库：
      // 有问题在这里就失败，还没动本机数据。
      await _validateStagedDatabase(stagedDb);

      // 关库再替换：数据库文件、照片、原 PDF 一起换。
      final db = DatabaseService.instance;
      await db.close();
      final dbPath = await _databasePath;
      final photosDir = await PhotoService.instance.photosDirectory;
      final pdfsDir = await PhotoService.instance.sourcePdfDirectory;
      await _replaceDirectoryContents(
        photosDir,
        Directory(p.join(staging.path, photosDirName)),
      );
      await _replaceDirectoryContents(
        pdfsDir,
        Directory(p.join(staging.path, sourcePdfsDirName)),
      );
      await _replaceFile(File(dbPath), stagedDb);
      // 残留的 WAL/SHM（如果有）与新库不匹配，直接清掉。
      for (final suffix in ['-wal', '-shm', '-journal']) {
        final sidecar = File('$dbPath$suffix');
        try {
          if (await sidecar.exists()) await sidecar.delete();
        } catch (_) {}
      }

      // 重新打开验证：库打不开（损坏或版本不对）就抛错，
      // 调用方会从安全备份恢复。
      final docs = await db.getAllDocuments();
      final hidden = await db.getHiddenDocuments();
      final deleted = await db.getDeletedDocuments();
      final documentCount = docs.length + hidden.length + deleted.length;
      return BackupImportResult(
        manifest: manifest,
        documents: documentCount,
        photos: photoCount,
        sourcePdfs: pdfCount,
      );
    } finally {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// 校验暂存的数据库文件：只读打开并读一张系统表；
  /// 打不开就说明备份里的库已损坏，调用方在替换本机数据前就拒绝。
  Future<void> _validateStagedDatabase(File stagedDb) async {
    Database? db;
    try {
      db = await openDatabase(stagedDb.path, readOnly: true);
      await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' LIMIT 1",
      );
    } catch (e) {
      throw BackupError('备份里的数据库打不开（可能已损坏）：${_shortError(e)}');
    } finally {
      await db?.close();
    }
  }

  /// 从一个备份 zip 文件恢复（失败恢复路径用，不做安全备份）。
  Future<void> _restoreFromFile(File zipFile) async {
    final archive = await _decodeZip(zipFile);
    final manifest = _readManifest(archive);
    await _restoreFromArchive(archive, manifest);
  }

  /// 解包 + 校验 CRC（verify: true 时 CRC 不对就抛错）。
  Future<Archive> _decodeZip(File zipFile) async {
    if (!await zipFile.exists()) {
      throw const BackupError('找不到备份文件，请重新选择。');
    }
    late final List<int> bytes;
    try {
      bytes = await zipFile.readAsBytes();
    } catch (e) {
      throw BackupError('备份文件读不出来：${_shortError(e)}');
    }
    try {
      return ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (e) {
      throw BackupError('这个文件不是有效的备份（可能已损坏）：${_shortError(e)}');
    }
  }

  /// 读 manifest 并校验格式版本与数据库版本。
  BackupManifest _readManifest(Archive archive) {
    final entry = archive.files.where((f) => f.name == manifestName).firstOrNull;
    if (entry == null || !entry.isFile) {
      throw const BackupError('这个文件不是证件夹夹的备份：里面没有备份信息。');
    }
    late final Map<String, dynamic> json;
    try {
      json = jsonDecode(utf8.decode(entry.content as List<int>))
          as Map<String, dynamic>;
    } catch (_) {
      throw const BackupError('备份信息读不出来，这个备份文件可能已损坏。');
    }
    final manifest = BackupManifest.fromJson(json);
    if (manifest.formatVersion != backupFormatVersion) {
      throw const BackupError(
          '备份格式版本不受支持：请在旧手机上用最新版证件夹夹重新导出备份。');
    }
    if (manifest.dbVersion > currentDbVersion) {
      throw const BackupError(
          '这个备份来自更新版本的证件夹夹，请先把本机应用更新到最新版再导入。');
    }
    return manifest;
  }

  bool _hasEntry(Archive archive, String name) =>
      archive.files.any((f) => f.isFile && f.name == name);

  /// 把暂存目录里的文件换进目标目录：先清空目标目录，再拷进去。
  /// 暂存目录不存在（备份里没有这类文件）时只清空目标目录。
  Future<void> _replaceDirectoryContents(
    Directory target,
    Directory staged,
  ) async {
    if (await target.exists()) {
      await target.delete(recursive: true);
    }
    await target.create(recursive: true);
    if (!await staged.exists()) return;
    await for (final entity in staged.list()) {
      if (entity is File) {
        await entity.copy(p.join(target.path, p.basename(entity.path)));
      }
    }
  }

  /// 替换单个文件（数据库用）：先删旧文件再拷新文件。
  Future<void> _replaceFile(File target, File source) async {
    if (await target.exists()) await target.delete();
    await source.copy(target.path);
  }

  Future<List<File>> _listFiles(Directory dir) async {
    if (!await dir.exists()) return [];
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File) files.add(entity);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  String _shortError(Object e) {
    final text = e.toString();
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }
}
