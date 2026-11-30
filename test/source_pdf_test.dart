import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/document_detail_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/services/notification_service.dart';
import 'package:id_wallet/services/pdf_render_service.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 原 PDF 保存（第 15 条，DB v7）：上传 PDF 时，除渲染成的图片外，
/// 另存一份原 PDF 文件到 source_pdfs/，记录里记相对文件名。
///
/// 合成的最小 PDF：文件内容只是 '%PDF-1.4' 占位字节（不解析），
/// 渲染走 fake 渲染器；绝不用用户的真实保单做测试数据。
class _FakePdfRenderer implements PdfRenderer {
  _FakePdfRenderer({required this.pages, required this.totalPages});

  final List<Uint8List> pages;
  final int totalPages;

  @override
  Future<({List<Uint8List> pages, int totalPages})> renderData(
    Uint8List data, {
    int? maxPages,
    double scale = 2.0,
  }) async {
    final take = maxPages == null
        ? pages.length
        : (pages.length < maxPages ? pages.length : maxPages);
    return (pages: pages.sublist(0, take), totalPages: totalPages);
  }
}

Uint8List _fakePageBytes(int r, int g, int b) {
  final image = img.Image(width: 8, height: 10);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return img.encodeJpg(image);
}

class _ErrorRenderer implements PdfRenderer {
  @override
  Future<({List<Uint8List> pages, int totalPages})> renderData(
    Uint8List data, {
    int? maxPages,
    double scale = 2.0,
  }) async =>
      throw Exception('render boom');
}

void main() {
  // 与 document_edit_pdf_upload_test.dart 同样的原因用
  // LiveTestWidgetsFlutterBinding（真实时间）：widget 测试默认的
  // FakeAsync 区里真实数据库的第二次查询会死锁。
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  IOSFlutterLocalNotificationsPlugin.registerWith();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});

  const notificationsChannel = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const timezoneChannel = MethodChannel('flutter_timezone');

  final repo = DocumentRepository.instance;
  final photos = PhotoService.instance;
  late Directory tempDir;
  late Directory sourcePdfDir;
  late Member primary;
  late File fakePdfFile;
  late Uint8List fakePdfBytes;

  void mockChannels() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, (call) async {
      if (call.method == 'getLocalTimezone') return 'UTC';
      return null;
    });
  }

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tempDir = Directory.systemTemp.createTempSync('id_wallet_source_pdf');
    DatabaseService.debugDatabasePath =
        p.join(tempDir.path, 'id_wallet_source_pdf_test.db');
    PhotoService.photosDirOverride =
        Directory(p.join(tempDir.path, 'photos'))
          ..createSync(recursive: true);
    sourcePdfDir = Directory(p.join(tempDir.path, 'source_pdfs'))
      ..createSync(recursive: true);
    PhotoService.sourcePdfDirOverride = sourcePdfDir;
    mockChannels();
    primary = await repo.ensurePrimaryMember();
    // 通知初始化只认 iOS 配置：先在 iOS 覆盖下跑一次成功，
    // NotificationService 的 _initialized 幂等标志会让后续调用
    // 直接返回，不再碰平台——测试体里建证件/删证件就不再抛错
    // （与 home_screen_test / card_management_test 同一做法）。
    await NotificationService.instance.initialize();
    // 合成的最小 PDF：'%PDF-1.4' + 一段固定字节（只验原样保存，不解析）。
    fakePdfBytes = Uint8List.fromList([
      0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34, // '%PDF-1.4'
      0x0A, 0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A,
    ]);
    fakePdfFile = File(p.join(tempDir.path, 'fake.pdf'))
      ..writeAsBytesSync(fakePdfBytes);
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, null);
    PhotoService.photosDirOverride = null;
    PhotoService.sourcePdfDirOverride = null;
    photos.pdfRenderService.renderer = PdfxPdfRenderer();
    final db = await DatabaseService.instance.database;
    await db.close();
    DatabaseService.instance.debugReset();
    DatabaseService.debugDatabasePath = null;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  tearDown(() {
    photos.pdfRenderService.renderer = PdfxPdfRenderer();
  });

  group('importPdfPages 存原 PDF（第 15 条）', () {
    test('导入后原 PDF 文件存在、字节与原文件一致、记录里是相对文件名',
        () async {
      photos.pdfRenderService.renderer = _FakePdfRenderer(
        pages: [_fakePageBytes(255, 0, 0), _fakePageBytes(0, 255, 0)],
        totalPages: 2,
      );
      final result = await photos.importPdfPages(
        fakePdfFile.path,
        'doc-1',
        0,
      );
      // 渲染图照常生成。
      expect(result.photos, hasLength(2));
      expect(result.totalPages, 2);
      for (final photo in result.photos) {
        expect(await File(photo.path).exists(), isTrue);
      }
      // 原 PDF 存了一份：相对文件名、无路径分隔符。
      final stored = result.sourcePdf;
      expect(stored, isNotNull);
      expect(stored, isNot(contains('/')));
      expect(stored, endsWith('.pdf'));
      final savedFile = File(p.join(sourcePdfDir.path, stored!));
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.readAsBytes(), fakePdfBytes);
      // 经解析路径能找到同一份文件。
      expect(
        await photos.resolveSourcePdfPath(stored),
        savedFile.path,
      );
    });

    test('渲染失败时不存原 PDF、不留孤儿文件', () async {
      photos.pdfRenderService.renderer = _ErrorRenderer();
      // 前面的测试已在目录里存过原 PDF：只断言本次失败没有新增文件，
      // 不断言目录为空。
      final before = sourcePdfDir.listSync().length;
      await expectLater(
        () => photos.importPdfPages(
          fakePdfFile.path,
          'doc-1',
          0,
        ),
        throwsA(isA<PhotoAddFailure>()),
      );
      expect(sourcePdfDir.listSync().length, before);
    });
  });

  group('原 PDF 随证件删除 / 恢复（第 15 条）', () {
    late DocumentRecord docWithPdf;
    late String storedName;

    setUp(() async {
      storedName = await photos.savePdfBytesToSandbox(fakePdfBytes);
      docWithPdf = await repo.create(
        typeId: 'insurance',
        label: '保险',
        memberId: primary.id,
        sourcePdfPath: storedName,
      );
    });

    test('软删除保留原 PDF，恢复后仍在，彻底删除时一并删掉', () async {
      final pdfPath = p.join(sourcePdfDir.path, storedName);
      expect(await File(pdfPath).exists(), isTrue);

      await repo.delete(docWithPdf);
      expect(await File(pdfPath).exists(), isTrue);
      expect(
        (await repo.getRecentlyDeleted()).map((d) => d.id),
        contains(docWithPdf.id),
      );

      await repo.restoreDocument(docWithPdf);
      expect(await File(pdfPath).exists(), isTrue);
      expect(
        (await DatabaseService.instance.getDocument(docWithPdf.id))
            ?.sourcePdfPath,
        storedName,
      );

      await repo.permanentlyDelete(docWithPdf);
      expect(await File(pdfPath).exists(), isFalse);
      expect(
        await DatabaseService.instance.getDocument(docWithPdf.id),
        isNull,
      );
    });

    test('清空数据时删掉全部原 PDF', () async {
      final other = await photos.savePdfBytesToSandbox(fakePdfBytes);
      final otherPath = p.join(sourcePdfDir.path, other);
      expect(await File(otherPath).exists(), isTrue);
      expect(sourcePdfDir.listSync().length, greaterThanOrEqualTo(2));
      await repo.deleteAllData();
      expect(sourcePdfDir.existsSync(), isFalse);
      // 恢复测试隔离：重建主成员（后续测试若需要）。
      await repo.ensurePrimaryMember();
    });
  });

  group('详情页原 PDF 入口（第 15 条）', () {
    /// 反复 pump 直到 [finder] 出现（DB 异步操作不调度帧，
    /// pumpAndSettle 可能在其完成前返回；与 card_management_test
    /// 的 pumpUntilFound 同一做法）。
    Future<void> pumpUntilFound(
      WidgetTester tester,
      Finder finder, {
      Duration timeout = const Duration(seconds: 5),
    }) async {
      final end = DateTime.now().add(timeout);
      while (finder.evaluate().isEmpty) {
        if (DateTime.now().isAfter(end)) break;
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('有原 PDF 的证件显示“原 PDF 文件”入口', (tester) async {
      final doc = await repo.create(
        typeId: 'insurance',
        label: '保险',
        memberId: primary.id,
        sourcePdfPath: 'some.pdf',
      );
      await tester.pumpWidget(
        MaterialApp(home: DocumentDetailScreen(doc: doc)),
      );
      // 等页面加载完（出现“证件上传”区）再断言入口。
      await pumpUntilFound(tester, find.text('证件上传'));
      // 原 PDF 入口在列表最底部：滚到可见再断言（ListView 懒加载，
      // 不滚到底它不会被构建出来）。
      await tester.scrollUntilVisible(find.text('原 PDF 文件'), 200);
      expect(find.text('原 PDF 文件'), findsOneWidget);
    });

    testWidgets('无原 PDF 的旧记录不显示入口', (tester) async {
      final doc = await repo.create(
        typeId: 'insurance',
        label: '保险',
        memberId: primary.id,
      );
      await tester.pumpWidget(
        MaterialApp(home: DocumentDetailScreen(doc: doc)),
      );
      // 等页面加载完（出现“证件上传”区）、滚到底部再断言入口不存在
      // （列表最底部不滚到不会被构建，findsNothing 才是实测）。
      await pumpUntilFound(tester, find.text('证件上传'));
      await tester.drag(find.byType(ListView), const Offset(0, -1000));
      await tester.pumpAndSettle();
      expect(find.text('原 PDF 文件'), findsNothing);
    });
  });
}
