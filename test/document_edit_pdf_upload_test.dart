import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/document_edit_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/services/photo_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

/// 第 11 条：所有证件类型都可以上传 PDF。
///
/// - 非保险类型（身份证/银行卡等）的编辑页“添加”弹层里出现
///   “上传 PDF”入口；保险仍显示“上传 PDF 保单”。
/// - 入口副标题只写“每页转为图片识别”，不写页数上限：
///   照片数量不设上限，PDF 全部页都导入。
/// - 已有 2 张照片的身份证再点 PDF 入口，不再提示上限。
///
/// 与 home_screen_test.dart 同样的原因用 LiveTestWidgetsFlutterBinding
/// （真实时间）：widget 测试默认的 FakeAsync 区里真实数据库的
/// 第二次查询会死锁。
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
  const uuid = Uuid();
  late DocumentRecord bankCardDoc;
  late DocumentRecord insuranceDoc;
  late DocumentRecord fullIdCardDoc;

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
    final tempDir = Directory.systemTemp.createTempSync();
    DatabaseService.debugDatabasePath = p.join(
      tempDir.path,
      'id_wallet_pdf_upload_test.db',
    );
    // 照片解析走沙盒 photos 目录：测试里用临时目录覆盖，避免
    // path_provider 在测试环境没有原生实现。
    PhotoService.photosDirOverride =
        Directory(p.join(tempDir.path, 'photos'))
          ..createSync(recursive: true);
    mockChannels();
    final primary = await repo.ensurePrimaryMember();
    bankCardDoc = await repo.create(
      typeId: 'bank_card',
      label: '银行卡',
      memberId: primary.id,
    );
    insuranceDoc = await repo.create(
      typeId: 'insurance',
      label: '保险',
      memberId: primary.id,
    );
    // 已有 2 张照片的身份证：不限量用例的种子（文件本身不存在，
    // PhotoImage 会显示缺失占位，不影响张数显示）。
    fullIdCardDoc = await repo.create(
      typeId: 'id_card',
      label: '身份证',
      memberId: primary.id,
    );
    for (final label in ['正面', '反面']) {
      await repo.addStagedPhoto(DocumentPhoto(
        id: uuid.v4(),
        documentId: fullIdCardDoc.id,
        path: 'fake-$label.jpg',
        label: label,
        createdAt: DateTime.now(),
      ));
    }
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, null);
  });

  /// 打开编辑页并点“添加”，停在底部弹层。
  Future<void> openAddPhotoSheet(
    WidgetTester tester, {
    DocumentRecord? doc,
  }) async {
    await tester.pumpWidget(
      MaterialApp(home: DocumentEditScreen(doc: doc)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
  }

  testWidgets('新建身份证：弹层出现“上传 PDF”，副标题不再写页数上限',
      (tester) async {
    await openAddPhotoSheet(tester);
    expect(find.text('上传 PDF'), findsOneWidget);
    expect(find.text('每页转为图片识别'), findsOneWidget);
    expect(find.text('上传 PDF 保单'), findsNothing);
  });

  testWidgets('银行卡编辑页：出现“上传 PDF”，副标题不再写页数上限',
      (tester) async {
    await openAddPhotoSheet(tester, doc: bankCardDoc);
    expect(find.text('上传 PDF'), findsOneWidget);
    expect(find.text('每页转为图片识别'), findsOneWidget);
    expect(find.text('上传 PDF 保单'), findsNothing);
  });

  testWidgets('保险编辑页：仍显示“上传 PDF 保单”，副标题不再写页数上限',
      (tester) async {
    await openAddPhotoSheet(tester, doc: insuranceDoc);
    expect(find.text('上传 PDF 保单'), findsOneWidget);
    expect(find.text('每页转为图片识别'), findsOneWidget);
  });

  testWidgets('身份证已有 2 张照片：不再提示上限，只显示已添加张数',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: DocumentEditScreen(doc: fullIdCardDoc)),
    );
    await tester.pumpAndSettle();
    expect(find.text('已添加 2 张'), findsOneWidget);
    expect(find.text('该类型最多添加 2 张照片'), findsNothing);
    await openAddPhotoSheet(tester, doc: fullIdCardDoc);
    expect(find.text('上传 PDF'), findsOneWidget);
    expect(find.textContaining('本次最多'), findsNothing);
  });
}
