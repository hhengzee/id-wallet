import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/screens/lock_screen.dart';
import 'package:id_wallet/services/lock_service.dart';
import 'package:id_wallet/widgets/glass.dart';

/// 锁屏测试：自动触发 Face ID、连续失败 3 次自动切 PIN、
/// 系统锁定立即切 PIN、从后台返回再自动弹一次。
///
/// 背景：上一轮 _init 里直接调 _tryBiometrics（首帧前调 LAContext
/// 弹窗可能不出），且 failed 分支只显示错误、没有任何进 PIN 的入口，
/// 用户连续失败多次后卡住。
///
/// 本轮锁屏按随身卡夹参考图重做（简洁）：下方首页的真实模糊透视
/// （BackdropFilter 强模糊 + 蒙白，透出首页卡片轮廓、看不清号码文字）、
/// 锁 +“证件夹夹”+ 一句说明、下方验证状态；“再试一次”只在失败后出现，
/// 不常驻。顶部黑色圆角方块已按用户要求去掉（2026-11-23 16:19追加）。
/// 假卡片色块背景已删（2026-11-24）：锁屏是盖在首页上的透明覆盖层，
/// 首页常驻在下层（见 main.dart 的 Stack）。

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
  Future<void> pumpLock(
    WidgetTester tester,
    FakeLockAuth fake, {
    required VoidCallback onUnlocked,
    bool isSetup = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LockScreen(
          isSetup: isSetup,
          onUnlocked: onUnlocked,
          lockAuth: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('打开锁屏自动弹一次面容 ID，不用手动点', (tester) async {
    final fake = FakeLockAuth()..results = [BiometricResult.success];
    var unlocked = false;
    await pumpLock(tester, fake, onUnlocked: () => unlocked = true);

    expect(fake.authenticateCalls, 1);
    expect(unlocked, isTrue);
  });

  testWidgets('连续失败 3 次自动切到 PIN，输入正确 PIN 解锁', (tester) async {
    final fake = FakeLockAuth()
      ..results = [
        BiometricResult.failed,
        BiometricResult.failed,
        BiometricResult.failed,
      ];
    var unlocked = false;
    await pumpLock(tester, fake, onUnlocked: () => unlocked = true);

    // 第 1 次自动弹：失败，仍在生物识别页。
    expect(fake.authenticateCalls, 1);
    expect(find.text('证件夹夹'), findsOneWidget);
    expect(find.text('解锁后才能查看卡片内容'), findsOneWidget);

    // 手动重试 2 次：第 2 次仍显示错误，第 3 次切到 PIN。
    await tester.tap(find.text('再试一次'));
    await tester.pumpAndSettle();
    expect(fake.authenticateCalls, 2);
    expect(find.textContaining('验证未通过'), findsOneWidget);

    await tester.tap(find.text('再试一次'));
    await tester.pumpAndSettle();
    expect(fake.authenticateCalls, 3);
    expect(find.text('请输入解锁密码'), findsOneWidget);
    expect(find.textContaining('多次验证未通过'), findsOneWidget);

    // PIN 页输入 6 位正确密码即解锁。
    for (final d in '123456'.split('')) {
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(unlocked, isTrue);
  });

  testWidgets('失败 1 次不切 PIN，仍可重试', (tester) async {
    final fake = FakeLockAuth()..results = [BiometricResult.failed];
    var unlocked = false;
    await pumpLock(tester, fake, onUnlocked: () => unlocked = true);

    expect(fake.authenticateCalls, 1);
    expect(find.text('证件夹夹'), findsOneWidget);
    // 失败 1 次：仍在生物识别页，出现“再试一次”，不切 PIN。
    expect(find.text('再试一次'), findsOneWidget);
    expect(find.text('请输入解锁密码'), findsNothing);
    expect(unlocked, isFalse);
  });

  testWidgets('生物识别页简洁：失败前没有常驻重验证按钮', (tester) async {
    final fake = FakeLockAuth()..results = [BiometricResult.success];
    var unlocked = false;
    await pumpLock(tester, fake, onUnlocked: () => unlocked = true);
    expect(unlocked, isTrue);
    expect(find.text('证件夹夹'), findsOneWidget);
    expect(find.text('解锁后才能查看卡片内容'), findsOneWidget);
    expect(find.text('再试一次'), findsNothing);
    expect(find.text('重新验证面容 ID'), findsNothing);
    // 顶部黑色方块已去掉：空闲时没有 FaceIdGlyph（只在验证中出现）。
    expect(find.byType(FaceIdGlyph), findsNothing);
    expect(find.byIcon(Icons.lock), findsOneWidget);
  });

  testWidgets('系统锁定（biometryLockout）立即切到 PIN', (tester) async {
    final fake = FakeLockAuth()..results = [BiometricResult.lockedOut];
    await pumpLock(tester, fake, onUnlocked: () {});

    expect(find.text('请输入解锁密码'), findsOneWidget);
    expect(find.textContaining('已被系统锁定'), findsOneWidget);
  });

  testWidgets('PIN 页点“改用面容 ID 验证”回到生物识别并重试',
      (tester) async {
    final fake = FakeLockAuth()
      ..results = [
        BiometricResult.failed,
        BiometricResult.failed,
        BiometricResult.failed,
        BiometricResult.success,
      ];
    var unlocked = false;
    await pumpLock(tester, fake, onUnlocked: () => unlocked = true);

    await tester.tap(find.text('再试一次'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('再试一次'));
    await tester.pumpAndSettle();
    expect(find.text('请输入解锁密码'), findsOneWidget);

    await tester.ensureVisible(find.text('改用面容 ID验证'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('改用面容 ID验证'));
    await tester.pumpAndSettle();
    expect(fake.authenticateCalls, 4);
    expect(unlocked, isTrue);
  });

  testWidgets('从后台返回时再自动弹一次面容 ID', (tester) async {
    final fake = FakeLockAuth()
      ..results = [BiometricResult.failed, BiometricResult.success];
    var unlocked = false;
    await pumpLock(tester, fake, onUnlocked: () => unlocked = true);
    expect(fake.authenticateCalls, 1);
    expect(unlocked, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(fake.authenticateCalls, 2);
    expect(unlocked, isTrue);
  });

  testWidgets('设备未录入生物识别时直接显示 PIN，不弹面容 ID', (tester) async {
    final fake = FakeLockAuth()..kind = BiometricKind.none;
    await pumpLock(tester, fake, onUnlocked: () {});

    expect(fake.authenticateCalls, 0);
    expect(find.text('请输入解锁密码'), findsOneWidget);
  });

  testWidgets('锁屏是透明覆盖层：强模糊透视，下层首页内容仍在树里',
      (tester) async {
    final fake = FakeLockAuth()..results = [BiometricResult.failed];
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            // 模拟下层首页：一张彩色卡片 + 一行文字。
            Container(
              color: const Color(0xFF2563EB),
              child: const Center(child: Text('首页卡片')),
            ),
            LockScreen(
              isSetup: false,
              onUnlocked: () {},
              lockAuth: fake,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 下层首页内容仍挂在树里：锁屏没有整页替换掉它。
    expect(find.text('首页卡片'), findsOneWidget);
    // 锁屏自身透明：Scaffold 不画不透明底色，页面没有 GlassBackground。
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, Colors.transparent);
    expect(find.byType(GlassBackground), findsNothing);
    // 透视靠强模糊的 BackdropFilter（生物识别页只有一个：背景层；
    // 玻璃面板只在 PIN 页出现）。
    expect(find.byType(BackdropFilter), findsOneWidget);
  });
}
