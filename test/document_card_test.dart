import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/card_color_theme_service.dart';
import 'package:id_wallet/services/ocr/validators.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:id_wallet/widgets/document_card.dart';

/// Luhn-valid test card number, generated at runtime (never a real number).
String _luhnValid16(String prefix15) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix15$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $prefix15');
}

final _cmbCard = _luhnValid16('622588012345100');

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
            fakeDoc(typeId: 'bank_card', number: _cmbCard)),
        '尾号${_cmbCard.substring(12)}',
      );
    });

    test('银行卡有银行名时副标题显示银行名', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'bank_card',
          number: _cmbCard,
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

    test('保险副标题显示保单名称，去掉全角括号段', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'insurance',
          expiryDate: DateTime(2026, 1, 31),
          fields: const {'policy_name': '机动车商业保险保险单（电子保单）'},
        )),
        '机动车商业保险保险单',
      );
    });

    test('保险副标题去掉半角括号段', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'insurance',
          fields: const {'policy_name': 'XX保险 (2025版)'},
        )),
        'XX保险',
      );
    });

    test('保险没有保单名称时回落到日期逻辑', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'insurance',
          expiryDate: DateTime(2026, 1, 31),
        )),
        '2026年1月31日',
      );
    });

    test('保险保单名称只有括号段时回落到日期逻辑', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'insurance',
          expiryDate: DateTime(2026, 1, 31),
          fields: const {'policy_name': '（电子保单）'},
        )),
        '2026年1月31日',
      );
    });

    test('非保险类型忽略保单名称字段，仍显示日期', () {
      expect(
        cardSubtitleFor(fakeDoc(
          expiryDate: DateTime(2028, 9, 8),
          fields: const {'policy_name': '机动车商业保险保险单（电子保单）'},
        )),
        '2028年9月8日',
      );
    });
  });

  testWidgets('卡片正面：左上角为类型名、副标题为尾号', (tester) async {
    final doc =
        fakeDoc(typeId: 'bank_card', number: _cmbCard);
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
    expect(find.text('尾号${_cmbCard.substring(12)}'), findsOneWidget);
  });

  testWidgets('银行卡有银行名时副标题显示银行名', (tester) async {
    final doc = fakeDoc(
      typeId: 'bank_card',
      number: _cmbCard,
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
    expect(find.text('尾号${_cmbCard.substring(12)}'), findsNothing);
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
      number: _cmbCard,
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
      number: _cmbCard,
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

    test('内置类型：三段同色系渐变、前景色对比度 ≥ 4.5（除实验室配色与徽章亮色外）', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      // 实验室配色上部是纯浅灰、下部是大色块（不是三段同色系渐变，
      // 上下两区用不同的前景色）；徽章亮色是扁平实色（三档基本
      // 相同、不分上下深浅）；纯色也是整张平色（三档同色）。
      // 三档各有专用测试，不走这条通用断言。
      for (final theme in CardColorTheme.values) {
        if (theme == CardColorTheme.colorlab ||
            theme == CardColorTheme.badge ||
            theme == CardColorTheme.solid) {
          continue;
        }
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

    test('实验室配色：上部浅灰、下部大色块、细色带与下部文字色齐全', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      final accents = <Color>{};
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.colorlab);
        expect(g.top, const Color(0xFFF2F2F2));
        expect(g.mid, const Color(0xFFF2F2F2));
        expect(g.foreground, const Color(0xFF141419));
        expect(g.accent, isNotNull);
        expect(g.stripe, isNotNull);
        expect(g.bottomForeground, isNotNull);
        accents.add(g.accent!);
      }
      // 7 个内置类型的大色块各不相同。
      expect(accents.length, types.length);
      // 自定义池是参考图的 8 款，细色带与下部文字色也齐全。
      final pool = customColorPalettes(CardColorTheme.colorlab);
      expect(pool.length, 8);
      for (final g in pool) {
        expect(g.top, const Color(0xFFF2F2F2));
        expect(g.stripe, isNotNull);
        expect(g.bottomForeground, isNotNull);
      }
      expect(pool.map((g) => g.accent).toSet().length, 8);
    });

    test('徽章亮色：扁平实色（三档基本相同）、前景色对比度 ≥ 4.5', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      final tops = <Color>{};
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.badge);
        // 实色感：三档明度跨度 ≤ 0.04（亮蓝下档提亮 2%，明度差约
        // 0.031，肉眼仍是平色）。
        final topLight = HSLColor.fromColor(g.top).lightness;
        final bottomLight = HSLColor.fromColor(g.bottom).lightness;
        expect((topLight - bottomLight).abs(), lessThanOrEqualTo(0.04));
        for (final bg in [g.top, g.mid, g.bottom]) {
          expect(contrast(g.foreground, bg), greaterThanOrEqualTo(4.5));
        }
        tops.add(g.top);
      }
      expect(tops.length, types.length);
      final pool = customColorPalettes(CardColorTheme.badge);
      expect(pool.length, 21);
      expect(pool.map((g) => g.top).toSet().length, 21);
    });

    test('保险不再是旧版亮紫/烟紫：淡紫、浅底深字（2026-11-25 改亮版）', () {
      final g = gradientForType('insurance', CardColorTheme.light);
      expect(g.top, const Color(0xFFE7D2F6));
      expect(g.bottom, const Color(0xFFCEA2E4));
      expect(g.foreground, const Color(0xFF2C1E3A));
    });

    test('保险新版深色鲜明：艳紫、深底白字', () {
      final g = gradientForType('insurance', CardColorTheme.vivid);
      expect(g.top, const Color(0xFF9926A0));
      expect(g.bottom, const Color(0xFF551558));
      expect(g.foreground, Colors.white);
    });

    test('保险实验室配色默认：不传主题取到 colorlab 版', () {
      final g = gradientForType('insurance');
      expect(g.top, const Color(0xFFF2F2F2));
      expect(g.foreground, const Color(0xFF141419));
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
        CardColorTheme.vivid,
      );
      final second = gradientForCustomType(
        'my-custom-id',
        CardColorTheme.vivid,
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
        // 实验室配色下部大色块用另一套前景色（bottomForeground，
        // 白字或深字）；其他主题与上部前景色一致。
        final bottomFg = g.bottomForeground ?? g.foreground;
        final bottomText = Color.alphaBlend(
          bottomFg.withValues(alpha: 0.85),
          dimmedBottom,
        );
        expect(contrast(bottomText, dimmedBottom),
            greaterThanOrEqualTo(4.5));
      }

      for (final theme in CardColorTheme.values) {
        for (final typeId in types) {
          checkRealRender(gradientForType(typeId, theme));
        }
        // 自定义池逐档验算（各套池子长度不同：实验室/纯色 8 色、
        // 徽章 21 色、其余 12 色）。
        for (final g in customColorPalettes(theme)) {
          checkRealRender(g);
        }
      }
    });

    testWidgets('卡片圆角 24：外层容器与 InkWell 同圆角', (tester) async {
      // 默认是实验室配色：外层容器是纯色底、没有渐变，定位器按
      // “带圆角装饰与渐变”找会找不到；先切到真实卡面再测圆角。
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
      // 切到实验室配色：标题变深字，卡面变浅灰＋大色块。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.colorlab;
      await tester.pump();
      expect(
        titleText().style?.color,
        const Color(0xFF141419),
      );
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

    testWidgets('新版深色质感更浓：顶部高光 1.5px，其他主题 1px', (tester) async {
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
          CardColorTheme.light;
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
          CardColorTheme.light;
      await tester.pump();
      expect(grain(), findsNothing);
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

    testWidgets('实验室配色：下部大色块＋6px 细色带＋下部白字', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.colorlab;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WalletCard(
              doc: fakeDoc(
                number: _cmbCard,
                expiryDate: DateTime(2028, 9, 8),
              ),
              typeName: '身份证',
              typeIcon: 'id_card',
            ),
          ),
        ),
      );
      // 细色带：唯一高 6px、纯橙红色带的容器（身份证是 04 款）。
      final stripe = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.constraints?.maxHeight == 6 &&
            w.color == const Color(0xFFFE5417),
      );
      expect(stripe, findsOneWidget);
      // 下部大色块区：高 78px、从取准的亮蓝渐变到压深后的下档。
      final zone = find.byWidgetPredicate(
        (w) {
          if (w is! Container) return false;
          if (w.constraints?.maxHeight != 78) return false;
          final decoration = w.decoration;
          if (decoration is! BoxDecoration) return false;
          final gradient = decoration.gradient;
          if (gradient is! LinearGradient) return false;
          return gradient.colors.length == 2 &&
              gradient.colors.first == const Color(0xFF557EF2) &&
              gradient.colors.last == const Color(0xFF405EB6);
        },
      );
      expect(zone, findsOneWidget);
      // 下部一行（号码）在大色块上，用白字 0.85，不是上部深字。
      final number =
          find.text('622${'•' * 9}${_cmbCard.substring(12)}');
      expect(number, findsOneWidget);
      expect(
        tester.widget<Text>(number).style?.color,
        Colors.white.withValues(alpha: 0.85),
      );
      // 上部标题仍是深字。
      expect(
        tester.widget<Text>(find.text('身份证')).style?.color,
        const Color(0xFF141419),
      );
      // 切回真实卡面：细色带与色块区消失。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await tester.pump();
      expect(stripe, findsNothing);
      expect(zone, findsNothing);
    });

    testWidgets('徽章亮色：扁平实色卡面，标题用深字', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.badge;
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
      // 卡面是亮蓝实色（上档取准的 #009DFA）：外层容器的三段渐变
      // 颜色就是三档实色值。
      final card = find.byWidgetPredicate(
        (w) {
          if (w is! Container) return false;
          final decoration = w.decoration;
          if (decoration is! BoxDecoration) return false;
          final gradient = decoration.gradient;
          if (gradient is! LinearGradient) return false;
          return gradient.colors.first == const Color(0xFF009DFA);
        },
      );
      expect(card, findsOneWidget);
      // 标题用深字（亮蓝配深字）。
      expect(
        tester.widget<Text>(find.text('身份证')).style?.color,
        const Color(0xFF141419),
      );
    });

    testWidgets('徽章亮色：卡面上有 5 枚小碎片，换主题后消失', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.badge;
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
      // 小碎片层在，画的是身份证那套（5 枚，四种形状齐全）。
      final confetti = find.byKey(const ValueKey('badge-confetti'));
      expect(confetti, findsOneWidget);
      final painter =
          tester.widget<CustomPaint>(confetti).painter;
      expect(painter, isNotNull);
      // 小碎片不压文字：标题与号码都在碎片层之上（后出现的兄弟节点）。
      expect(find.text('身份证'), findsOneWidget);
      // 切回真实卡面：碎片层消失。
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.wallet;
      await tester.pump();
      expect(confetti, findsNothing);
    });

    testWidgets('徽章亮色：方块是方正直角、波浪条端头平切（像素级，v6）',
        (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.badge;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: const ValueKey('capture'),
              child: WalletCard(
                doc: fakeDoc(),
                typeName: '身份证',
                typeIcon: 'id_card',
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 碎片层基本盖满整张卡（卡 800×200，层有 1px 内缩）；像素坐标
      // 按实测尺寸与左上角换算。
      final confettiSize =
          tester.getSize(find.byKey(const ValueKey('badge-confetti')));
      expect(confettiSize.width, closeTo(800, 2));
      expect(confettiSize.height, closeTo(200, 2));
      final confettiTopLeft =
          tester.getTopLeft(find.byKey(const ValueKey('badge-confetti')));
      final origin =
          tester.getTopLeft(find.byKey(const ValueKey('capture')));

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('capture')),
      );
      final image =
          await tester.runAsync(() => boundary.toImage(pixelRatio: 1.0));
      expect(image, isNotNull);
      final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      expect(bytes, isNotNull);
      final data = bytes!;
      // 入参是碎片层内坐标（左上角为原点）；向下取整取像素格，
      // 调用方按像素中心（.5 坐标）给值以精确命中目标像素。
      // Color.red 已弃用，用 .r 换算。
      int redOf(Color c) => (c.r * 255.0).round().clamp(0, 255);
      Color pixelAt(double lx, double ly) {
        final x = (confettiTopLeft.dx + lx - origin.dx).floor();
        final y = (confettiTopLeft.dy + ly - origin.dy).floor();
        final offset = (y * image!.width + x) * 4;
        return Color.fromARGB(
          data.getUint8(offset + 3),
          data.getUint8(offset),
          data.getUint8(offset + 1),
          data.getUint8(offset + 2),
        );
      }

      // 身份证这套碎片（badgeConfettiForType('id_card')）：
      // 槽 1 是亮黄方块（中心 0.07w, 0.44h，边长 15，转 18°）；
      // 槽 2 是浅蓝波浪条（中心 0.93w, 0.56h，高 26，转 -8°）。
      final w = confettiSize.width;
      final h = confettiSize.height;
      // ① 方块右上角顶点 = 中心 + (9.45, -4.81)：取顶点沿指向
      // 方块中心的对角线（方向约 (-0.89, 0.45)）向内 0.8px 处的
      // 像素中心——直角时该像素约 85% 被亮黄覆盖（r≈208），旧
      // 0.2×边长圆角会把顶点附近 0.88px 都切掉、只剩约 15%
      // 覆盖（r≈41）。
      final tileCx = 0.07 * w;
      final tileCy = 0.44 * h;
      final cornerX = tileCx + 9.45;
      final cornerY = tileCy - 4.81;
      expect(redOf(pixelAt(cornerX - 0.89 * 0.8, cornerY + 0.45 * 0.8)),
          greaterThan(150));
      // 顶点外 2px 是底色（确认取到了真正的角，不是整片黄）。
      expect(redOf(pixelAt(tileCx + 11.23, tileCy - 5.71)), lessThan(60));
      // ② 波浪条顶端起点 = 中心 + (-1.81, -12.87)，切线方向
      // (0.827, 0.561)：沿切线向外 1.5px 处，平切时是底色；
      // 圆头会多出一个半径 2.25 的半圆、是浅蓝。
      final waveCx = 0.93 * w;
      final waveCy = 0.56 * h;
      final endX = waveCx - 1.81;
      final endY = waveCy - 12.87;
      expect(redOf(pixelAt(endX - 0.827 * 1.5, endY - 0.561 * 1.5)),
          lessThan(60));
      // 对照：起点向内 1px 在笔画内，两种帽都是浅蓝（r≈181）。
      expect(redOf(pixelAt(endX + 0.827, endY + 0.561)), greaterThan(100));
    });

    testWidgets('纯色：整张平色卡面，标题用白字', (tester) async {
      addTearDown(() {
        CardColorThemeService.instance.notifier.value =
            CardColorTheme.wallet;
      });
      CardColorThemeService.instance.notifier.value =
          CardColorTheme.solid;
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
      // 卡面是压深后的亮蓝纯色：三段同色。
      final card = find.byWidgetPredicate(
        (w) {
          if (w is! Container) return false;
          final decoration = w.decoration;
          if (decoration is! BoxDecoration) return false;
          final gradient = decoration.gradient;
          if (gradient is! LinearGradient) return false;
          return gradient.colors.every(
              (c) => c == const Color(0xFF405EB6));
        },
      );
      expect(card, findsOneWidget);
      // 标题用白字。
      expect(
        tester.widget<Text>(find.text('身份证')).style?.color,
        Colors.white,
      );
      // 纯色没有小碎片层（碎片只徽章亮色有）。
      expect(
        find.byKey(const ValueKey('badge-confetti')),
        findsNothing,
      );
    });
  });
}
