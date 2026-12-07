import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/hidden_docs_screen.dart';
import 'package:id_wallet/screens/members_screen.dart';
import 'package:id_wallet/screens/recently_deleted_screen.dart';
import 'package:id_wallet/screens/settings_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 卡片管理（第 13、14 条 + 设置“卡片管理”分组）：
/// 设置页三项入口与张数；已隐藏页取消隐藏；最近删除页恢复与彻底删除；
/// 仓库级清理（过期自动彻底删除，含照片文件；恢复前照片保留）。
///
/// 用 LiveTestWidgetsFlutterBinding（真实时间），原因同
/// home_screen_test：FakeAsync 区里真实数据库的第二次查询会死锁。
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
  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  late String dbPath;
  final repo = DocumentRepository.instance;
  final service = DatabaseService.instance;

  void mockChannels() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, (call) async {
          if (call.method == 'getLocalTimezone') return 'UTC';
          return null;
        });
    // 设置页 _load 读 LockService.hasPin：安全存储里没有 PIN。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async => null);
  }

  setUpAll(() {
    mockChannels();
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  /// 每个测试用全新的临时库：主成员“我”一张身份证，
  /// 成员“宝宝”一张银行卡。
  late DocumentRecord idDoc;
  late DocumentRecord bankDoc;

  setUp(() async {
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_card_mgmt_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    service.debugReset();
    // 通知插件 initialize 只认 iOS 配置：只在种子期间临时覆写，
    // 建完立即复位——每个测试后的 invariant 检查要求该变量为 null，
    // 且 NotificationService 的 _initialized 幂等标志会让后续调用
    // 直接返回，不再碰平台（与 home_screen_test 同一做法）。
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final primary = await repo.ensurePrimaryMember();
    final baby = await repo.createMember('宝宝');
    idDoc = await repo.create(
      typeId: 'id_card',
      label: '我的身份证',
      memberId: primary.id,
    );
    bankDoc = await repo.create(
      typeId: 'bank_card',
      label: '宝宝的银行卡',
      memberId: baby.id,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  tearDown(() async {
    final db = await service.database;
    await db.close();
    service.debugReset();
    DatabaseService.debugDatabasePath = null;
    final file = File(dbPath);
    if (await file.exists()) await file.delete();
  });

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pumpAndSettle();
  }

  /// 反复 pump 直到 [finder] 出现（DB 异步操作不调度帧，
  /// pumpAndSettle 可能在其完成前返回，断言会抢跑；
  /// 也不把残留的 _load 留给 tearDown 关库后去跑）。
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

  testWidgets('设置页卡片管理：成员管理、已隐藏、最近删除三项与张数', (
    tester,
  ) async {
    await repo.setHidden(bankDoc, true);
    await repo.delete(idDoc);

    await pumpPage(tester, const SettingsScreen());
    await pumpUntilFound(tester, find.text('卡片管理'));

    // 卡片颜色一节（2026-11-25 新增）把卡片管理顶到了可视区下方：
    // ListView 懒加载，未滚到就还没建出三项入口，先滚到成员管理出现。
    await tester.scrollUntilVisible(find.text('成员管理'), 200);

    expect(find.text('卡片管理'), findsOneWidget);
    expect(find.text('成员管理'), findsOneWidget);
    expect(find.text('已隐藏'), findsOneWidget);
    expect(find.text('最近删除'), findsOneWidget);
    // 各一项：隐藏 1 张、最近删除 1 张。
    expect(find.text('1 张'), findsOneWidget);
    expect(find.text('1 张 · 30 天内可恢复'), findsOneWidget);

    // 点已隐藏进子页：列出被隐藏的银行卡。先滚到“已隐藏”本身可
    // 见再点（卡片颜色一节变三行后，只滚到“成员管理”时“已隐藏”
    // 还在可视区下方，点不到；scrollUntilVisible 按 200px 步进
    // 可能只露出上沿、中心仍在折叠线下，改用 ensureVisible）。
    // ensureVisible 只保证行与可视区相交，会把行顶到上沿、正好
    // 被顶部悬浮玻璃条盖住点不到（加“数据迁移”一组后复现）；
    // 再往下拖 150px 把行挪到条下方再点。
    await tester.ensureVisible(find.text('已隐藏'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已隐藏'));
    await pumpUntilFound(tester, find.text('取消隐藏'));
    expect(find.text('取消隐藏'), findsOneWidget);
    expect(find.text('宝宝的银行卡'), findsOneWidget);
  });

  testWidgets('已隐藏页：点取消隐藏恢复回首页', (tester) async {
    await repo.setHidden(bankDoc, true);

    await pumpPage(tester, const HiddenDocsScreen());
    await pumpUntilFound(tester, find.text('宝宝的银行卡'));

    expect(find.text('银行卡'), findsOneWidget);
    expect(find.text('宝宝的银行卡'), findsOneWidget);
    await tester.tap(find.text('取消隐藏'));
    await pumpUntilFound(tester, find.text('暂无已隐藏的卡片'));
    expect(find.text('暂无已隐藏的卡片'), findsOneWidget);
    expect(
      (await repo.getAll()).map((d) => d.id),
      containsAll([idDoc.id, bankDoc.id]),
    );
  });

  testWidgets('已隐藏页为空时显示空状态', (tester) async {
    await pumpPage(tester, const HiddenDocsScreen());
    await pumpUntilFound(tester, find.text('暂无已隐藏的卡片'));
    expect(find.text('暂无已隐藏的卡片'), findsOneWidget);
  });

  testWidgets('最近删除页：显示剩余天数，点恢复回首页', (tester) async {
    await repo.delete(idDoc);

    await pumpPage(tester, const RecentlyDeletedScreen());
    await pumpUntilFound(tester, find.text('我的身份证 · 剩余 30 天'));

    expect(find.text('身份证'), findsOneWidget);
    expect(find.text('我的身份证 · 剩余 30 天'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await pumpUntilFound(tester, find.text('最近删除为空'));
    expect(find.text('最近删除为空'), findsOneWidget);
    expect(
      (await repo.getAll()).map((d) => d.id),
      contains(idDoc.id),
    );
    expect(await repo.getRecentlyDeleted(), isEmpty);
  });

  testWidgets('最近删除页：点彻底删除弹确认，确认后销毁', (tester) async {
    await repo.delete(idDoc);

    await pumpPage(tester, const RecentlyDeletedScreen());
    await pumpUntilFound(tester, find.text('我的身份证 · 剩余 30 天'));

    await tester.tap(find.text('彻底删除'));
    await tester.pumpAndSettle();
    expect(find.text('彻底删除「身份证」？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '彻底删除'));
    await pumpUntilFound(tester, find.text('最近删除为空'));
    expect(find.text('最近删除为空'), findsOneWidget);
    expect(
      (await repo.getAll()).map((d) => d.id),
      isNot(contains(idDoc.id)),
    );
    expect(await repo.getRecentlyDeleted(), isEmpty);
  });

  testWidgets('最近删除页：彻底删除点取消则不删', (tester) async {
    await repo.delete(idDoc);

    await pumpPage(tester, const RecentlyDeletedScreen());
    await pumpUntilFound(tester, find.text('我的身份证 · 剩余 30 天'));

    await tester.tap(find.text('彻底删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('我的身份证 · 剩余 30 天'), findsOneWidget);
    expect(
      (await repo.getRecentlyDeleted()).map((d) => d.id),
      [idDoc.id],
    );
  });

  testWidgets('成员管理页：列出成员，可添加成员', (tester) async {
    await pumpPage(tester, const MembersScreen());
    await pumpUntilFound(tester, find.text('宝宝'));

    expect(find.text('我'), findsOneWidget);
    expect(find.text('宝宝'), findsOneWidget);
    expect(find.text('主成员'), findsOneWidget);
    await tester.tap(find.text('添加成员'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '妈妈');
    // enterText 后必须 pump 一帧，让 onChanged 把名字写进变量，
    // 否则紧接着点“添加”时名字还是空串，对话框会直接 return。
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await pumpUntilFound(tester, find.text('妈妈'));
    expect(find.text('妈妈'), findsOneWidget);
    expect((await repo.getMembers()).map((m) => m.name), [
      '我',
      '宝宝',
      '妈妈',
    ]);
  });

  test('软删除保留照片文件，恢复后仍在；清理只删过期', () async {
    final dir = Directory.systemTemp.createTempSync('id_wallet_trash');
    addTearDown(() => dir.deleteSync(recursive: true));
    final photoFile = File('${dir.path}/front.png')
      ..writeAsBytesSync([1, 2, 3]);
    final db = await service.database;
    await db.insert('photos', {
      'id': 'photo-keep',
      'document_id': idDoc.id,
      'path': photoFile.path,
      'label': '正面',
      'created_at': 1000,
    });

    // 软删除：记录进最近删除，照片文件还在。
    await repo.delete(idDoc);
    expect(await photoFile.exists(), isTrue);
    expect(
      (await repo.getRecentlyDeleted()).map((d) => d.id),
      [idDoc.id],
    );

    // 恢复：回首页，照片文件仍在。
    await repo.restoreDocument(idDoc);
    expect(await photoFile.exists(), isTrue);
    expect((await repo.getAll()).map((d) => d.id), contains(idDoc.id));
  });

  test('清理：超过 30 天的彻底删除（含照片文件），30 天内的保留', () async {
    final dir = Directory.systemTemp.createTempSync('id_wallet_purge');
    addTearDown(() => dir.deleteSync(recursive: true));
    final oldPhoto = File('${dir.path}/old.png')..writeAsBytesSync([1]);
    final db = await service.database;
    await db.insert('photos', {
      'id': 'photo-old',
      'document_id': idDoc.id,
      'path': oldPhoto.path,
      'label': '正面',
      'created_at': 1000,
    });
    final now = DateTime.now();
    await service.softDeleteDocument(
      idDoc.id,
      now.subtract(const Duration(days: 31)).millisecondsSinceEpoch,
    );
    await service.softDeleteDocument(
      bankDoc.id,
      now.subtract(const Duration(days: 29)).millisecondsSinceEpoch,
    );

    final purged = await repo.purgeExpiredDeleted();
    expect(purged, 1);
    // 过期的那张：库记录、照片记录、照片文件全没了。
    expect(await service.getDocument(idDoc.id), isNull);
    expect(await service.getPhotos(idDoc.id), isEmpty);
    expect(await oldPhoto.exists(), isFalse);
    // 29 天的那张还在最近删除里。
    expect(
      (await repo.getRecentlyDeleted()).map((d) => d.id),
      [bankDoc.id],
    );
  });
}
