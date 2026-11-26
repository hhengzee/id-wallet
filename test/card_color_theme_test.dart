import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/card_color_theme_service.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 卡片颜色主题（2026-11-25：设置里“卡片颜色”选项，八套保留、
/// 可切换：实验室配色（默认）、月光白、白底大色块、真实卡面、
/// 新版深色鲜明、浅色 pastel、纯色、徽章亮色；
/// 持久化，不用重启）。
/// 绚彩与浓彩亮色已于 2026-11-25 14:01 按用户要求删掉；
/// 金属光泽、糖果亮渐变、深色·柔和已于 2026-11-25 17:18
/// 按用户要求删掉，默认改成实验室配色。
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
    test('默认实验室配色：盘里没有值时 load 后仍是 colorlab', () async {
      await service.load();
      expect(service.current, CardColorTheme.colorlab);
      expect(service.notifier.value, CardColorTheme.colorlab);
    });

    test('盘里存了非法值时 load 后回落到 colorlab', () async {
      SharedPreferences.setMockInitialValues({
        'card_color_theme': 'sepia',
      });
      await service.load();
      expect(service.current, CardColorTheme.colorlab);
    });

    test('盘里存了已删三档的旧值时 load 后回落到 colorlab', () async {
      // 用户 2026-11-25 17:18 删掉 metal/candy/dark，默认改成 colorlab：
      // 旧盘里还存着这三档的设备，启动时自动回落，不卡在非法值上。
      for (final oldValue in ['metal', 'candy', 'dark']) {
        SharedPreferences.setMockInitialValues({
          'card_color_theme': oldValue,
        });
        await service.load();
        expect(service.current, CardColorTheme.colorlab);
      }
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
    test('默认就是实验室配色：不传主题时取到 colorlab 版', () {
      final g = gradientForType('id_card');
      expect(g.top, const Color(0xFFF2F2F2));
      expect(g.foreground, const Color(0xFF141419));
    });

    test('新版深色鲜明色值不变', () {
      final g = gradientForType('id_card', CardColorTheme.vivid);
      expect(g.top, const Color(0xFF1958AC));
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

    test('点缀色只月光白、白底大色块与实验室配色有：其他五套 accent 都是 null', () {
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
              theme == CardColorTheme.colorblock ||
              theme == CardColorTheme.colorlab) {
            expect(g.accent, isNotNull);
          } else {
            expect(g.accent, isNull);
          }
        }
        for (final g in customColorPalettes(theme)) {
          if (theme == CardColorTheme.moonwhite ||
              theme == CardColorTheme.colorblock ||
              theme == CardColorTheme.colorlab) {
            expect(g.accent, isNotNull);
          } else {
            expect(g.accent, isNull);
          }
        }
      }
    });

    test('细色带与下部文字色只实验室配色有：其他七套都是 null', () {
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
          if (theme == CardColorTheme.colorlab) {
            expect(g.stripe, isNotNull);
            expect(g.bottomForeground, isNotNull);
          } else {
            expect(g.stripe, isNull);
            expect(g.bottomForeground, isNull);
          }
        }
        for (final g in customColorPalettes(theme)) {
          if (theme == CardColorTheme.colorlab) {
            expect(g.stripe, isNotNull);
            expect(g.bottomForeground, isNotNull);
          } else {
            expect(g.stripe, isNull);
            expect(g.bottomForeground, isNull);
          }
        }
      }
    });

    test('实验室配色色值：上部浅灰＋亮蓝大色块＋橙红细带，下部白字', () {
      final g = gradientForType('id_card', CardColorTheme.colorlab);
      expect(g.top, const Color(0xFFF2F2F2));
      expect(g.mid, const Color(0xFFF2F2F2));
      expect(g.bottom, const Color(0xFF405EB6));
      expect(g.foreground, const Color(0xFF141419));
      expect(g.accent, const Color(0xFF557EF2));
      expect(g.stripe, const Color(0xFFFE5417));
      expect(g.bottomForeground, Colors.white);
    });

    test('实验室配色蓝、红两款下档压深过（白字 0.85 保对比度）', () {
      final blue = gradientForType('id_card', CardColorTheme.colorlab);
      expect(blue.accent, const Color(0xFF557EF2));
      expect(blue.bottom, const Color(0xFF405EB6));
      final red = gradientForType('passport', CardColorTheme.colorlab);
      expect(red.accent, const Color(0xFFF73A2C));
      expect(red.bottom, const Color(0xFFB92C21));
    });

    test('徽章亮色色值：亮蓝实色，深字', () {
      final g = gradientForType('id_card', CardColorTheme.badge);
      expect(g.top, const Color(0xFF009DFA));
      expect(g.bottom, const Color(0xFF0FA2FB));
      expect(g.foreground, const Color(0xFF141419));
    });

    test('徽章亮色绿压深过（白字 0.85 保对比度）', () {
      final green =
          gradientForType('driver_license', CardColorTheme.badge);
      expect(green.top, const Color(0xFF00721F));
      expect(green.foreground, Colors.white);
    });

    test('徽章亮色字色按照片里各徽章上方小字的颜色', () {
      // 图上字色直接用的档：绿徽章白字、深蓝徽章亮黄字、紫徽章白字。
      expect(
        gradientForType('driver_license', CardColorTheme.badge).foreground,
        Colors.white,
      );
      expect(
        gradientForType('bank_card', CardColorTheme.badge).foreground,
        const Color(0xFFDED40D),
      );
      expect(
        gradientForType('insurance', CardColorTheme.badge).foreground,
        Colors.white,
      );
      // 图上字色直接用不上、取同色相最接近达标色的档：
      // 亮蓝白字（2.77）只能改深字；亮红荧光黄绿字（2.71）提亮到
      // 淡黄绿；青蓝浅粉字（4.31）微提亮；亮黄绿字（2.93）压深到墨绿。
      expect(
        gradientForType('id_card', CardColorTheme.badge).foreground,
        const Color(0xFF141419),
      );
      expect(
        gradientForType('passport', CardColorTheme.badge).foreground,
        const Color(0xFFFFFA92),
      );
      expect(
        gradientForType('social_security', CardColorTheme.badge).foreground,
        const Color(0xFFFCF7FE),
      );
      expect(
        gradientForType('household', CardColorTheme.badge).foreground,
        const Color(0xFF364400),
      );
    });

    test('徽章亮色自定义池字色也按照片小字颜色', () {
      final pool = customColorPalettes(CardColorTheme.badge);
      // 池子顺序：照片 12 色在前，彩带 9 色在后。
      expect(pool[2].foreground, const Color(0xFF364400)); // 亮黄
      expect(pool[5].foreground, const Color(0xFFFCF7FE)); // 青蓝
      expect(pool[6].foreground, const Color(0xFF08262F)); // 荧光绿
      expect(pool[9].foreground, const Color(0xFFDED40D)); // 深蓝
      expect(pool[10].foreground, const Color(0xFFFFFA92)); // 亮红
      expect(pool[11].foreground, const Color(0xFF6C2E08)); // 浅黄
    });

    test('徽章亮色小碎片：每种证件 5 枚，四种形状齐全、个头小、散布全卡', () {
      // 与底色对比度（画笔跳过 < 1.10 的碎片）。
      double contrast(Color a, Color b) {
        final l1 = a.computeLuminance();
        final l2 = b.computeLuminance();
        final hi = l1 > l2 ? l1 : l2;
        final lo = l1 > l2 ? l2 : l1;
        return (hi + 0.05) / (lo + 0.05);
      }

      // 七档底色与碎片色都明确定义的类型：逐档验算对比度。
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
        final pieces = badgeConfettiForType(typeId);
        expect(pieces.length, 5);
        // 四种形状每档都要有（照片里是圆点、方块、竖波浪、弯钩四种，
        // 不是一种形状反复用）。
        expect(
          pieces.map((p) => p.shape).toSet(),
          BadgeConfettiShape.values.toSet(),
        );
        // 个头：按特写照片放大近一倍（v5：圆点 11、方块 15、
        // 波浪条 26、弯钩 14；卡宽约 380px，最大 26px ≈ 7%），
        // 上限各留 1px 余量。
        const maxSizeByShape = {
          BadgeConfettiShape.dot: 12.0,
          BadgeConfettiShape.tile: 16.0,
          BadgeConfettiShape.wave: 27.0,
          BadgeConfettiShape.loop: 15.0,
        };
        final bg = gradientForType(typeId, CardColorTheme.badge).top;
        for (final p in pieces) {
          expect(p.size, greaterThan(0));
          expect(p.size, lessThanOrEqualTo(maxSizeByShape[p.shape]!));
          // 位置散布全卡：不压标题行（y < 0.28）与底部号码行（y > 0.78），
          // 横向贴近边缘。
          expect(p.y, greaterThanOrEqualTo(0.28));
          expect(p.y, lessThanOrEqualTo(0.78));
          expect(p.x, greaterThanOrEqualTo(0.05));
          expect(p.x, lessThanOrEqualTo(0.95));
          // 与底色对比度：每枚都应与自己卡面底色反差明显
          // （照片里每块徽章上的小碎片本来就跟底色反差明显；
          // 最低 1.55，身份证绿碎片）。
          expect(contrast(p.color, bg), greaterThanOrEqualTo(1.5));
        }
        // 散布全卡不只中间带：纵向从标题下方跨到接近底部，
        // 横向从左缘跨到右缘。
        final ys = pieces.map((p) => p.y);
        final xs = pieces.map((p) => p.x);
        final minY = ys.reduce((a, b) => a < b ? a : b);
        final maxY = ys.reduce((a, b) => a > b ? a : b);
        expect(minY, lessThanOrEqualTo(0.35));
        expect(maxY, greaterThanOrEqualTo(0.70));
        expect(maxY - minY, greaterThanOrEqualTo(0.35));
        expect(xs.reduce((a, b) => a < b ? a : b), lessThanOrEqualTo(0.10));
        expect(xs.reduce((a, b) => a > b ? a : b), greaterThanOrEqualTo(0.85));
      }
      // 形状分配按类型轮换：各档不完全相同。
      final idShapes =
          badgeConfettiForType('id_card').map((p) => p.shape).toList();
      final passportShapes =
          badgeConfettiForType('passport').map((p) => p.shape).toList();
      expect(passportShapes, isNot(idShapes));
      // 户口本：真实 typeId 'household' 归一化到配色表
      // 'household_register' 键，拿到的碎片（颜色、形状、位置、大小）
      // 必须与 'household_register' 完全一致，不再按 id 哈希轮用。
      final householdPieces = badgeConfettiForType('household');
      final householdRegisterPieces =
          badgeConfettiForType('household_register');
      expect(householdPieces.length, 5);
      for (var i = 0; i < householdPieces.length; i++) {
        expect(householdPieces[i].color, householdRegisterPieces[i].color);
        expect(householdPieces[i].shape, householdRegisterPieces[i].shape);
        expect(householdPieces[i].x, householdRegisterPieces[i].x);
        expect(householdPieces[i].y, householdRegisterPieces[i].y);
        expect(householdPieces[i].size, householdRegisterPieces[i].size);
      }
      // 换掉的两枚几乎看不见的碎片（用户 2026-11-25 指出后重配）：
      // 身份证右上角圆点原亮蓝仅 1.11，换成图里取样的白；
      // 户口本两枚浅蓝仅 1.14，换成图里取样的绿与橙红。
      // 逐枚 ≥ 1.5 已由上面循环断言，这里只验身份证圆点确是白。
      final idBg = gradientForType('id_card', CardColorTheme.badge).top;
      final idDot = badgeConfettiForType('id_card').firstWhere(
        (p) => p.shape == BadgeConfettiShape.dot,
      );
      expect(idDot.color, const Color(0xFFFFFFFF));
      expect(contrast(idDot.color, idBg), greaterThanOrEqualTo(1.5));
      // 户口本与自定义类型按 id 哈希轮用七套组合，都是 5 枚、
      // 四种形状齐全。
      for (final typeId in ['household', 'household_register']) {
        final pieces = badgeConfettiForType(typeId);
        expect(pieces.length, 5);
        expect(
          pieces.map((p) => p.shape).toSet(),
          BadgeConfettiShape.values.toSet(),
        );
      }
      final custom = badgeConfettiForType('some-custom-type');
      expect(custom.length, 5);
      expect(
        custom.map((p) => p.shape).toSet(),
        BadgeConfettiShape.values.toSet(),
      );
    });

    test('小碎片中心线：竖波浪与圈形弯钩的几何特征', () {
      double pathLength(List<Offset> pts) {
        var total = 0.0;
        for (var i = 1; i < pts.length; i++) {
          total += (pts[i] - pts[i - 1]).distance;
        }
        return total;
      }

      // 竖向波浪条：站着的小“~”——y 从上到下单调递增，x 在 0 附近
      // 来回摆动（一个完整正弦周期，正负各半、变号一次），首尾 x 近 0，
      // 横向振幅 0.18 * height。
      final wave = confettiWaveCenterline(26);
      expect(wave.length, greaterThanOrEqualTo(10));
      for (var i = 1; i < wave.length; i++) {
        expect(wave[i].dy, greaterThan(wave[i - 1].dy));
      }
      var signChanges = 0;
      var lastSign = 0;
      for (final p in wave) {
        final s = p.dx.abs() > 0.5 ? p.dx.sign.toInt() : 0;
        if (s != 0 && lastSign != 0 && s != lastSign) signChanges++;
        if (s != 0) lastSign = s;
      }
      expect(signChanges, 1);
      expect(wave.first.dx.abs(), lessThan(0.5));
      expect(wave.last.dx.abs(), lessThan(0.5));
      final maxWaveX =
          wave.map((p) => p.dx.abs()).reduce((a, b) => a > b ? a : b);
      expect(maxWaveX, closeTo(0.18 * 26, 0.5));
      expect(wave.last.dy - wave.first.dy, closeTo(26, 0.01));

      // 圈形弯钩：粗笔画“6”/麻花形——小圈扫 300° 再向外卷一条尾巴
      // （每步 0.12 * size、方向每步转 18°、共 5 步）：路径总长远大于
      // 首尾直线距离（近闭环加尾巴），圈半径 0.30 * size；尾巴偏离
      // 圈终点切线直线超过 0.2 * size，是卷出去的不是直的。
      final loop = confettiLoopCenterline(14);
      expect(loop.length, greaterThanOrEqualTo(20));
      final loopLen = pathLength(loop);
      final loopEndToEnd = (loop.last - loop.first).distance;
      expect(loopLen, greaterThan(1.3 * loopEndToEnd));
      expect(loopEndToEnd, lessThan(0.6 * loopLen));
      // 圈的部分：前 21 个点到原点的距离都是 0.30 * size。
      for (var i = 0; i <= 20; i++) {
        expect(loop[i].distance, closeTo(0.30 * 14, 0.01));
      }
      // 尾巴向外：末点离原点比圈半径远。
      expect(loop.last.distance, greaterThan(0.30 * 14));
      // 尾巴向外卷：末点偏离圈终点切线直线。
      final endAngle = (-90 + 300) * pi / 180;
      final tangent = Offset(-sin(endAngle), cos(endAngle));
      final normal = Offset(-tangent.dy, tangent.dx);
      final tailVec = loop.last - loop[20];
      expect(
        (tailVec.dx * normal.dx + tailVec.dy * normal.dy).abs(),
        greaterThan(0.2 * 14),
      );
    });

    test('徽章亮色小碎片色取自照片，彩带色进自定义池', () {
      final pool = customColorPalettes(CardColorTheme.badge);
      expect(pool.length, 21);
      // 池子后 9 个是彩带色：亮蓝、亮黄、橙红、紫、绿、青蓝、橙、粉、浅蓝。
      const streamerTops = [
        Color(0xFF0095E9),
        Color(0xFFF4DF00),
        Color(0xFFAD3A1D),
        Color(0xFF82259E),
        Color(0xFF276B20),
        Color(0xFF379EFB),
        Color(0xFFFF7131),
        Color(0xFFFAD3EE),
        Color(0xFFB5DDFF),
      ];
      for (var i = 0; i < streamerTops.length; i++) {
        expect(pool[12 + i].top, streamerTops[i]);
      }
      // 每种证件的彩带色都在彩带色集合里。
      final streamerColors = <Color>{
        const Color(0xFF0095E9),
        const Color(0xFFF4DF00),
        const Color(0xFFE64E25),
        const Color(0xFF82259E),
        const Color(0xFF338729),
        const Color(0xFF379EFB),
        const Color(0xFFFF7131),
        const Color(0xFFFAD3EE),
        const Color(0xFFB5DDFF),
        Colors.white,
      };
      for (final typeId in [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ]) {
        for (final p in badgeConfettiForType(typeId)) {
          expect(streamerColors.contains(p.color), isTrue);
        }
      }
    });

    test('纯色主题色值：实验室配色大色块色做整张纯色', () {
      // 蓝、红两款用压深后的下档色，其余用取样色；字色与实验室配色
      // 下部字色一致。
      final blue = gradientForType('id_card', CardColorTheme.solid);
      expect(blue.top, const Color(0xFF405EB6));
      expect(blue.mid, const Color(0xFF405EB6));
      expect(blue.bottom, const Color(0xFF405EB6));
      expect(blue.foreground, Colors.white);
      final red = gradientForType('passport', CardColorTheme.solid);
      expect(red.top, const Color(0xFFB92C21));
      expect(red.foreground, Colors.white);
      expect(
        gradientForType('driver_license', CardColorTheme.solid).top,
        const Color(0xFFDDF977),
      );
      expect(
        gradientForType('bank_card', CardColorTheme.solid).top,
        const Color(0xFFA785FE),
      );
      expect(
        gradientForType('social_security', CardColorTheme.solid).top,
        const Color(0xFF45B4FC),
      );
      expect(
        gradientForType('household', CardColorTheme.solid).top,
        const Color(0xFFFEE717),
      );
      expect(
        gradientForType('insurance', CardColorTheme.solid).top,
        const Color(0xFFFF7131),
      );
      // 纯色没有浅灰上部与细色带。
      for (final typeId in [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ]) {
        final g = gradientForType(typeId, CardColorTheme.solid);
        expect(g.stripe, isNull);
        expect(g.bottomForeground, isNull);
      }
      // 自定义池是同一 8 款。
      final pool = customColorPalettes(CardColorTheme.solid);
      expect(pool.length, 8);
      expect(pool.map((g) => g.top).toSet().length, 8);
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
        // wallet 与 vivid 都是白字，浅色是深字：前景色至少两种。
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

    test('自定义配色池：实验室/纯色 8 色、徽章 21 色、其余 12 色，代表色各不相同',
        () {
      for (final theme in CardColorTheme.values) {
        final pool = customColorPalettes(theme);
        if (theme == CardColorTheme.colorlab ||
            theme == CardColorTheme.solid) {
          // 实验室配色就是参考图的 8 款，按 8 款循环；
          // 纯色是同一 8 款的大色块色做纯色。
          expect(pool.length, 8);
        } else if (theme == CardColorTheme.badge) {
          // 徽章亮色：照片 12 色＋彩带 9 色。
          expect(pool.length, 21);
        } else {
          expect(pool.length, 12);
        }
        // 代表色：实验室配色用点缀色（大色块色），其他套用上档；
        // 实验室配色 8 款的上档都是浅灰，靠点缀色区分。
        expect(
          pool.map((g) => g.accent ?? g.top).toSet().length,
          pool.length,
        );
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

    test('内置 7 类型 × 除实验室配色外的七套主题', () {
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      // 实验室配色下部大色块用另一套前景色（bottomForeground），
      // 不走通用 checkGradient，见下面专用的实验室配色对比度测试。
      for (final theme in CardColorTheme.values) {
        if (theme == CardColorTheme.colorlab) continue;
        for (final typeId in types) {
          checkGradient(gradientForType(typeId, theme));
        }
      }
    });

    test('自定义池 × 除实验室配色外的七套主题', () {
      for (final theme in CardColorTheme.values) {
        if (theme == CardColorTheme.colorlab) continue;
        for (final g in customColorPalettes(theme)) {
          checkGradient(g);
        }
      }
    });

    test('实验室配色对比度 ≥ 4.5：上部深字配浅灰，下部按色块配白字/深字', () {
      // 实验室配色上下两区用不同的前景色：上部浅灰用 foreground
      // （深字），下部大色块用 bottomForeground（白字或深字）；
      // 下部一行是 0.85 透明度文字，盖在暗角 0.04 压暗后的下档上。
      const types = [
        'id_card',
        'passport',
        'driver_license',
        'bank_card',
        'social_security',
        'household',
        'insurance',
      ];
      void checkColorlab(CardGradient g) {
        for (final bg in [g.top, g.mid]) {
          expect(contrast(g.foreground, bg), greaterThanOrEqualTo(4.5));
        }
        final sub = Color.alphaBlend(
          g.foreground.withValues(alpha: 0.85),
          g.top,
        );
        expect(contrast(sub, g.top), greaterThanOrEqualTo(4.5));
        final dimmedBottom = Color.alphaBlend(
          Colors.black.withValues(alpha: 0.04),
          g.bottom,
        );
        final bottomText = Color.alphaBlend(
          g.bottomForeground!.withValues(alpha: 0.85),
          dimmedBottom,
        );
        expect(contrast(bottomText, dimmedBottom),
            greaterThanOrEqualTo(4.5));
      }

      for (final typeId in types) {
        checkColorlab(gradientForType(typeId, CardColorTheme.colorlab));
      }
      for (final g in customColorPalettes(CardColorTheme.colorlab)) {
        checkColorlab(g);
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
      // 月光白与白底大色块暗角 0.04（亮底配深字，
      // 暗角太深会吃对比度）；通用 checkGradient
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
