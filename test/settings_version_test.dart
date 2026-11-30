import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/screens/settings_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 设置页最底部版本号：PackageInfo 动态读出的版本显示在全部
/// 设置项之下；读不到时不显示、不影响设置页加载。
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
  const packageInfoChannel = MethodChannel(
    'dev.fluttercommunity.plus/package_info',
  );

  late String dbPath;
  final repo = DocumentRepository.instance;
  final service = DatabaseService.instance;

  void mockChannels({bool packageInfo = true}) {    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, (call) async {
          if (call.method == 'getLocalTimezone') return 'UTC';
          return null;
        });
    // 设置页 _load 读 LockService.hasPin：安全存储里没有 PIN。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async => null);
    if (packageInfo) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(packageInfoChannel, (call) async {
            if (call.method == 'getAll') {
              return <String, dynamic>{
                'appName': '证件夹夹',
                'packageName': 'com.home.idwallet',
                'version': '1.0.27',
                'buildNumber': '27',
                'buildSignature': '',
              };
            }
            return null;
          });
    }
  }

  setUpAll(() {
    // 注意：这里不装 package_info mock——PackageInfo.fromPlatform()
    // 进程内只读一次并缓存，读失败的用例必须在读成功的用例之前跑。
    mockChannels(packageInfo: false);
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(packageInfoChannel, null);
  });

  setUp(() async {
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_settings_version_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    service.debugReset();
    await repo.ensurePrimaryMember();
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
  /// pumpAndSettle 可能在其完成前返回，断言会抢跑）。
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

  // 注意顺序：PackageInfo.fromPlatform() 进程内只读一次并缓存，
  // 读失败的用例必须在读成功的用例之前跑，否则缓存会让它也读到版本。
  testWidgets('读不到版本时设置页仍能打开、只不显示版本号', (tester) async {
    // package_info 通道未 mock：fromPlatform 抛错，_load 兜底后不显示。
    await pumpPage(tester, const SettingsScreen());
    await pumpUntilFound(tester, find.text('危险操作'));

    // “删除全部数据”在列表最底部一带：ListView 懒加载，滚到它出现。
    await tester.scrollUntilVisible(find.text('删除全部数据'), 200);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('settings-version')), findsNothing);
    expect(find.text('删除全部数据'), findsOneWidget);
  });

  testWidgets('设置页最底部显示版本号，位于全部设置项之后', (tester) async {
    mockChannels(packageInfo: true);
    await pumpPage(tester, const SettingsScreen());
    await pumpUntilFound(tester, find.text('危险操作'));

    // 版本号在列表最底部：ListView 懒加载，滚到它出现。
    final versionFinder = find.byKey(const ValueKey('settings-version'));
    await tester.scrollUntilVisible(versionFinder, 200);
    await tester.pumpAndSettle();

    expect(versionFinder, findsOneWidget);
    expect(find.text('版本号 v1.0.27（构建 27）'), findsOneWidget);
    // 在最后一组“危险操作”（删除全部数据）之下。
    final versionY = tester.getCenter(versionFinder).dy;
    final deleteY = tester.getCenter(find.text('删除全部数据')).dy;
    expect(versionY, greaterThan(deleteY));
  });
}
