import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/card_color_theme_service.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 卡片颜色主题（2026-11-25：设置里“卡片颜色”选项，八套保留、
/// 可切换：糖果亮渐变（默认）、月光白、白底大色块、金属光泽、真实卡面、
/// 新版深色鲜明、旧版深色 muted、浅色 pastel；持久化，不用重启）。
/// 绚彩与浓彩亮色已于 2026-11-25 14:01 按用户要求删掉。
void main() {
  final service = CardColorThemeService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service.notifier.value = CardColorTheme.wallet;
  });

  tearDown(() {
    service.notifier.value = CardColorTheme.wallet;
  });

  double contrast(Color fg, Color bg) {
    final l1 = fg.computeLuminance();
    final l2 = bg.computeLuminance();
    final hi = l1 > l2 ? l1 : l2;
    final lo = l1 > l2 ? l2 : l1;
    return (hi + 0.05) / (lo + 0.05);
  }

  group('CardColorThemeService 持久化', () {
    test('默认糖果亮渐变：盘里没有值时 load 后仍是 candy', () async {
      await service.load();
      expect(service.current, CardColorTheme.candy);
      expect(service.notifier.value, CardColorTheme.candy);
    });

    test('盘里存了非法值时 load 后回落到 candy', () async {
      SharedPreferences.setMockInitialValues({
        'card_color_theme': 'sepia',
      });
      await service.load();
      expect(service.current, CardColorTheme.candy);
    });

    test('盘里存了旧版 dark 时 load 后仍是 dark（旧版保留）', () async {
      SharedPreferences.setMockInitialValues({
        'card_color_theme': 'dark',
      });
      await service.load();
      expect(service.current, CardColorTheme.dark);
    });

    test('切换浅色后写盘、再 load（模拟重启）仍是浅色', () async {
      await service.load();
      await service.setTheme(CardColorTheme.light);
      expect(service.current, CardColorTheme.light);
      // 模拟重启：把内存里的值改回 wallet，再从盘里 load。
      service.notifier.value = CardColorTheme.wallet;
      await service.load();
      expect(service.current, CardColorTheme.light);
    });

    test('八档互相切换都写盘、重启后保持', () async {
      await service.load();
      for (final theme in CardColorTheme.values) {
        await service.setTheme(theme);
        service.notifier.value = CardColorTheme.wallet;
        await service.load();
        expect(service.current, theme);
      }
    });

    test('setTheme 会通知监听者（首页卡堆靠它立即换色）', () async {
      var notified = 0;
      void listener() => notified++;
      service.notifier.addListener(listener);
      addTearDown(() => service.notifier.removeListener(listener));
      await service.setTheme(CardColorTheme.light);
      expect(notified, 1);
      expect(service.current, CardColorTheme.light);
    });
  });

  group('八套主题的色值', () {
    test('默认就是糖果亮渐变：不传主题时取到 candy 版', () {
      final g = gradientForType('id_card');
      expect(g.top, const Color(0xFFBFDBFE));
      expect(g.foreground, const Color(0xFF0F2540));
    });

    test('新版深色鲜明色值不变', () {
      final g = gradientForType('id_card', CardColorTheme.vivid);
      expect(g.top, const Color(0xFF1958AC));
      expect(g.foreground, Colors.white);
    });

    test('旧版深色 muted 色值不变（存起来的版本）', () {
      final g = gradientForType('id_card', CardColorTheme.dark);
      expect(g.top, const Color(0xFF3D5A80));
      expect(g.bottom, const Color(0xFF22344E));
      expect(g.foreground, Colors.white);
    });

    test('浅色 pastel 色值不变', () {
      final g = gradientForType('id_card', CardColorTheme.light);
      expect(g.top, const Color(0xFFB7D9F5));
      expect(g.foreground, const Color(0xFF12263E));
    });

    test('月光白色值：近白底＋深字＋饱和亮色点缀', () {
      final g = gradientForType('id_card', CardColorTheme.moonwhite);
      expect(g.top, const Color(0xFFF3F6FA));
      expect(g.foreground, const Color(0xFF14202E));
      expect(g.accent, const Color(0xFF2563EB));
    });

    test('白底大色块色值：近白底＋深字＋饱和亮色块', () {
      final g = gradientForType('id_card', CardColorTheme.colorblock);
      expect(g.top, const Color(0xFFF2F7FC));
      expect(g.foreground, const Color(0xFF12263E));
      expect(g.accent, const Color(0xFF2563EB));
    });

    test('金属光泽色值：金属宝蓝实色，白字', () {
      final g = gradientForType('id_card', CardColorTheme.metal);
      expect(g.top, const Color(0xFF1D4ED8));
      expect(g.foreground, Colors.white);
    });

    test('金属光泽绿系顶档压深过（0.85 副标题保对比度）', () {
      final g =
          gradientForType('driver_license', CardColorTheme.metal);
      expect(g.top, const Color(0xFF047354));
      expect(g.foreground, Colors.white);
    });

    test('糖果亮渐变色值：天空糖果蓝，深字', () {
      final g = gradientForType('id_card', CardColorTheme.candy);
      expect(g.top, const Color(0xFFBFDBFE));
      expect(g.foreground, const Color(0xFF0F2540));
    });

    test('点缀色只月光白与白底大色块有：其他六套 accent 都是 null', () {
      for (final theme in CardColorTheme.values) {
        for (final typeId in [
          'id_card',
          'passport',
          'driver_license',
          'bank_card',
          'social_security',
          'household',
          'insurance',
        ]) {
          final g = gradientForType(typeId, theme);
          if (theme == CardColorTheme.moonwhite ||
              theme == CardColorTheme.colorblock) {
            expect(g.accent, isNotNull);
          } else {
            expect(g.accent, isNull);
          }
        }
        for (final g in customColorPalettes(theme)) {
          if (theme == CardColorTheme.moonwhite ||
              theme == CardColorTheme.colorblock) {
            expect(g.accent, isNotNull);
          } else {
            expect(g.accent, isNull);
          }
        }
      }
    });

    test('八套主题同一类型色值各不相同', () {
      for (final typeId in [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ]) {
        final tops = CardColorTheme.values
            .map((t) => gradientForType(typeId, t).top)
            .toSet();
        expect(tops.length, CardColorTheme.values.length);
        final foregrounds = CardColorTheme.values
            .map((t) => gradientForType(typeId, t).foreground)
            .toSet();
        // wallet、vivid 与 dark 都是白字，浅色是深字：前景色至少两种。
        expect(foregrounds.length, greaterThanOrEqualTo(2));
      }
    });

    test('设置页色块预览：每套主题四个色块各不相同', () {
      for (final theme in CardColorTheme.values) {
        final swatches = themeSwatches(theme);
        expect(swatches.length, 4);
        expect(swatches.toSet().length, 4);
      }
    });

    test('自定义配色池每套 12 色、上档各不相同', () {
      for (final theme in CardColorTheme.values) {
        final pool = customColorPalettes(theme);
        expect(pool.length, 12);
        expect(pool.map((g) => g.top).toSet().length, 12);
      }
    });

    test('自定义取色稳定：同一 id 两次取到同一色', () {
      for (final theme in CardColorTheme.values) {
        final a = gradientForCustomType('some-custom-type', theme);
        final b = gradientForCustomType('some-custom-type', theme);
        expect(a.top, b.top);
        expect(a.foreground, b.foreground);
      }
    });

    test('vivid 自定义池与 dark 池同色相、同顺序（只提饱和度）', () {
      final vividPool = customColorPalettes(CardColorTheme.vivid);
      final darkPool = customColorPalettes(CardColorTheme.dark);
      expect(vividPool.length, darkPool.length);
      for (var i = 0; i < vividPool.length; i++) {
        final v = HSLColor.fromColor(vividPool[i].top);
        final d = HSLColor.fromColor(darkPool[i].top);
        // 色相基本一致（允许 2 度浮动，十六进制取整会让近灰色的
        // 色相轻微漂移），饱和度更高。
        expect((v.hue - d.hue).abs(), lessThanOrEqualTo(2.0));
        expect(v.saturation, greaterThan(d.saturation));
      }
    });

    test('真实卡面渐变极克制：三档明度跨度 ≤ 0.08（接近实色）', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.wallet);
        final topLight = HSLColor.fromColor(g.top).lightness;
        final bottomLight = HSLColor.fromColor(g.bottom).lightness;
        expect(topLight - bottomLight, lessThanOrEqualTo(0.08));
      }
      for (final g in customColorPalettes(CardColorTheme.wallet)) {
        final topLight = HSLColor.fromColor(g.top).lightness;
        final bottomLight = HSLColor.fromColor(g.bottom).lightness;
        expect(topLight - bottomLight, lessThanOrEqualTo(0.08));
      }
    });

    test('wallet 自定义池与 vivid 池同色相、同顺序', () {
      final walletPool = customColorPalettes(CardColorTheme.wallet);
      final vividPool = customColorPalettes(CardColorTheme.vivid);
      expect(walletPool.length, vividPool.length);
      for (var i = 0; i < walletPool.length; i++) {
        final w = HSLColor.fromColor(walletPool[i].top);
        final v = HSLColor.fromColor(vividPool[i].top);
        // 允许 5 度浮动：wallet 是重调的实色深色调，十六进制取整
        // 加低明度会让色相漂移比 vivid→dark 的 2 度更大。
        final diff = (w.hue - v.hue).abs();
        expect(diff <= 5.0 || diff >= 355.0, isTrue);
      }
    });
  });

  group('新主题的属性（2026-11-25 第四版＋第五版）', () {
    test('月光白卡面是近白的：上档明度 ≥ 0.9', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.moonwhite);
        expect(HSLColor.fromColor(g.top).lightness,
            greaterThanOrEqualTo(0.9));
      }
      for (final g in customColorPalettes(CardColorTheme.moonwhite)) {
        expect(HSLColor.fromColor(g.top).lightness,
            greaterThanOrEqualTo(0.9));
      }
    });

    test('月光白点缀色是饱和亮色：HSL 饱和度 ≥ 0.65', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.moonwhite);
        expect(HSLColor.fromColor(g.accent!).saturation,
            greaterThanOrEqualTo(0.65));
      }
      for (final g in customColorPalettes(CardColorTheme.moonwhite)) {
        expect(HSLColor.fromColor(g.accent!).saturation,
            greaterThanOrEqualTo(0.65));
      }
    });

    test('金属光泽与糖果亮渐变不要低饱和/莫兰迪：上档 HSL 饱和度 ≥ 0.6', () {
      // 用户 2026-11-25 13:22 明确：不要莫兰迪、不要低饱和、不要灰调。
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final theme in [
        CardColorTheme.metal,
        CardColorTheme.candy,
      ]) {
        for (final typeId in types) {
          final g = gradientForType(typeId, theme);
          expect(HSLColor.fromColor(g.top).saturation,
              greaterThanOrEqualTo(0.6));
        }
        for (final g in customColorPalettes(theme)) {
          expect(HSLColor.fromColor(g.top).saturation,
              greaterThanOrEqualTo(0.6));
        }
      }
    });

    test('白底大色块卡面是近白的：上档明度 ≥ 0.9', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.colorblock);
        expect(HSLColor.fromColor(g.top).lightness,
            greaterThanOrEqualTo(0.9));
      }
      for (final g in customColorPalettes(CardColorTheme.colorblock)) {
        expect(HSLColor.fromColor(g.top).lightness,
            greaterThanOrEqualTo(0.9));
      }
    });

    test('白底大色块点缀色是饱和亮色：HSL 饱和度 ≥ 0.65', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.colorblock);
        expect(HSLColor.fromColor(g.accent!).saturation,
            greaterThanOrEqualTo(0.65));
      }
      for (final g in customColorPalettes(CardColorTheme.colorblock)) {
        expect(HSLColor.fromColor(g.accent!).saturation,
            greaterThanOrEqualTo(0.65));
      }
    });

    test('白底大色块与月光白底色不撞：同类型上档各不相同', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        expect(
          gradientForType(typeId, CardColorTheme.colorblock).top,
          isNot(gradientForType(typeId, CardColorTheme.moonwhite).top),
        );
      }
      final colorblockPool =
          customColorPalettes(CardColorTheme.colorblock);
      final moonwhitePool =
          customColorPalettes(CardColorTheme.moonwhite);
      for (var i = 0; i < colorblockPool.length; i++) {
        expect(colorblockPool[i].top, isNot(moonwhitePool[i].top));
      }
    });

    test('月光白设置页色块用点缀色：四个色块是饱和亮色、各不相同', () {
      final swatches = themeSwatches(CardColorTheme.moonwhite);
      expect(swatches.length, 4);
      expect(swatches.toSet().length, 4);
      for (final color in swatches) {
        expect(HSLColor.fromColor(color).saturation,
            greaterThanOrEqualTo(0.65));
      }
    });
  });

  group('八套主题对比度 ≥ 4.5（WCAG AA）', () {
    void checkGradient(CardGradient g) {
      for (final bg in [g.top, g.mid, g.bottom]) {
        expect(contrast(g.foreground, bg), greaterThanOrEqualTo(4.5));
      }
      final sub = Color.alphaBlend(
        g.foreground.withValues(alpha: 0.85),
        g.top,
      );
      expect(contrast(sub, g.top), greaterThanOrEqualTo(4.5));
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

    test('内置 7 类型 × 四套主题', () {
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
        for (final typeId in types) {
          checkGradient(gradientForType(typeId, theme));
        }
      }
    });

    test('自定义池 12 色 × 四套主题', () {
      for (final theme in CardColorTheme.values) {
        for (final g in customColorPalettes(theme)) {
          checkGradient(g);
        }
      }
    });

    test('真实卡面底部内阴影 0.14 下的底部行对比度 ≥ 4.5', () {
      // wallet 的底部内阴影比其他主题更深（黑 0.14、只压最下面一小段）：
      // 底部一行盖在压暗后的下档上也要 ≥ 4.5；底色越深白字对比度越高，
      // 这里按实际的 0.14 再验一遍。
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      for (final typeId in types) {
        final g = gradientForType(typeId, CardColorTheme.wallet);
        final dimmedBottom = Color.alphaBlend(
          Colors.black.withValues(alpha: 0.14),
          g.bottom,
        );
        final bottomText = Color.alphaBlend(
          g.foreground.withValues(alpha: 0.85),
          dimmedBottom,
        );
        expect(contrast(bottomText, dimmedBottom),
            greaterThanOrEqualTo(4.5));
      }
      for (final g in customColorPalettes(CardColorTheme.wallet)) {
        final dimmedBottom = Color.alphaBlend(
          Colors.black.withValues(alpha: 0.14),
          g.bottom,
        );
        final bottomText = Color.alphaBlend(
          g.foreground.withValues(alpha: 0.85),
          dimmedBottom,
        );
        expect(contrast(bottomText, dimmedBottom),
            greaterThanOrEqualTo(4.5));
      }
    });

    test('新主题按实际暗角验底部行对比度 ≥ 4.5', () {
      // 月光白、白底大色块与糖果亮渐变暗角 0.04（亮底配深字，
      // 暗角太深会吃对比度），金属光泽暗角 0.06；通用 checkGradient
      // 用 0.067 验，比实际更严，这里再按实际值验一遍。
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      const vignettes = {
        CardColorTheme.moonwhite: 0.04,
        CardColorTheme.colorblock: 0.04,
        CardColorTheme.candy: 0.04,
        CardColorTheme.metal: 0.06,
      };
      for (final entry in vignettes.entries) {
        final theme = entry.key;
        final alpha = entry.value;
        final gradients = [
          for (final typeId in types) gradientForType(typeId, theme),
          ...customColorPalettes(theme),
        ];
        for (final g in gradients) {
          final dimmedBottom = Color.alphaBlend(
            Colors.black.withValues(alpha: alpha),
            g.bottom,
          );
          final bottomText = Color.alphaBlend(
            g.foreground.withValues(alpha: 0.85),
            dimmedBottom,
          );
          expect(contrast(bottomText, dimmedBottom),
              greaterThanOrEqualTo(4.5));
        }
      }
    });
  });
}
