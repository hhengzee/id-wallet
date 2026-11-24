import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 成员功能（仓库层）：首位成员自动为主成员、空库时
/// ensurePrimaryMember 创建“我”、新建证件默认归属主成员。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 测试环境默认平台是 Android，通知插件 initialize 会因缺 Android
  // 配置直接抛错；本 app 只上 iOS，把平台覆写为 iOS 走 Darwin 分支，
  // 并注册 iOS 的通知平台实现（测试里不跑 app 的插件注册）。
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  IOSFlutterLocalNotificationsPlugin.registerWith();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});

  // 通知插件在测试里没有原生实现：两个通道一律返回空，
  // 让 repo.create() 走完排期分支而不抛 MissingPluginException。
  // 注意通知通道名是 dexterous.com/flutter/local_notifications。
  const notificationsChannel =
      MethodChannel('dexterous.com/flutter/local_notifications');
  const timezoneChannel = MethodChannel('flutter_timezone');

  late String dbPath;

  setUp(() {
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_member_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          notificationsChannel,
          (call) async => null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, (call) async {
      if (call.method == 'getLocalTimezone') return 'UTC';
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, null);
    final service = DatabaseService.instance;
    final db = await service.database;
    await db.close();
    service.debugReset();
    DatabaseService.debugDatabasePath = null;
    final file = File(dbPath);
    if (await file.exists()) await file.delete();
  });

  final repo = DocumentRepository.instance;

  test('createMember：第一位自动为主成员，第二位不是', () async {
    final first = await repo.createMember('妈妈');
    expect(first.isPrimary, isTrue);

    final second = await repo.createMember('宝宝');
    expect(second.isPrimary, isFalse);

    final members = await repo.getMembers();
    expect(members.map((m) => m.name).toList(), ['妈妈', '宝宝']);
    expect((await repo.getPrimaryMember())?.id, first.id);
  });

  test('ensurePrimaryMember：空库时创建“我”并作为主成员', () async {
    final primary = await repo.ensurePrimaryMember();
    expect(primary.name, '我');
    expect(primary.isPrimary, isTrue);
    expect((await repo.getPrimaryMember())?.id, primary.id);

    // 再调一次不重复建。
    final again = await repo.ensurePrimaryMember();
    expect(again.id, primary.id);
    expect((await repo.getMembers()).length, 1);
  });

  test('create 不指定 memberId 时默认归属主成员', () async {
    final primary = await repo.ensurePrimaryMember();
    final doc = await repo.create(
      typeId: 'id_card',
      label: '我的身份证',
    );
    expect(doc.memberId, primary.id);
  });

  test('create 指定 memberId 时归属该成员', () async {
    await repo.ensurePrimaryMember();
    final other = await repo.createMember('宝宝');
    final doc = await repo.create(
      typeId: 'id_card',
      label: '宝宝的身份证',
      memberId: other.id,
    );
    expect(doc.memberId, other.id);
  });

  group('primaryMemberRealName（第 6 条）', () {
    test('主成员名字是“我”时，取其已存身份证上的姓名', () async {
      final primary = await repo.ensurePrimaryMember();
      await repo.create(
        typeId: 'id_card',
        label: '身份证',
        fields: const {'name': '张三'},
        memberId: primary.id,
      );
      expect(await repo.primaryMemberRealName(), '张三');
    });

    test('主成员名字是“我”且没有身份证时返回 null（不填“我”）', () async {
      await repo.ensurePrimaryMember();
      expect(await repo.primaryMemberRealName(), isNull);
    });

    test('主成员已有真实名字时直接用它', () async {
      await repo.createMember('李四');
      expect(await repo.primaryMemberRealName(), '李四');
    });

    test('没有成员时返回 null', () async {
      expect(await repo.primaryMemberRealName(), isNull);
    });
  });
}
