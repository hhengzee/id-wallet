import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/screens/home_screen.dart';
import 'package:id_wallet/services/database_service.dart';
import 'package:id_wallet/services/document_repository.dart';
import 'package:id_wallet/widgets/document_card.dart';
import 'package:id_wallet/widgets/glass.dart';
import 'package:id_wallet/widgets/wallet_stack.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 首页成员/类型筛选（真实 HomeScreen + 种子库）：
/// 默认显示全部成员的卡片；成员弹层选某位成员后只显示他的卡；
/// 类型弹层选某类型后只显示该类型的卡。
///
/// 注意：本文件用 LiveTestWidgetsFlutterBinding（真实时间）。
/// 原因：widget 测试默认的 FakeAsync 区里，真实数据库的第二次
/// 查询会死锁（实测：testWidgets 回调内第一次查询能完成，第二
/// 次必挂；_load 连做 5 次查询，第二个就卡住，转圈永远不停；
/// pump/runAsync 都解不开）。Live binding 下真实异步正常工作。
/// 代价：pump 按真实时间跑，动画按真实时长走，测试稍慢。
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  // 注册 iOS 的通知平台实现（测试里不跑 app 的插件注册）。
  IOSFlutterLocalNotificationsPlugin.registerWith();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});

  // 通知插件在测试里没有原生实现：两个通道一律返回空，
  // 让种子用的 repo.create() 走完排期分支而不抛异常。
  // 注意通知通道名是 dexterous.com/flutter/local_notifications。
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

  /// 种子：主成员“我”一张身份证，成员“宝宝”一张银行卡。
  /// 在 setUpAll（真实异步环境）里一次建好、数据库保持打开。
  setUpAll(() async {
    // 通知插件 initialize 只认 iOS 配置：测试环境默认平台是
    // Android，不覆写会直接抛错。只在种子期间临时覆写，建完
    // 立即复位，否则每个测试后的 invariant 检查会报 debug 变量被改过。
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    dbPath = p.join(
      Directory.systemTemp.createTempSync().path,
      'id_wallet_home_test.db',
    );
    DatabaseService.debugDatabasePath = dbPath;
    mockChannels();
    final primary = await repo.ensurePrimaryMember();
    final baby = await repo.createMember('宝宝');
    await repo.create(typeId: 'id_card', label: '我的身份证', memberId: primary.id);
    await repo.create(typeId: 'bank_card', label: '宝宝的银行卡', memberId: baby.id);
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

  testWidgets('默认显示全部成员的卡片', (tester) async {
    await pumpHome(tester);

    // 卡片标题恒为类型名（第 3 条修订），不再显示证件名称。
    expect(find.text('身份证'), findsOneWidget);
    expect(find.text('银行卡'), findsOneWidget);
  });

  testWidgets('成员弹层选“宝宝”后只显示他的卡', (tester) async {
    await pumpHome(tester);

    // 顶部左边的成员选择胶囊（InkWell，区别于弹层里的 ListTile 行）。
    await tester.tap(find.widgetWithText(InkWell, '证件夹夹'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ListTile, '宝宝'));
    await tester.pumpAndSettle();

    expect(find.text('银行卡'), findsOneWidget);
    expect(find.text('身份证'), findsNothing);
  });

  testWidgets('顶部三个按钮各自独立悬浮：左成员、右设置、挨着设置的全部', (tester) async {
    await pumpHome(tester);

    // 默认测试视口 800 宽；三个按钮顶部对齐、互不重叠。
    // 量的是磨砂玻璃外框（InkWell 在 1px 描边内侧，量它会偏 1px）。
    Finder glassOf(Finder inner) =>
        find.ancestor(of: inner, matching: find.byType(GlassContainer));
    final memberGlass =
        glassOf(find.widgetWithText(InkWell, '证件夹夹'));
    final typeGlass = glassOf(find.widgetWithText(InkWell, '全部'));
    final settingsGlass =
        glassOf(find.byIcon(Icons.settings_outlined));
    final memberTopLeft = tester.getTopLeft(memberGlass);
    final memberTopRight = tester.getTopRight(memberGlass);
    final memberBottomLeft = tester.getBottomLeft(memberGlass);
    final typeTopLeft = tester.getTopLeft(typeGlass);
    final typeTopRight = tester.getTopRight(typeGlass);
    final typeBottomLeft = tester.getBottomLeft(typeGlass);
    final settingsTopLeft = tester.getTopLeft(settingsGlass);
    final settingsTopRight = tester.getTopRight(settingsGlass);
    final settingsBottomLeft = tester.getBottomLeft(settingsGlass);

    expect(memberTopLeft.dx, 16);
    expect(memberTopLeft.dy, moreOrLessEquals(typeTopLeft.dy));
    expect(settingsTopRight.dx, 800 - 16);
    // 类型胶囊右缘挨着设置：设置左缘 - 间距 8 = 类型胶囊右缘。
    expect(typeTopRight.dx, settingsTopLeft.dx - 8);
    // 成员胶囊与类型胶囊不重叠。
    expect(memberTopRight.dx, lessThan(typeTopLeft.dx));

    // 静止时第一张卡不被按钮压住：卡顶落在三个按钮下沿的下方、
    // 留约 20px 空隙（按钮 56 高，下沿 y 64，卡顶 y 84，第 3 条
    // v1.0.21：72 太挤），打开首页不再重叠；按钮保持固定悬浮，
    // 滚动时卡片从按钮后经过。
    final cardCount = tester.widgetList(find.byType(WalletCard)).length;
    expect(cardCount, greaterThan(0)); // 种子至少有一张卡
    final tops = <double>[
      for (var i = 0; i < cardCount; i++)
        tester.getTopLeft(find.byType(WalletCard).at(i)).dy,
    ];
    final topCardTop = tops.reduce((a, b) => a < b ? a : b);
    for (final bottom in [
      memberBottomLeft.dy,
      typeBottomLeft.dy,
      settingsBottomLeft.dy,
    ]) {
      expect(topCardTop, greaterThan(bottom));
      // 卡顶在按钮下沿下方约 20px（允许 4px 误差）。
      expect(topCardTop - bottom, moreOrLessEquals(20, epsilon: 4));
    }
    // 按钮不把整张卡顶盖住：卡顶在按钮顶边之下（按钮 y 8 起）。
    expect(topCardTop, greaterThan(memberTopLeft.dy));
  });

  testWidgets('滑动切换时卡片上滑进按钮区、从按钮后面经过', (tester) async {
    await pumpHome(tester);

    // 按钮下沿 y 64（56 高、top 8）。
    Finder glassOf(Finder inner) =>
        find.ancestor(of: inner, matching: find.byType(GlassContainer));
    final settingsGlass = glassOf(find.byIcon(Icons.settings_outlined));
    final buttonBottom = tester.getBottomLeft(settingsGlass).dy;
    expect(buttonBottom, moreOrLessEquals(64, epsilon: 1));

    // 内层 Stack 必须 Clip.none，否则卡片上滑到堆叠顶边就被裁掉、
    // 永远进不了按钮区，顶部的“悬浮”就是假的。
    expect(
      find.descendant(
        of: find.byType(WalletStack),
        matching: find.byWidgetPredicate(
          (w) => w is Stack && w.clipBehavior == Clip.none,
        ),
      ),
      findsOneWidget,
    );

    // 上滑途中（手指不松）：第一张卡顶滑进按钮区（< 64）。
    final center = tester.getCenter(find.text('身份证').first);
    final gesture = await tester.startGesture(center);
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
    }
    final cardTop = tester.getTopLeft(find.byType(WalletCard).first).dy;
    expect(cardTop, lessThan(buttonBottom));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('成员弹层与类型弹层用玻璃质感（第 6 条）', (tester) async {
    await pumpHome(tester);

    // 成员弹层：选项行在玻璃容器里（不是纯白不透明底）。
    await tester.tap(find.widgetWithText(InkWell, '证件夹夹'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.text('添加成员'),
        matching: find.byType(GlassContainer),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(ListTile, '宝宝'));
    await tester.pumpAndSettle();

    // 类型弹层：同样是玻璃容器。已选成员“宝宝”后只剩他名下有证件的
    // 类型（第 5 条：0 张的类型不显示），这里用“银行卡”验玻璃容器。
    await tester.tap(find.widgetWithText(InkWell, '全部'));
    await tester.pumpAndSettle();
    expect(
      find.ancestor(
        of: find.widgetWithText(ListTile, '银行卡'),
        matching: find.byType(GlassContainer),
      ),
      findsOneWidget,
    );
  });

  testWidgets('类型弹层选“身份证”后只显示身份证', (tester) async {
    await pumpHome(tester);

    // 顶部挨着设置的类型筛选胶囊（默认“全部”）。
    await tester.tap(find.widgetWithText(InkWell, '全部'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ListTile, '身份证'));
    await tester.pumpAndSettle();

    // 选了“身份证”后：类型胶囊与卡片标题各显示一次“身份证”，
    // 银行卡的卡不再出现。
    expect(find.text('身份证'), findsNWidgets(2));
    expect(find.text('银行卡'), findsNothing);
  });
}
