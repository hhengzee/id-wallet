import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/widgets/glass.dart';

/// GlassContainer 第 4 条（v1.0.18）：传了不透光底色时，底色必须真正
/// 画出来、框内恢复正常亮度；不传时保持原来的纯玻璃。
///
/// 根因（Flutter SDK _BoxDecorationPainter._getBackgroundPaint）：
/// color 和 gradient 同时存在时，同一个 Paint 先设 color、再设 shader，
/// shader 会盖掉 color——底色根本画不出来，半透明渐变直接盖在变暗的
/// 模糊背景上，筛选框里还是暗灰。
void main() {
  group('GlassContainer baseColor（第 4 条）', () {
    Future<void> pumpGlass(
      WidgetTester tester, {
      Color? baseColor,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Container(color: Colors.black),
                GlassContainer(
                  baseColor: baseColor,
                  child: const Text('内容'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('有底色：不画渐变、不做模糊层，底色真正不透光', (tester) async {
      await pumpGlass(tester, baseColor: const Color(0xFFF7F7F9));
      // 不透光的面板不需要模糊背景：没有 BackdropFilter。
      expect(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      // 装饰层：底色在、渐变不在（渐变的 shader 会盖掉底色）。
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(Container),
        ).first,
      );
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, const Color(0xFFF7F7F9));
      expect(decoration.gradient, isNull);
    });

    testWidgets('无底色：保持纯玻璃（渐变 + 模糊层都在）', (tester) async {
      await pumpGlass(tester);
      expect(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(Container),
        ).first,
      );
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, isNull);
      expect(decoration.gradient, isNotNull);
    });
  });

  group('GlassContainer brightGlass（第 7 条 v1.0.20）', () {
    testWidgets('亮玻璃：保留模糊层、渐变更亮（毛玻璃回来、框内仍明亮）',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Container(color: Colors.black),
                const GlassContainer(
                  brightGlass: true,
                  child: Text('内容'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 模糊层回来（不是实色板）。
      expect(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      // 渐变比默认（0.55→0.18）亮得多。
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(Container),
        ).first,
      );
      final decoration = container.decoration as BoxDecoration;
      final gradient = decoration.gradient as LinearGradient;
      expect(gradient.colors.first.a, closeTo(0.88, 0.01));
      expect(gradient.colors.last.a, closeTo(0.72, 0.01));
    });

    testWidgets('亮玻璃 + 底色：底色优先，仍是实色板（第 4 条行为不变）',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Container(color: Colors.black),
                const GlassContainer(
                  brightGlass: true,
                  baseColor: Color(0xFFF7F7F9),
                  child: Text('内容'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(GlassContainer),
          matching: find.byType(Container),
        ).first,
      );
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, const Color(0xFFF7F7F9));
      expect(decoration.gradient, isNull);
    });
  });
}
