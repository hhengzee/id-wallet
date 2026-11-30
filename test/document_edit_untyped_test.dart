import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/document_detail_screen.dart';
import 'package:id_wallet/screens/document_edit_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/services/notification_service.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/parser_registry.dart';
import 'package:id_wallet/services/ocr/type_detector.dart';
import 'package:id_wallet/services/pdf_render_service.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:id_wallet/widgets/apple_design.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 添加证件时类型可空、照片数量不限：
///
/// - 新建添加页初始不选类型（下拉显示“请选择证件类型”），不默认成
///   列表第一项；识别不出类型时保持不选（不再默认回落到身份证）。
/// - 无类型证件能保存（typeId 存空串），详情页与卡片中性展示
///   （卡片标题“其他”，不崩、不悄悄变回身份证）。
/// - PDF 多页全部导入、不截断；界面上“证件照片/添加照片”旧文案消失，
///   “证件上传”与“添加”字号一致。
///
/// 用 LiveTestWidgetsFlutterBinding（真实时间），与
/// document_edit_pdf_upload_test.dart 同样的原因：真实数据库的
/// 第二次查询在 FakeAsync 区里会死锁。
void main() {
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
  late Directory tempDir;
  late File fakePdfFile;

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
    tempDir = Directory.systemTemp.createTempSync('id_wallet_untyped');
    DatabaseService.debugDatabasePath = p.join(
      tempDir.path,
      'id_wallet_untyped_test.db',
    );
    // 照片解析走沙盒 photos 目录：测试里用临时目录覆盖，避免
    // path_provider 在测试环境没有原生实现。
    PhotoService.photosDirOverride =
        Directory(p.join(tempDir.path, 'photos'))
          ..createSync(recursive: true);
    // 原 PDF 也一样：importPdfPages 会把原 PDF 存进 source_pdfs/，
    // 同样用临时目录覆盖。
    PhotoService.sourcePdfDirOverride =
        Directory(p.join(tempDir.path, 'source_pdfs'))
          ..createSync(recursive: true);
    mockChannels();
    await repo.ensurePrimaryMember();
    // 通知初始化只认 iOS 配置：先在 iOS 覆盖下跑一次成功，
    // NotificationService 的 _initialized 幂等标志会让后续调用
    // 直接返回，不再碰平台——测试体里建证件就不再抛错
    // （与 home_screen_test / card_management_test 同一做法）。
    await NotificationService.instance.initialize();
    fakePdfFile = File(p.join(tempDir.path, 'fake.pdf'))
      ..writeAsBytesSync(Uint8List.fromList(
          [0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34]));
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, null);
    PhotoService.photosDirOverride = null;
    PhotoService.sourcePdfDirOverride = null;
    PhotoService.instance.pdfRenderService.renderer = PdfxPdfRenderer();
  });

  tearDown(() {
    PhotoService.instance.pdfRenderService.renderer = PdfxPdfRenderer();
  });

  testWidgets('新建添加页：类型初始为空，证件上传区文案与字号对齐',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: DocumentEditScreen()),
    );
    await tester.pumpAndSettle();
    // 类型没选：下拉显示提示，不默认成第一项。
    expect(find.text('请选择证件类型'), findsOneWidget);
    // 旧文案消失、新文案出现。
    expect(find.text('证件上传'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
    expect(find.text('证件照片'), findsNothing);
    expect(find.text('添加照片'), findsNothing);
    expect(find.text('已添加 0 张'), findsOneWidget);
    // “证件上传”与“添加”字号一致（都等于共用的字号常量）。
    final title = tester.widget<Text>(find.text('证件上传'));
    final addLabel = tester.widget<Text>(find.text('添加'));
    expect(title.style?.fontSize, kPhotoSectionFontSize);
    expect(addLabel.style?.fontSize, kPhotoSectionFontSize);
  });

  testWidgets('无类型证件能保存：类型存空串，不默认成身份证', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: DocumentEditScreen()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final untyped =
        (await repo.getAll()).where((d) => d.typeId == '').toList();
    expect(untyped, hasLength(1));
    expect(untyped.single.label, '证件');
  });

  test('识别不到类型：检测返回 null，空类型走通用解析、不出身份证字段', () {
    // 认不出类型的文本：检测不到任何类型。
    expect(detectDocumentType(['hello world', 'just some text']), isNull);
    // 空类型解析走通用解析器：只出通用字段，绝不出身份证号等字段。
    final parsed = parseOcr('', [
      const OcrLine(text: '张三', confidence: 0.9),
      const OcrLine(text: '123456789', confidence: 0.9),
      const OcrLine(text: '2026年1月1日', confidence: 0.9),
    ]);
    expect(parsed.typeKey, 'custom');
    final keys = parsed.fields.map((f) => f.key).toSet();
    expect(keys, isNot(contains('id_number')));
    expect(keys, isNot(contains('card_number')));
    expect(keys.difference({'name', 'number', 'date'}), isEmpty);
  });

  test('12 页 PDF 全部导入、不截断', () async {
    PhotoService.instance.pdfRenderService.renderer = _FakePdfRenderer(
      pages: List.generate(12, (i) => _fakePageBytes(i * 20, 0, 0)),
      totalPages: 12,
    );
    final result = await PhotoService.instance.importPdfPages(
      fakePdfFile.path,
      'doc-1',
      0,
    );
    expect(result.photos, hasLength(12));
    expect(result.totalPages, 12);
    expect(result.photos.first.label, '第 1 页');
    expect(result.photos.last.label, '第 12 页');
  });

  testWidgets('详情页：无类型证件中性展示，不崩、不显示上限', (tester) async {
    final primary = await repo.ensurePrimaryMember();
    final doc = await repo.create(
      typeId: '',
      label: '证件',
      memberId: primary.id,
    );
    await tester.pumpWidget(
      MaterialApp(home: DocumentDetailScreen(doc: doc)),
    );
    await tester.pumpAndSettle();
    // 卡片标题与顶部栏都是中性兜底“其他”（两处）。
    expect(find.text('其他'), findsWidgets);
    expect(find.text('证件上传'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
    expect(find.text('已添加 0 张'), findsOneWidget);
    expect(find.text('证件照片'), findsNothing);
    expect(find.text('添加照片'), findsNothing);
    expect(find.textContaining('最多'), findsNothing);
    // “证件上传”与“添加”字号一致。
    final title = tester.widget<Text>(find.text('证件上传'));
    final addLabel = tester.widget<Text>(find.text('添加'));
    expect(title.style?.fontSize, kPhotoSectionFontSize);
    expect(addLabel.style?.fontSize, kPhotoSectionFontSize);
  });
}

/// 生成一张 8x10 的纯色 JPEG（测试用假页面）。
Uint8List _fakePageBytes(int r, int g, int b) {
  final image = img.Image(width: 8, height: 10);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return img.encodeJpg(image);
}

/// 不依赖真实 PDF 文件与平台通道的假渲染器。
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
