import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/main.dart';
import 'package:id_wallet/screens/lock_screen.dart';
import 'package:id_wallet/screens/settings_screen.dart';
import 'package:id_wallet/services/card_color_theme_service.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/services/lock_service.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 面容 ID 开关（设置页“安全”分组，默认开启）：
/// - 开关写盘，重启后保持；
/// - 默认开启时进 app 要验证面容 ID；
/// - 关掉后进 app 直接进首页（冷启动与从后台返回都不再上锁）；
/// - 再打开后恢复验证。
///
/// 真实数据库用 LiveTestWidgetsFlutterBinding（见 home_screen_test 的
/// 说明：FakeAsync 区里真实数据库的第二次查询会死锁）。

class FakeLockAuth implements LockAuth {
  BiometricKind kind = BiometricKind.face;
  List<BiometricResult> results = [];
  int authenticateCalls = 0;
  bool pinOk = true;
  bool hasPinValue = true;

  @override
  Future<bool> get hasPin async => hasPinValue;

  @override
  Future<BiometricKind> get biometricKind async => kind;

  @override
  Future<BiometricResult> authenticateWithBiometrics() async {
    authenticateCalls++;
    if (results.isEmpty) return BiometricResult.failed;
    return results.removeAt(0);
  }

  @override
  Future<bool> verifyPin(String pin) async => pinOk;

  @override
  Future<void> setPin(String pin) async {}
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late String dbPath;
  final repo = DocumentRepository.instance;
  final settings = SettingsService.instance;

  const secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const notificationsChannel =
      MethodChannel('dexterous.com/flutter/local_notifications');
  const timezoneChannel = MethodChannel('flutter_timezone');

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_faceid_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    // secure storage：PIN 已设置（hasPin 为 true）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
      if (call.method == 'read') return 'fake-pin-hash';
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notificationsChannel, (call) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(timezoneChannel, (call) async {
      if (call.method == 'getLocalTimezone') return 'UTC';
      return null;
    });
    await repo.ensurePrimaryMember();
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CardColorThemeService.instance.notifier.value = CardColorTheme.colorlab;
  });

  group('SettingsService 面容 ID 开关持久化', () {
    test('默认开启：盘里没有值时 faceIdEnabled 为 true', () async {
      expect(await settings.faceIdEnabled, isTrue);
    });

    test('关掉写盘、再读为 false；再打开为 true', () async {
      await settings.setFaceIdEnabled(false);
      expect(await settings.faceIdEnabled, isFalse);
      await settings.setFaceIdEnabled(true);
      expect(await settings.faceIdEnabled, isTrue);
    });

    test('盘里预置 false（模拟重启）→ 读到 false', () async {
      SharedPreferences.setMockInitialValues({'face_id_enabled': false});
      expect(await settings.faceIdEnabled, isFalse);
    });
  });

  group('进 app 是否验证', () {
    Future<void> pumpApp(WidgetTester tester, FakeLockAuth fake) async {
      await tester.pumpWidget(IdWalletApp(lockAuth: fake));
      await tester.pumpAndSettle();
    }

    testWidgets('默认开启时进 app 要验证面容 ID', (tester) async {
      final fake = FakeLockAuth()..results = [BiometricResult.failed];
      await pumpApp(tester, fake);

      expect(fake.authenticateCalls, 1);
      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.text('解锁后才能查看卡片内容'), findsOneWidget);
    });

    testWidgets('关掉后进 app 直接进首页，不弹面容 ID', (tester) async {
      SharedPreferences.setMockInitialValues({'face_id_enabled': false});
      final fake = FakeLockAuth()..results = [BiometricResult.failed];
      await pumpApp(tester, fake);

      expect(fake.authenticateCalls, 0);
      expect(find.byType(LockScreen), findsNothing);
      expect(find.text('解锁后才能查看卡片内容'), findsNothing);
    });

    testWidgets('再打开后恢复验证（模拟重启）', (tester) async {
      SharedPreferences.setMockInitialValues({'face_id_enabled': false});
      final fakeOff = FakeLockAuth()..results = [BiometricResult.failed];
      await pumpApp(tester, fakeOff);
      expect(find.byType(LockScreen), findsNothing);

      // 设置里再打开（写盘），然后模拟重启：先把 app 换掉再重新挂载，
      // 让 _initLockState 重新读盘。
      await settings.setFaceIdEnabled(true);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      final fakeOn = FakeLockAuth()..results = [BiometricResult.failed];
      await pumpApp(tester, fakeOn);

      expect(fakeOn.authenticateCalls, 1);
      expect(find.byType(LockScreen), findsOneWidget);
    });

    testWidgets('从后台返回：关掉时不上锁，打开后上锁', (tester) async {
      SharedPreferences.setMockInitialValues({'face_id_enabled': false});
      final fake = FakeLockAuth()..results = [BiometricResult.failed];
      await pumpApp(tester, fake);
      expect(find.byType(LockScreen), findsNothing);

      // AppLifecycleListener 只接受状态机的合法路径：
      // 切后台 resumed → inactive → hidden → paused，
      // 回前台 paused → hidden → inactive → resumed。
      // 直接 paused ↔ resumed 会触发框架断言（且 onStateChange 不执行，
      // _lockApp 也就不会跑）。
      void background() {
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }

      void foreground() {
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      // 关着时切后台再回来：仍不锁。
      background();
      foreground();
      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsNothing);

      // 再打开开关，切后台再回来：上锁，弹出锁屏。
      await settings.setFaceIdEnabled(true);
      background();
      foreground();
      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsOneWidget);
    });
  });

  group('设置页开关', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      FakeLockAuth fake,
    ) async {
      await tester.pumpWidget(
        MaterialApp(home: SettingsScreen(lockAuth: fake)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('已录入面容 ID 时显示开关，默认开启；点一下关掉并写盘',
        (tester) async {
      final fake = FakeLockAuth()..kind = BiometricKind.face;
      await pumpSettings(tester, fake);

      final tileFinder = find.widgetWithText(SwitchListTile, '面容 ID');
      expect(tileFinder, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tileFinder).value, isTrue);
      expect(find.textContaining('始终开启'), findsOneWidget);

      await tester.tap(tileFinder);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(tileFinder).value, isFalse);
      expect(await settings.faceIdEnabled, isFalse);
      expect(find.textContaining('直接进入首页'), findsWidgets);
    });

    testWidgets('开关状态重启后保持：盘里是关，设置页打开仍是关',
        (tester) async {
      SharedPreferences.setMockInitialValues({'face_id_enabled': false});
      final fake = FakeLockAuth()..kind = BiometricKind.face;
      await pumpSettings(tester, fake);

      final tileFinder = find.widgetWithText(SwitchListTile, '面容 ID');
      expect(tileFinder, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tileFinder).value, isFalse);
    });

    testWidgets('未录入面容 ID 时没有开关，只显示说明', (tester) async {
      final fake = FakeLockAuth()..kind = BiometricKind.none;
      await pumpSettings(tester, fake);

      expect(
        find.widgetWithText(SwitchListTile, '面容 ID'),
        findsNothing,
      );
      expect(find.textContaining('未录入面容 ID'), findsOneWidget);
    });
  });
}
