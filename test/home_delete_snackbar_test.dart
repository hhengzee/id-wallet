import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/screens/home_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/widgets/glass.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 首页删除/隐藏提示条（第 31 条）：删除卡片后 SnackBar 太久（默认 4 秒）
/// 且贴底盖住了底部“添加证件”/“搜索”两个悬浮按钮。
/// 修法：duration 2 秒、floating、margin bottom 88px（按钮顶沿离底 72px，
/// 再留 16px 空隙）、点一下内容立刻消失。
///
/// 本文件用 LiveTestWidgetsFlutterBinding（真实时间），与
/// home_screen_test.dart 同一套路：真实数据库的第二次查询在
/// FakeAsync 区会死锁，Live binding 下正常。走真实左滑删除流程
/// （左滑过阈值 → 点“删除”→ 确认框点“删除”），再断言 SnackBar
/// 的 duration、margin 与不遮挡底部按钮。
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

  late String dbPath;
  final repo = DocumentRepository.instance;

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
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_home_snackbar_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    mockChannels();
    final primary = await repo.ensurePrimaryMember();
    final baby = await repo.createMember('宝宝');
    await repo.create(
      typeId: 'id_card',
      label: '我的身份证',
      memberId: primary.id,
    );
    await repo.create(
      typeId: 'bank_card',
      label: '宝宝的银行卡',
      memberId: baby.id,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() async {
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

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
  }

  /// 在卡片上向左滑过阈值（110px），等操作区弹簧停在 −160px。
  Future<void> swipeLeftOpenActions(
    WidgetTester tester,
    String cardTitle,
  ) async {
    final center = tester.getCenter(find.text(cardTitle).first);
    final gesture = await tester.startGesture(center);
    // 第一步约 14px 被触摸 slop 吃掉；8 步 × −20px 共 −160px，
    // 稳过 110px 阈值。
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    await gesture.up();
    // 操作区归位弹簧（response 0.35、阻尼比 0.8）跑完再点按钮。
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 900));
    await tester.pump();
  }

  /// 提示条的公共断言：2 秒、floating、margin 抬到按钮上方、
  /// 与底部两个按钮无重叠、点一下立刻消失。
  Future<void> expectHomeSnackBar(
    WidgetTester tester,
    String message,
  ) async {
    expect(find.text(message), findsOneWidget);
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, const Duration(seconds: 2));
    expect(snackBar.behavior, SnackBarBehavior.floating);
    final margin = snackBar.margin!.resolve(TextDirection.ltr);
    expect(margin.left, 16);
    expect(margin.right, 16);
    expect(margin.bottom, 88);

    // 注意：SnackBar 自身的 RenderBox 包含 margin（Padding 包在
    // SnackBar widget 里），底边就是屏底；量可见条身要用它里面的
    // Material（带圆角的那块），它的底边才是 600 − 88 = 512。
    final snackRect = tester.getRect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(Material),
      ),
    );
    Finder glassOf(Finder inner) =>
        find.ancestor(of: inner, matching: find.byType(GlassContainer));
    final addRect = tester.getRect(glassOf(find.byIcon(Icons.add)));
    final searchRect = tester.getRect(glassOf(find.byIcon(Icons.search)));
    // 提示条整条在两个按钮上方：底边不低于按钮顶沿（88 − 72 = 16px 空隙）。
    expect(snackRect.bottom, lessThanOrEqualTo(addRect.top));
    expect(snackRect.bottom, lessThanOrEqualTo(searchRect.top));
    expect(snackRect.intersect(addRect).isEmpty, isTrue);
    expect(snackRect.intersect(searchRect).isEmpty, isTrue);

    // 点一下内容立刻消失（不用等 2 秒）。
    await tester.tap(find.text(message));
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
  }

  testWidgets('删除后提示条 2 秒、浮在底部按钮上方、点一下消失', (
    tester,
  ) async {
    await pumpHome(tester);

    await swipeLeftOpenActions(tester, '身份证');
    // 操作区已露出：点“删除”弹确认框。
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(find.text('删除「身份证」？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 500));
    await tester.pump();

    await expectHomeSnackBar(
      tester,
      '已移入最近删除，30 天内可在设置里恢复',
    );
  });

  testWidgets('隐藏后提示条同样 2 秒、浮在底部按钮上方、点一下消失', (
    tester,
  ) async {
    await pumpHome(tester);

    await swipeLeftOpenActions(tester, '银行卡');
    // 隐藏无确认框，点完直接出提示条。
    await tester.tap(find.text('隐藏'));
    await tester.pump();
    await Future.delayed(const Duration(milliseconds: 500));
    await tester.pump();

    await expectHomeSnackBar(tester, '已隐藏，可在设置－已隐藏中恢复');
  });
}
