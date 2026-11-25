import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/card_color_theme_service.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:id_wallet/widgets/document_card.dart';

/// 卡片副标题与正面排版测试（参考随身卡夹：左类型名加粗 + 副标题，
/// 右上角只留小图标；第 3 条修订后证件名称字段已去掉，卡片标题恒为类型名）。

DocumentRecord fakeDoc({
  String typeId = 'id_card',
  String number = '',
  DateTime? issueDate,
  DateTime? expiryDate,
  Map<String, String> fields = const {},
}) =>
    DocumentRecord(
      id: 'x',
      typeId: typeId,
      label: '测试证件',
      number: number,
      issueDate: issueDate,
      expiryDate: expiryDate,
      fields: fields,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

void main() {
  group('cardSubtitleFor', () {
    test('银行卡显示尾号', () {
      expect(
        cardSubtitleFor(
            fakeDoc(typeId: 'bank_card', number: '6225880123451002')),
        '尾号1002',
      );
    });

    test('银行卡有银行名时副标题显示银行名', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'bank_card',
          number: '6225880123451002',
          fields: const {'bank_name': '招商银行'},
        )),
        '招商银行',
      );
    });

    test('银行卡没有银行名也没有号码时返回 null', () {
      expect(
        cardSubtitleFor(fakeDoc(typeId: 'bank_card')),
        isNull,
      );
    });

    test('身份证只有截止日期时显示该日期（中文年月日）', () {
      expect(
        cardSubtitleFor(fakeDoc(expiryDate: DateTime(2028, 9, 8))),
        '2028年9月8日',
      );
    });

    test('起止都有时显示年月区间（中文年月）', () {
      expect(
        cardSubtitleFor(fakeDoc(
          issueDate: DateTime(2020, 9, 1),
          expiryDate: DateTime(2023, 6, 30),
        )),
        '2020年9月—2023年6月',
      );
    });

    test('号码和日期都没有时返回 null', () {
      expect(cardSubtitleFor(fakeDoc()), isNull);
    });
  });

  testWidgets('卡片正面：左上角为类型名、副标题为尾号', (tester) async {
    final doc =
        fakeDoc(typeId: 'bank_card', number: '6225880123451002');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '银行卡',
            typeIcon: 'bank_card',
          ),
        ),
      ),
    );
    expect(find.text('银行卡'), findsOneWidget);
    expect(find.text('尾号1002'), findsOneWidget);
  });

  testWidgets('银行卡有银行名时副标题显示银行名', (tester) async {
    final doc = fakeDoc(
      typeId: 'bank_card',
      number: '6225880123451002',
      fields: const {'bank_name': '招商银行'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '银行卡',
            typeIcon: 'bank_card',
          ),
        ),
      ),
    );
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('尾号1002'), findsNothing);
  });

  testWidgets('卡片底部有效期至用中文年月日', (tester) async {
    final doc = fakeDoc(expiryDate: DateTime(2028, 9, 8));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '身份证',
            typeIcon: 'id_card',
          ),
        ),
      ),
    );
    expect(find.text('身份证'), findsOneWidget);
    expect(find.text('2028年9月8日'), findsOneWidget);
    expect(find.text('有效期至 2028年9月8日'), findsOneWidget);
  });

  testWidgets('副标题接在大字后面、同一行（第 9 条）', (tester) async {
    final doc = fakeDoc(
      typeId: 'bank_card',
      number: '6225880123451002',
      fields: const {'bank_name': '招商银行', 'card_type': '储蓄卡'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '银行卡',
            typeIcon: 'bank_card',
          ),
        ),
      ),
    );
    // 副标题在同一行：它的上下沿都落在 20px 大字的上下沿之间
    // （基线对齐，小字比大字矮一圈）。
    expect(find.text('招商银行储蓄卡'), findsOneWidget);
    final titleTop = tester.getTopLeft(find.text('银行卡')).dy;
    final titleBottom = tester.getBottomLeft(find.text('银行卡')).dy;
    final subTop = tester.getTopLeft(find.text('招商银行储蓄卡')).dy;
    final subBottom =
        tester.getBottomLeft(find.text('招商银行储蓄卡')).dy;
    expect(subTop, greaterThan(titleTop));
    expect(subBottom, lessThan(titleBottom));
    // 副标题在同一行的大字右边，不是大字下方。
    final titleLeft = tester.getTopLeft(find.text('银行卡')).dx;
    final subLeft = tester.getTopLeft(find.text('招商银行储蓄卡')).dx;
    expect(subLeft, greaterThan(titleLeft));
  });

  testWidgets('showSubtitle=false 时只显示大字证件名（第 9 条）', (tester) async {
    final doc = fakeDoc(
      typeId: 'bank_card',
      number: '6225880123451002',
      fields: const {'bank_name': '招商银行', 'card_type': '储蓄卡'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '银行卡',
            typeIcon: 'bank_card',
            showSubtitle: false,
          ),
        ),
      ),
    );
    expect(find.text('银行卡'), findsOneWidget);
    expect(find.text('招商银行储蓄卡'), findsNothing);
  });

  group('卡片配色与圆角（第 8、9 条 v1.0.21）', () {
    /// WCAG 对比度（相对亮度公式）：前景色与底色之比。
    double contrast(Color fg, Color bg) {
      final l1 = fg.computeLuminance();
      final l2 = bg.computeLuminance();
      final hi = l1 > l2 ? l1 : l2;
      final lo = l1 > l2 ? l2 : l1;
      return (hi + 0.05) / (lo + 0.05);
    }

    test('内置类型：三段同色系渐变、前景色对比度 ≥ 4.5（八套主题）', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final theme in CardColorTheme.values) {
        final tops = <Color>{};
        for (final typeId in types) {
          final g = gradientForType(typeId, theme);
          // 三段：上亮下深、同色系（档间明度差小、不生硬）。
          expect(g.gradient.colors.length, 3);
          expect(g.top.computeLuminance(),
              greaterThan(g.bottom.computeLuminance()));
          expect(g.mid.computeLuminance(),
              lessThan(g.top.computeLuminance()));
          expect(g.mid.computeLuminance(),
              greaterThan(g.bottom.computeLuminance()));
          // 语义配对：前景色与三档底色都 ≥ 4.5:1（WCAG AA）。
          for (final bg in [g.top, g.mid, g.bottom]) {
            expect(contrast(g.foreground, bg), greaterThanOrEqualTo(4.5));
          }
          tops.add(g.top);
        }
        // 类型之间可区分：上档颜色各不相同。
        expect(tops.length, types.length);
      }
    });

    test('保险不再是旧版亮紫/烟紫：淡紫、浅底深字（2026-11-25 改亮版）', () {
      final g = gradientForType('insurance', CardColorTheme.light);
      expect(g.top, const Color(0xFFE7D2F6));
      expect(g.bottom, const Color(0xFFCEA2E4));
      expect(g.foreground, const Color(0xFF2C1E3A));
    });

    test('保险深色版：烟紫、深底白字（旧版深色，保留）', () {
      final g = gradientForType('insurance', CardColorTheme.dark);
      expect(g.top, const Color(0xFF6E4E70));
      expect(g.bottom, const Color(0xFF463047));
      expect(g.foreground, Colors.white);
    });

    test('保险新版深色鲜明：艳紫、深底白字', () {
      final g = gradientForType('insurance', CardColorTheme.vivid);
      expect(g.top, const Color(0xFF9926A0));
      expect(g.bottom, const Color(0xFF551558));
      expect(g.foreground, Colors.white);
    });

    test('保险糖果亮渐变默认：不传主题取到 candy 版', () {
      final g = gradientForType('insurance');
      expect(g.top, const Color(0xFFDDD6FE));
      expect(g.foreground, const Color(0xFF1E1238));
    });

    test('自定义类型：配色稳定、浅底深字', () {
      final first = gradientForCustomType(
        'my-custom-id',
        CardColorTheme.light,
      );
      final second = gradientForCustomType(
        'my-custom-id',
        CardColorTheme.light,
      );
      expect(first.top, second.top);
      expect(first.mid, second.mid);
      expect(first.bottom, second.bottom);
      // 浅底深字：前景色是深墨色，不是白色。
      expect(first.foreground.computeLuminance(), lessThan(0.05));
      for (final bg in [first.top, first.mid, first.bottom]) {
        expect(contrast(first.foreground, bg), greaterThanOrEqualTo(4.5));
      }
    });

    test('自定义类型深色版：配色稳定、深底白字', () {
      final first = gradientForCustomType(
        'my-custom-id',
        CardColorTheme.dark,
      );
      final second = gradientForCustomType(
        'my-custom-id',
        CardColorTheme.dark,
      );
      expect(first.top, second.top);
      expect(first.foreground, Colors.white);
      for (final bg in [first.top, first.mid, first.bottom]) {
        expect(contrast(first.foreground, bg), greaterThanOrEqualTo(4.5));
      }
    });

    test('两套主题真实渲染情况：副标题与底部行对比度 ≥ 4.5', () {
      // 副标题是 0.85 透明度的前景色、底部一行盖在底部暗角
      // （底部文字行处约 0.067 黑）上——两种情况都要 ≥ 4.5，
      // 不能只验不透明前景色对纯底色；四套主题都要验。
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      void checkRealRender(CardGradient g) {
        // 副标题：0.85 前景色叠在上档底色上。
        final sub = Color.alphaBlend(
          g.foreground.withValues(alpha: 0.85),
          g.top,
        );
        expect(contrast(sub, g.top), greaterThanOrEqualTo(4.5));
        // 底部行：下档先被暗角压暗，再叠 0.85 前景色文字。
        final dimmedBottom = Color.alphaBlend(
          Colors.black.withValues(alpha: 0.067),
          g.bottom,
        );
        final bottomText = Color.alphaBlend(
          g.foreground.withValues(alpha: 0.85),
          dimmedBottom,
        );
        expect(contrast(bottomText, dimmedBottom),
            greaterThanOrEqualTo(4.5));
      }

      for (final theme in CardColorTheme.values) {
        for (final typeId in types) {
          checkRealRender(gradientForType(typeId, theme));
        }
        // 自定义池 12 色同样逐档验算。
        for (var i = 0; i < 12; i++) {
          checkRealRender(
            gradientForCustomType('custom-seed-$i', theme),
          );
        }
      }
    });

    testWidgets('卡片圆角 24：外层容器与 InkWell 同圆角', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WalletCard(
              doc: fakeDoc(),
              typeName: '身份证',
              typeIcon: 'id_card',
            ),
          ),
        ),
      );
      // 外层卡片容器：唯一同时带圆角装饰与渐变的容器（光影层只有渐变、
      // 没有圆角装饰；裁剪层 ClipRRect 不是 Container）。
      final cardFinder = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).gradient != null &&
            (w.decoration as BoxDecoration).borderRadius != null,
      );
      expect(cardFinder, findsOneWidget);
      final card = tester.widget<Container>(cardFinder);
      final decoration = card.decoration as BoxDecoration;
      expect(decoration.borderRadius, BorderRadius.circular(24));
      final inkWell = tester.widget<InkWell>(find.byType(InkWell));
      expect(inkWell.borderRadius, BorderRadius.circular(24));
    });

    testWidgets('切换主题后卡片立即换色、不用重启', (tester) async {
      // 单例 notifier 会在测试间残留，测完复位回真实卡面。
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WalletCard(
              doc: fakeDoc(),
              typeName: '身份证',
              typeIcon: 'id_card',
            ),
          ),
        ),
      );
      // 真实卡面：标题白字、卡面深蓝实色。
      Text titleText() => tester.widget<Text>(find.text('身份证'));
      expect(titleText().style?.color, Colors.white);
      // 切到新版深色鲜明：仍是白字，卡面变宝蓝。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.vivid;
      await tester.pump();
      expect(titleText().style?.color, Colors.white);
      // 切到旧版深色 muted：仍是白字，卡面变回深海蓝。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.dark;
      await tester.pump();
      expect(titleText().style?.color, Colors.white);
      // 切到浅色：不重建页面，只改 notifier，标题应立刻变深字。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.light;
      await tester.pump();
      expect(
        titleText().style?.color,
        const Color(0xFF12263E),
      );
    });

    testWidgets('月光白：顶部 5px 点缀色细带＋图标用点缀色', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.moonwhite;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WalletCard(
              doc: fakeDoc(),
              typeName: '身份证',
              typeIcon: 'id_card',
            ),
          ),
        ),
      );
      // 顶部细色带：唯一高 5px、纯点缀色的容器（高光边是渐变、1/1.5px）。
      final strip = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.constraints?.maxHeight == 5 &&
            w.color == const Color(0xFF2563EB),
      );
      expect(strip, findsOneWidget);
      // 右上角小图标（20px）用点缀色，不是前景深字。
      final icon = find.byWidgetPredicate(
        (w) =>
            w is Icon &&
            w.size == 20 &&
            w.icon == Icons.badge_outlined,
      );
      expect(icon, findsOneWidget);
      expect(
        tester.widget<Icon>(icon).color,
        const Color(0xFF2563EB),
      );
      // 切回真实卡面：细色带消失（其他主题没有点缀色）。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await tester.pump();
      expect(strip, findsNothing);
    });

    testWidgets('新版深色质感更浓：顶部高光 1.5px，旧版 1px', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      // 顶部高光边：唯一带三段横向渐变、高度 1/1.5 的容器。
      Finder highlight(double height) => find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.constraints?.maxHeight == height &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).gradient is LinearGradient &&
                ((w.decoration as BoxDecoration).gradient as LinearGradient)
                        .colors
                        .length ==
                    3,
          );
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.vivid;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WalletCard(
              doc: fakeDoc(),
              typeName: '身份证',
              typeIcon: 'id_card',
            ),
          ),
        ),
      );
      expect(highlight(1.5), findsOneWidget);
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.dark;
      await tester.pump();
      expect(highlight(1.5), findsNothing);
      expect(highlight(1), findsOneWidget);
    });

    testWidgets('真实卡面有颗粒层、其他主题没有', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      // 颗粒是卡片里唯一的 CustomPaint（_GrainPainter 是私有类，
      // 这里按类型找）：颗粒层没有 child，InkWell 的水波纹 CustomPaint
      // 带 child，用 child == null 区分。
      Finder grain() => find.byWidgetPredicate(
            (w) => w is CustomPaint && w.child == null && w.painter != null,
          );
      Future<void> pumpCard() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WalletCard(
                doc: fakeDoc(),
                typeName: '身份证',
                typeIcon: 'id_card',
              ),
            ),
          ),
        );
      }

      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await pumpCard();
      expect(grain(), findsOneWidget);
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.vivid;
      await tester.pump();
      expect(grain(), findsNothing);
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.dark;
      await tester.pump();
      expect(grain(), findsNothing);
    });

    testWidgets('金属光泽有拉丝层、其他主题没有', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      // 拉丝层是卡片里唯一的 CustomPaint（_BrushedMetalPainter 是私有类，
      // 这里按类型找）：拉丝层没有 child，InkWell 的水波纹 CustomPaint
      // 带 child，用 child == null 区分（与颗粒层测试同法）。
      Finder brushed() => find.byWidgetPredicate(
            (w) => w is CustomPaint && w.child == null && w.painter != null,
          );
      Future<void> pumpCard() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WalletCard(
                doc: fakeDoc(),
                typeName: '身份证',
                typeIcon: 'id_card',
              ),
            ),
          ),
        );
      }

      CardColorThemeService.instance.notifier.value =
          CardColorTheme.metal;
      await pumpCard();
      expect(brushed(), findsOneWidget);
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.vivid;
      await tester.pump();
      expect(brushed(), findsNothing);
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await tester.pump();
      expect(brushed(), findsOneWidget); // 真实卡面是颗粒层，也是 CustomPaint
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.moonwhite;
      await tester.pump();
      expect(brushed(), findsNothing);
    });

    testWidgets('白底大色块：左侧 84px 饱和色块＋内容左移', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.colorblock;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WalletCard(
              doc: fakeDoc(),
              typeName: '身份证',
              typeIcon: 'id_card',
            ),
          ),
        ),
      );
      // 左侧色块：唯一宽 84px、纯点缀色的容器。
      final block = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.constraints?.maxWidth == 84 &&
            w.color == const Color(0xFF2563EB),
      );
      expect(block, findsOneWidget);
      // 内容左移：标题从色块右侧起（左 104），不是左 20。
      final titleLeft = tester.getTopLeft(find.text('身份证')).dx;
      expect(titleLeft, greaterThanOrEqualTo(100));
      // 右上角小图标（20px）用点缀色，不是前景深字。
      final icon = find.byWidgetPredicate(
        (w) =>
            w is Icon &&
            w.size == 20 &&
            w.icon == Icons.badge_outlined,
      );
      expect(icon, findsOneWidget);
      expect(
        tester.widget<Icon>(icon).color,
        const Color(0xFF2563EB),
      );
      // 切回真实卡面：色块消失（其他主题没有点缀色块）。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await tester.pump();
      expect(block, findsNothing);
      final titleLeftWallet = tester.getTopLeft(find.text('身份证')).dx;
      expect(titleLeftWallet, lessThan(100));
    });
  });
}
