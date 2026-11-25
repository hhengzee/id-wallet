import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/widgets/apple_design.dart';

void main() {
  group('appleSpring', () {
    test('描述参数换算：响应 0.35 时角频率 ω = 2π/0.35', () {
      final desc = appleSpringDescription(dampingRatio: 1.0, response: 0.35);
      final omega = 2 * math.pi / 0.35;
      expect(desc.stiffness, closeTo(omega * omega, 0.01));
      expect(desc.damping, closeTo(2 * omega, 0.01));
      expect(desc.mass, 1.0);
    });

    test('临界阻尼（阻尼比 1.0）不超调、平稳收敛到目标', () {
      final sim = appleSpring(
        from: 0,
        to: 1,
        dampingRatio: 1.0,
        response: 0.35,
      );
      var max = 0.0;
      for (var t = 0.0; t <= 2.0; t += 0.01) {
        max = math.max(max, sim.x(t));
      }
      expect(max, lessThanOrEqualTo(1.0 + 1e-6));
      expect(sim.x(2.0), closeTo(1.0, 0.001));
      expect(sim.isDone(2.0), isTrue);
    });

    test('阻尼比 0.8 带回弹（超调）', () {
      final sim = appleSpring(
        from: 0,
        to: 1,
        dampingRatio: 0.8,
        response: 0.35,
      );
      var max = 0.0;
      for (var t = 0.0; t <= 2.0; t += 0.01) {
        max = math.max(max, sim.x(t));
      }
      expect(max, greaterThan(1.0));
    });

    test('带起跳速度的弹簧从当前值出发、不跳变', () {
      final sim = appleSpring(
        from: 0.5,
        to: 1.0,
        dampingRatio: 1.0,
        response: 0.35,
        velocity: 2.0,
      );
      expect(sim.x(0.0), closeTo(0.5, 1e-9));
      expect(sim.dx(0.0), closeTo(2.0, 1e-9));
      expect(sim.x(2.0), closeTo(1.0, 0.001));
    });
  });

  group('projectMomentum', () {
    test('Apple 指数衰减公式：1000px/s 投射约 499px', () {
      expect(projectMomentum(1000), closeTo(499.0, 0.5));
      expect(projectMomentum(-500), closeTo(-249.5, 0.5));
      expect(projectMomentum(0), 0.0);
    });
  });

  group('rubberband', () {
    test('越过边界后阻力渐增、输出小于越过量', () {
      // (100*300*0.55)/(300+0.55*100) = 16500/355 ≈ 46.48
      expect(rubberband(100, 300), closeTo(46.48, 0.01));
      expect(rubberband(0, 300), 0.0);
      expect(rubberband(-100, 300), closeTo(-46.48, 0.01));
    });
  });

  group('trackingForSize / leadingForSize', () {
    test('字距：大字负、小字略正、正文近 0', () {
      expect(trackingForSize(28), -0.5);
      expect(trackingForSize(22), -0.3);
      expect(trackingForSize(17), -0.1);
      expect(trackingForSize(16), 0.0);
      expect(trackingForSize(13), 0.2);
      expect(trackingForSize(11), 0.3);
    });

    test('行高：大标题收紧、正文放宽', () {
      expect(leadingForSize(28), 1.2);
      expect(leadingForSize(22), 1.25);
      expect(leadingForSize(17), 1.35);
      expect(leadingForSize(12), 1.45);
    });
  });

  group('AppText', () {
    testWidgets('字距按字号定：标题负、正文 0、小字正', (tester) async {
      late TextStyle titleStyle;
      late TextStyle bodyStyle;
      late TextStyle captionStyle;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              titleStyle = AppText.title(context);
              bodyStyle = AppText.body(context);
              captionStyle = AppText.caption(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(titleStyle.letterSpacing, lessThan(0));
      expect(bodyStyle.letterSpacing, 0);
      expect(captionStyle.letterSpacing, greaterThan(0));
    });
  });

  group('PressScale', () {
    testWidgets('按下缩放小于 1，松手后弹簧弹回 1.0', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: PressScale(
                child: SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.byType(SizedBox));
      final gesture = await tester.startGesture(center);
      // 动画的 ticker 以第一帧为起点：先跑一帧启动，再推进时间。
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      final scaleFinder = find.descendant(
        of: find.byType(PressScale),
        matching: find.byType(Transform),
      );
      // 注意：Transform.scale 只缩放 X/Y，Z 轴恒为 1，getMaxScaleOnAxis()
      // 永远返回 1.0；直接读矩阵的 X 分量（storage[0]）才是缩放值。
      double pressedScale() =>
          tester.widget<Transform>(scaleFinder).transform.storage[0];
      final pressed = pressedScale();
      expect(pressed, lessThan(1.0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(pressedScale(), closeTo(1.0, 0.001));
    });
  });

  group('SpringValue', () {
    Widget buildSpring(double target, void Function(double) onValue) {
      return MaterialApp(
        home: SpringValue(
          value: target,
          builder: (context, value, child) {
            onValue(value);
            return SizedBox(height: value);
          },
        ),
      );
    }

    testWidgets('目标值变化时弹簧过渡、最终收敛到目标', (tester) async {
      double seen = -1;
      await tester.pumpWidget(buildSpring(0, (v) => seen = v));
      expect(seen, 0);

      await tester.pumpWidget(buildSpring(100, (v) => seen = v));
      await tester.pump(const Duration(milliseconds: 100));
      expect(seen, greaterThan(0));
      expect(seen, lessThan(100));
      await tester.pump(const Duration(seconds: 2));
      expect(seen, closeTo(100, 0.01));
    });

    testWidgets('中途改目标从当前值起跳、不跳变', (tester) async {
      double seen = -1;
      await tester.pumpWidget(buildSpring(0, (v) => seen = v));
      await tester.pumpWidget(buildSpring(100, (v) => seen = v));
      await tester.pump(const Duration(milliseconds: 100));
      final midFlight = seen;
      expect(midFlight, greaterThan(0));
      expect(midFlight, lessThan(100));

      // 中途改目标为 50：下一帧的值应接近中途值、不跳变。
      await tester.pumpWidget(buildSpring(50, (v) => seen = v));
      await tester.pump(const Duration(milliseconds: 16));
      expect(seen, closeTo(midFlight, 15));
      await tester.pump(const Duration(seconds: 2));
      expect(seen, closeTo(50, 0.01));
    });
  });

  group('AppleSpringCurve', () {
    test('端点 0→1、单调递增、无超调', () {
      final curve = AppleSpringCurve();
      expect(curve.transform(0), 0);
      expect(curve.transform(1), 1);
      double prev = 0;
      for (var i = 1; i <= 20; i++) {
        final v = curve.transform(i / 20);
        expect(v, greaterThanOrEqualTo(prev));
        expect(v, lessThanOrEqualTo(1.0));
        prev = v;
      }
      expect(curve.transform(0.5), greaterThan(0.5));
    });
  });

  group('SwipeBack（第 6 条：右滑返回手感）', () {
    // 通用假值：首页 + 经 ApplePageRoute 打开的详情页，测试屏宽默认 800。
    Widget buildSwipeBackApp() {
      return MaterialApp(
        home: SwipeBackUnderlay(
          child: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('home-body'),
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          ApplePageRoute(
                            builder: (_) => const Scaffold(
                              body: Center(child: Text('detail-body')),
                            ),
                          ),
                        );
                      },
                      child: const Text('go-detail'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Future<void> openDetail(WidgetTester tester) async {
      await tester.pumpWidget(buildSwipeBackApp());
      await tester.tap(find.text('go-detail'));
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsOneWidget);
    }

    /// 首页底层视差组件：首页被不透明顶页盖住时处于 offstage，查找时要带
    /// skipOffstage: false；用 home-body 做祖先定位，避免与详情页的
    /// 同 key 组件混淆。
    Finder homeUnderlay(WidgetTester tester) => find.ancestor(
          of: find.text('home-body', skipOffstage: false),
          matching: find.byKey(
            const ValueKey('swipe-back-parallax'),
            skipOffstage: false,
          ),
        );

    /// 首页底层视差 Transform 的横向位移（px）。
    double homeParallaxX(WidgetTester tester) {
      final transform = tester.widget<Transform>(homeUnderlay(tester));
      return transform.transform.getTranslation().x;
    }

    /// 首页变暗遮罩（无遮罩时返回 null）。
    Container? homeDim(WidgetTester tester) {
      final finder = find.descendant(
        of: homeUnderlay(tester),
        matching: find.byKey(
          const ValueKey('swipe-back-dim'),
          skipOffstage: false,
        ),
      );
      if (finder.evaluate().isEmpty) return null;
      return tester.widget<Container>(finder.first);
    }

    testWidgets('右滑跟手：当前页随手指横移，上一页视差回位、变亮', (tester) async {
      await openDetail(tester);
      // 顶页完全盖住时：上一页左移 60px、最暗；顶页自身无偏移、无遮罩。
      // 首页被盖住时处于 offstage，计数查找要带 skipOffstage: false。
      expect(
        find.byKey(
          const ValueKey('swipe-back-parallax'),
          skipOffstage: false,
        ),
        findsNWidgets(2),
      );
      expect(homeParallaxX(tester), closeTo(-60, 0.5));
      expect(homeDim(tester)?.color?.a, closeTo(0.2, 0.01));
      expect(
        find.byKey(const ValueKey('swipe-back-dim'), skipOffstage: false),
        findsOneWidget,
      );

      final before = tester.getTopLeft(find.text('detail-body'));
      final center = tester.getCenter(find.text('detail-body'));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(200, 0));
      await tester.pump();
      // (a) 当前页跟手横移约 200px。
      expect(
        tester.getTopLeft(find.text('detail-body')).dx,
        closeTo(before.dx + 200, 2.0),
      );
      // (b) 进度 1/4：上一页从 -60 回到 -45，遮罩从 0.2 淡到 0.15。
      expect(homeParallaxX(tester), closeTo(-45, 1.0));
      expect(homeDim(tester)?.color?.a, closeTo(0.15, 0.02));

      // 松手（200 < 267，1/3 屏宽）：弹簧弹回，不返回。
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('detail-body')).dx,
        closeTo(before.dx, 2.0),
      );
      expect(homeParallaxX(tester), closeTo(-60, 0.5));
      expect(homeDim(tester)?.color?.a, closeTo(0.2, 0.01));
    });

    testWidgets('松手超过 1/3 屏宽 → 返回上一页，上一页回位变亮', (tester) async {
      await openDetail(tester);
      final center = tester.getCenter(find.text('detail-body'));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(500, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsNothing);
      expect(find.text('home-body'), findsOneWidget);
      // 上一页回位：偏移 0、无遮罩。
      expect(
        find.byKey(const ValueKey('swipe-back-parallax')),
        findsOneWidget,
      );
      expect(homeParallaxX(tester), closeTo(0, 0.5));
      expect(homeDim(tester), isNull);
    });

    testWidgets('第 5 条 v1.0.21：松手 300px（超 1/3、不足半屏）→ 返回',
        (tester) async {
      await openDetail(tester);
      // 300px > 267（1/3 屏宽）但 < 400（半屏）：旧阈值下弹回，
      // 新阈值下返回——这正是用户要的“1/3 就返回”。
      final center = tester.getCenter(find.text('detail-body'));
      final gesture = await tester.startGesture(center);
      await gesture.moveBy(const Offset(300, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsNothing);
      expect(find.text('home-body'), findsOneWidget);
      expect(homeParallaxX(tester), closeTo(0, 0.5));
      expect(homeDim(tester), isNull);
    });

    testWidgets('快甩但不足 1/3 屏宽 → 不返回（松手判定只看宽度，不看速度）',
        (tester) async {
      await openDetail(tester);
      // 甩 200px（< 267，1/3 屏宽）：速度再快也不返回。
      await tester.fling(find.text('detail-body'), const Offset(200, 0), 5000);
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsOneWidget);
      expect(homeParallaxX(tester), closeTo(-60, 0.5));
      expect(homeDim(tester)?.color?.a, closeTo(0.2, 0.01));
    });

    testWidgets('第 6 条 v1.0.20：右滑返回松手后页面先顺着手指继续往右',
        (tester) async {
      await openDetail(tester);
      final before = tester.getTopLeft(find.text('detail-body'));
      // 向右快拖 100px（约 50ms，速度约 2000px/s），未过 1/3 屏宽（约 267）。
      await tester.timedDragFrom(
        tester.getCenter(find.text('detail-body')),
        const Offset(100, 0),
        const Duration(milliseconds: 50),
      );
      final atRelease = tester.getTopLeft(find.text('detail-body')).dx;
      expect(atRelease, closeTo(before.dx + 100, 2.0));
      // 松手后 16ms：页面仍顺着手指往右（dx 增大），不是立刻回弹——
      // 回弹初速度继承了松手速度。
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.getTopLeft(find.text('detail-body')).dx,
        greaterThan(atRelease),
      );
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('detail-body')).dx,
        closeTo(before.dx, 2.0),
      );
      expect(homeParallaxX(tester), closeTo(-60, 0.5));
    });
  });
}
