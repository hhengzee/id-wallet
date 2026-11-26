import 'dart:math' show cos, pi, sin;

import 'package:flutter/material.dart';

/// 钱包卡片配色：八套主题（2026-11-25 用户要求在设置里可切换）。
///
/// - [CardColorTheme.wallet]：2026-11-25 第三版“真实卡面”——
///   照 Apple Wallet 真实卡片的做法：接近真实证件/银行卡的实色，
///   渐变极克制（三档明度跨度 ≤ 0.08，只做很细微的明暗过渡），
///   白字；质感见 document_card.dart 的 wallet 分层材质（顶部微光＋
///   细腻颗粒＋底部内阴影＋顶部 1px 高光边），不要“设计感渐变卡片”
///   的味道。
/// - [CardColorTheme.vivid]：2026-11-25 第二版深色——同色相、
///   饱和度比 muted 版提一档（宝蓝、正红、翠绿、靛蓝、深青、古铜、
///   艳紫），白字；绿色/青色/金色系亮度偏高，顶档明度压了
///   0.04–0.07 才把 0.85 透明度副标题的对比度保住 ≥ 4.77。
/// - [CardColorTheme.light]：2026-11-25 改亮版的浅色 pastel＋深字，
///   明亮；用户不太喜欢这套，但要求保留下来当可选项。
/// - [CardColorTheme.colorblock]：2026-11-25 第五版“白底大色块”——
///   近白卡面（上档明度 ≥ 0.9）、深字，左侧一条 84px 宽的醒目饱和
///   色块（[CardGradient.accent]，HSL 饱和度 ≥ 0.69），比月光白更
///   大胆；色块后内容左移，标题从色块右侧起。
/// - [CardColorTheme.moonwhite]：2026-11-25 第四版“月光白”——
///   近白/极浅灰卡面（上档明度 ≥ 0.94）、深字，颜色只留在右上角
///   图标与顶部一条细色带上（[CardGradient.accent]，饱和亮色，
///   HSL 饱和度 ≥ 0.69），Apple Card 钛金属那种极简高级感。
/// - [CardColorTheme.colorlab]（默认）：2026-11-25 第六版“实验室配色”——
///   按用户发的“实验室配色 Color Lab”参考图（8 款双色方案 01–08）：
///   上部浅灰、下部大色块、中间一条细色带（[CardGradient.stripe]，
///   色值从图里取准）；上部深字、下部按色块对比度定白字或深字
///   （[CardGradient.bottomForeground]）；蓝、红两款大色块底部
///   压深到 0.75（白字 0.85 才保住 ≥ 4.5）。
/// - [CardColorTheme.badge]：2026-11-25 第六版“徽章亮色”——
///   按用户发的彩色方形徽章照片（“THIS IS OC BAGEE”）：
///   12 色扁平亮色、渐变极克制（接近徽章的实色感）；字色按照片里
///   每块徽章上方小字的颜色定（亮蓝白字、亮红荧光黄绿字、绿白字、
///   深蓝亮黄字、青蓝浅粉字、亮黄绿字、紫白字，见
///   [_badgeGradientForType]）；绿、亮红压深过（白字 0.85 才保住
///   ≥ 4.5），亮蓝下档提亮 2%（深字底部行才保住 ≥ 4.5）。
///   图上字色有 6 档直接用不上（对比度 < 4.5，见函数内注释），
///   取了同色相最接近的达标色。
/// - [CardColorTheme.solid]：2026-11-25 第七版“纯色”——
///   实验室配色那 8 款的大色块色做整张纯色（不要浅灰上部、不要
///   细色带）；蓝、红两款用压深后的下档色（取样色做纯色时白字与
///   深字都过不了 4.5），其余 6 款用取样色；字色按色块对比度定
///   白字或深字（与实验室配色下部字色一致）。
/// 用户 2026-11-25 14:01：月光白留下，绚彩与浓彩亮色删掉、再做三档
/// （白底大色块、金属光泽、糖果亮渐变）；用户口味：不要莫兰迪、不要低饱和、不要灰调——
/// 三档新主题的上档 HSL 饱和度全部 ≥ 0.6（colorblock 点缀色 ≥ 0.65）。
/// 用户 2026-11-25 17:18：金属光泽、糖果亮渐变、深色·柔和删掉，
/// 默认改成实验室配色（用户最新整版认可的一档）。
///
/// 质感做法按主题走（见 document_card.dart 的分层材质）：
/// vivid 质感最浓（光源更亮、斜光更明显、暗角更收、高光更清晰），
/// light 保留旧参数——旧版是“存起来”的，质感不动；wallet 版用另一套
/// 真实卡面做法（顶部微光＋颗粒＋底部内阴影）。
/// moonwhite、colorblock 质感最轻（光源与斜光都很淡、暗角只 0.04，
/// 近白/浅底经不起强光）；colorblock 另有左侧饱和色块、内容左移。
/// 每种底色配指定的前景色（[CardGradient.foreground]，
/// 即 M3 的 on* 色），与三档底色、0.85 透明度副标题、底部暗角区
/// 的对比度均 ≥ 4.5:1（WCAG AA，逐档验算，
/// 见 test/card_color_theme_test.dart）。
/// 颜色只在这里定义，不进 widget（flutter-ui-theme-hub 的规则）。
enum CardColorTheme {
  /// 真实卡面：Apple Wallet 风格的实色卡片。
  wallet('wallet', '真实卡面'),

  /// 月光白：近白卡面、深字，点缀色用饱和亮色。
  moonwhite('moonwhite', '月光白'),

  /// 白底大色块：近白卡面、深字，左侧一条醒目的饱和色块。
  colorblock('colorblock', '白底大色块'),

  /// 实验室配色：浅灰上部＋细色带＋大色块，8 款参考图配色。
  colorlab('colorlab', '实验室配色'),

  /// 纯色：实验室配色 8 款的大色块色做整张纯色。
  solid('solid', '纯色'),

  /// 徽章亮色：彩色徽章照片里的扁平亮色。
  badge('badge', '徽章亮色'),

  /// 新版深色·鲜明。
  vivid('vivid', '深色'),

  /// 浅色 pastel 版。
  light('light', '浅色');

  const CardColorTheme(this.storageValue, this.label);

  /// 存 SharedPreferences 的值（键见 CardColorThemeService）。
  final String storageValue;

  /// 设置页显示的名称。
  final String label;

  static CardColorTheme fromStorageValue(String? value) {
    switch (value) {
      case 'moonwhite':
        return moonwhite;
      case 'colorblock':
        return colorblock;
      case 'colorlab':
        return colorlab;
      case 'solid':
        return solid;
      case 'badge':
        return badge;
      case 'vivid':
        return vivid;
      case 'light':
        return light;
      case 'wallet':
        return wallet;
      default:
        // 盘里没有值或值非法时默认实验室配色；已删的三档
        // （metal/candy/dark）旧值也回落到这里。
        return colorlab;
    }
  }
}

class CardGradient {
  const CardGradient({
    required this.top,
    required this.mid,
    required this.bottom,
    required this.foreground,
    this.accent,
    this.stripe,
    this.bottomForeground,
  });

  /// 渐变上档（最亮，卡片左上方；标题文字主要落在这里）。
  final Color top;

  /// 渐变中档。
  final Color mid;

  /// 渐变下档（最深，卡片右下方；号码与有效期一行落在这里，
  /// 受底部暗角影响，对比度按暗角后的情况验算）。
  final Color bottom;

  /// 这张卡上的文字/图标颜色（与三档底色成对的 on* 色）。
  final Color foreground;

  /// 点缀色（月光白与白底大色块用）：饱和的亮色
  /// （HSL 饱和度 ≥ 0.69）——月光白里是右上角图标与顶部细色带的
  /// 颜色，白底大色块里是左侧大色块与右上角图标的颜色；卡面本身
  /// 是近白的，颜色只留在这几处；其他主题为 null，不用。
  /// 实验室配色也用它：大色块的颜色（右上角图标与设置页色块用它）。
  final Color? accent;

  /// 细色带颜色（只实验室配色用）：上部浅灰与下部大色块之间那条
  /// 6px 的细色带；其他主题为 null，不用。
  final Color? stripe;

  /// 下部大色块上的文字颜色（只实验室配色用）：上部浅灰用
  /// [foreground]（深字），下部大色块上的号码与有效期一行用它
  /// （白字或深字，按色块对比度定）；其他主题为 null，
  /// 下部直接用 [foreground]。
  final Color? bottomForeground;

  LinearGradient get gradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [top, mid, bottom],
        stops: const [0.0, 0.55, 1.0],
      );
}

/// 内置证件类型的配色（默认实验室配色主题；新版深色鲜明传
/// [CardColorTheme.vivid]，浅色传 [CardColorTheme.light]，月光白传
/// [CardColorTheme.moonwhite]，白底大色块传
/// [CardColorTheme.colorblock]，实验室配色传
/// [CardColorTheme.colorlab]，纯色传 [CardColorTheme.solid]，
/// 徽章亮色传 [CardColorTheme.badge]）。
CardGradient gradientForType(
  String typeId, [
  CardColorTheme theme = CardColorTheme.colorlab,
]) {
  if (theme == CardColorTheme.light) return _lightGradientForType(typeId);
  if (theme == CardColorTheme.vivid) return _vividGradientForType(typeId);
  if (theme == CardColorTheme.moonwhite) {
    return _moonwhiteGradientForType(typeId);
  }
  if (theme == CardColorTheme.colorblock) {
    return _colorblockGradientForType(typeId);
  }
  if (theme == CardColorTheme.colorlab) {
    return _colorlabGradientForType(typeId);
  }
  if (theme == CardColorTheme.solid) {
    return _solidGradientForType(typeId);
  }
  if (theme == CardColorTheme.badge) {
    return _badgeGradientForType(typeId);
  }
  return _walletGradientForType(typeId);
}

/// 月光白主题（2026-11-25 第四版）：近白/极浅灰卡面（上档明度
/// ≥ 0.94）、深字，颜色只留在右上角图标与顶部一条细色带上
/// （accent，饱和亮色，Apple Card 钛金属的极简高级感）。
/// 对比度逐档验算 ≥ 4.5（深字配近白底，最差也在 12 以上）。
CardGradient _moonwhiteGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：近白微蓝底，点缀亮宝蓝。
      return const CardGradient(
        top: Color(0xFFF3F6FA),
        mid: Color(0xFFEDF1F6),
        bottom: Color(0xFFE4EAF1),
        foreground: Color(0xFF14202E),
        accent: Color(0xFF2563EB),
      );
    case 'passport':
      // 护照：近白微红底，点缀亮红。
      return const CardGradient(
        top: Color(0xFFFBF3F1),
        mid: Color(0xFFF7E9E6),
        bottom: Color(0xFFF2DDD8),
        foreground: Color(0xFF2E1410),
        accent: Color(0xFFDC2626),
      );
    case 'driver_license':
      // 驾驶证：近白微绿底，点缀亮绿。
      return const CardGradient(
        top: Color(0xFFF1F8F3),
        mid: Color(0xFFE6F2E9),
        bottom: Color(0xFFDAEBDE),
        foreground: Color(0xFF10291B),
        accent: Color(0xFF059669),
      );
    case 'bank_card':
      // 银行卡：近白微灰底，点缀亮靛蓝。
      return const CardGradient(
        top: Color(0xFFF2F4F7),
        mid: Color(0xFFE9ECEF),
        bottom: Color(0xFFDEE2E8),
        foreground: Color(0xFF1B2230),
        accent: Color(0xFF4F46E5),
      );
    case 'social_security':
      // 社保卡：近白微青底，点缀亮青。
      return const CardGradient(
        top: Color(0xFFEFF8F9),
        mid: Color(0xFFE2F2F4),
        bottom: Color(0xFFD3E9EC),
        foreground: Color(0xFF0E2A30),
        accent: Color(0xFF0891B2),
      );
    case 'household':
      // 户口本：近白微黄底，点缀亮琥珀。
      return const CardGradient(
        top: Color(0xFFFBF6EC),
        mid: Color(0xFFF6EDDA),
        bottom: Color(0xFFF0E2C6),
        foreground: Color(0xFF2E2110),
        accent: Color(0xFFD97706),
      );
    case 'insurance':
      // 保险：近白微紫底，点缀亮紫。
      return const CardGradient(
        top: Color(0xFFF8F3FB),
        mid: Color(0xFFF1E6F6),
        bottom: Color(0xFFE8D8F0),
        foreground: Color(0xFF2A1830),
        accent: Color(0xFF9333EA),
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.moonwhite);
  }
}

/// 白底大色块主题（2026-11-25 第五版）：近白卡面（上档明度 ≥ 0.9）、
/// 深字，左侧一条 84px 宽的醒目饱和色块（accent，HSL 饱和度 ≥ 0.69），
/// 比月光白更大胆；色块颜色与月光白点缀色同色相。对比度逐档验算
/// ≥ 4.5（深字配近白底，最差 6.45）。
CardGradient _colorblockGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：近白微蓝底，色块亮宝蓝。
      return const CardGradient(
        top: Color(0xFFF2F7FC),
        mid: Color(0xFFE9F1FA),
        bottom: Color(0xFFDFE9F5),
        foreground: Color(0xFF12263E),
        accent: Color(0xFF2563EB),
      );
    case 'passport':
      // 护照：近白微红底，色块亮红。
      return const CardGradient(
        top: Color(0xFFFBF4F2),
        mid: Color(0xFFF7EBE7),
        bottom: Color(0xFFF1DEDA),
        foreground: Color(0xFF2E1410),
        accent: Color(0xFFDC2626),
      );
    case 'driver_license':
      // 驾驶证：近白微绿底，色块亮绿。
      return const CardGradient(
        top: Color(0xFFF2F8F4),
        mid: Color(0xFFE7F2EA),
        bottom: Color(0xFFDBEBDF),
        foreground: Color(0xFF10291B),
        accent: Color(0xFF059669),
      );
    case 'bank_card':
      // 银行卡：近白微灰底，色块亮靛蓝。
      return const CardGradient(
        top: Color(0xFFF3F5F8),
        mid: Color(0xFFEAEDF0),
        bottom: Color(0xFFDFE3E9),
        foreground: Color(0xFF1B2230),
        accent: Color(0xFF4F46E5),
      );
    case 'social_security':
      // 社保卡：近白微青底，色块亮青。
      return const CardGradient(
        top: Color(0xFFF0F9FA),
        mid: Color(0xFFE3F3F5),
        bottom: Color(0xFFD4EAED),
        foreground: Color(0xFF0E2A30),
        accent: Color(0xFF0891B2),
      );
    case 'household':
      // 户口本：近白微黄底，色块亮琥珀。
      return const CardGradient(
        top: Color(0xFFFCF7ED),
        mid: Color(0xFFF7EEDB),
        bottom: Color(0xFFF1E3C7),
        foreground: Color(0xFF2E2110),
        accent: Color(0xFFD97706),
      );
    case 'insurance':
      // 保险：近白微紫底，色块亮紫。
      return const CardGradient(
        top: Color(0xFFF9F4FC),
        mid: Color(0xFFF2E7F7),
        bottom: Color(0xFFE9D9F1),
        foreground: Color(0xFF2A1830),
        accent: Color(0xFF9333EA),
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.colorblock);
  }
}

/// 实验室配色主题（2026-11-25 第六版）：按用户发的“实验室配色
/// Color Lab”参考图（8 款双色方案 01–08，色值从图里取准）——
/// 上部浅灰 #F2F2F2、下部大色块、中间一条 6px 细色带；上部深字，
/// 下部按色块对比度定白字或深字（[CardGradient.bottomForeground]）。
/// 大色块在卡片里是从取准的色块色渐变到下档：6 款下档就是色块色
/// 本身；蓝（04）与红（08）两款下档压深到 0.75（白字 0.85 才保住
/// ≥ 4.5，验算见 test/card_color_theme_test.dart）。
/// 对比度逐档验算 ≥ 4.5（上部深字配浅灰最差 10 以上；下部 0.85
/// 白字/深字配下档，最差 5.06，红款）。
CardGradient _colorlabGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：04 款亮蓝大色块＋橙红细带，下部白字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFF405EB6),
        foreground: Color(0xFF141419),
        accent: Color(0xFF557EF2),
        stripe: Color(0xFFFE5417),
        bottomForeground: Colors.white,
      );
    case 'passport':
      // 护照：08 款亮红大色块＋浅蓝细带，下部白字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFB92C21),
        foreground: Color(0xFF141419),
        accent: Color(0xFFF73A2C),
        stripe: Color(0xFFB5DDFF),
        bottomForeground: Colors.white,
      );
    case 'driver_license':
      // 驾驶证：03 款荧光黄绿大色块＋绿细带，下部深字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFDDF977),
        foreground: Color(0xFF141419),
        accent: Color(0xFFDDF977),
        stripe: Color(0xFF02C062),
        bottomForeground: Color(0xFF141419),
      );
    case 'bank_card':
      // 银行卡：01 款紫大色块＋浅粉细带，下部深字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFA785FE),
        foreground: Color(0xFF141419),
        accent: Color(0xFFA785FE),
        stripe: Color(0xFFFAD3EE),
        bottomForeground: Color(0xFF141419),
      );
    case 'social_security':
      // 社保卡：05 款天蓝大色块＋荧光黄绿细带，下部深字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFF45B4FC),
        foreground: Color(0xFF141419),
        accent: Color(0xFF45B4FC),
        stripe: Color(0xFFE0F978),
        bottomForeground: Color(0xFF141419),
      );
    case 'household':
      // 户口本：06 款黄大色块＋橙细带，下部深字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFFEE717),
        foreground: Color(0xFF141419),
        accent: Color(0xFFFEE717),
        stripe: Color(0xFFFFBB01),
        bottomForeground: Color(0xFF141419),
      );
    case 'insurance':
      // 保险：07 款橙大色块＋黄细带，下部深字。
      return const CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFFF7131),
        foreground: Color(0xFF141419),
        accent: Color(0xFFFF7131),
        stripe: Color(0xFFFFE71E),
        bottomForeground: Color(0xFF141419),
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.colorlab);
  }
}

/// 纯色主题（2026-11-25 第七版）：实验室配色 8 款的大色块色做
/// 整张纯色——不要浅灰上部、不要细色带，三档同色（接近徽章的
/// 实色感）；字色按色块对比度定白字或深字，与实验室配色下部
/// 字色一致。蓝、红两款用压深后的下档色（取样色 #557EF2/#F73A2C
/// 做纯色时白字与深字都过不了 4.5，见实验室配色注释），其余
/// 6 款用取样色。对比度逐档验算 ≥ 4.5（最差 4.65，紫款底部行）。
CardGradient _solidGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：04 款亮蓝大色块做纯色（压深后的下档色），白字。
      return const CardGradient(
        top: Color(0xFF405EB6),
        mid: Color(0xFF405EB6),
        bottom: Color(0xFF405EB6),
        foreground: Colors.white,
      );
    case 'passport':
      // 护照：08 款亮红大色块做纯色（压深后的下档色），白字。
      return const CardGradient(
        top: Color(0xFFB92C21),
        mid: Color(0xFFB92C21),
        bottom: Color(0xFFB92C21),
        foreground: Colors.white,
      );
    case 'driver_license':
      // 驾驶证：03 款荧光黄绿大色块做纯色，深字。
      return const CardGradient(
        top: Color(0xFFDDF977),
        mid: Color(0xFFDDF977),
        bottom: Color(0xFFDDF977),
        foreground: Color(0xFF141419),
      );
    case 'bank_card':
      // 银行卡：01 款紫大色块做纯色，深字。
      return const CardGradient(
        top: Color(0xFFA785FE),
        mid: Color(0xFFA785FE),
        bottom: Color(0xFFA785FE),
        foreground: Color(0xFF141419),
      );
    case 'social_security':
      // 社保卡：05 款天蓝大色块做纯色，深字。
      return const CardGradient(
        top: Color(0xFF45B4FC),
        mid: Color(0xFF45B4FC),
        bottom: Color(0xFF45B4FC),
        foreground: Color(0xFF141419),
      );
    case 'household':
      // 户口本：06 款黄大色块做纯色，深字。
      return const CardGradient(
        top: Color(0xFFFEE717),
        mid: Color(0xFFFEE717),
        bottom: Color(0xFFFEE717),
        foreground: Color(0xFF141419),
      );
    case 'insurance':
      // 保险：07 款橙大色块做纯色，深字。
      return const CardGradient(
        top: Color(0xFFFF7131),
        mid: Color(0xFFFF7131),
        bottom: Color(0xFFFF7131),
        foreground: Color(0xFF141419),
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.solid);
  }
}

/// 徽章亮色装饰：照片里方形徽章上的装饰根本不是几条长飘带，而是
/// 撒在整块徽章上的小碎片（2026-11-25 用户看 v3 预览后纠正，
/// 主代理逐块放大照片核对）：每块徽章约 4–6 个，每个只有徽章宽度
/// 的百分之几，共四种形状——
/// - [BadgeConfettiShape.dot] 小实心圆点（红徽章左下白点、黄徽章
///   左下橙点）；
/// - [BadgeConfettiShape.tile] 等边正方形实心小方块，略带旋转
///   （特写照片：绿徽章右边两个浅蓝小方块、石灰徽章顶部黄色小方块）；
/// - [BadgeConfettiShape.wave] 粗短的竖向胖“S”形：站着的、只有约
///   两道圆弯、略带斜，笔画粗约条宽的三分之一（特写照片：绿徽章
///   右边黄色那条、深蓝徽章右边橙色那条、石灰徽章右边蓝色那条）；
/// - [BadgeConfettiShape.loop] 粗笔画的圈形弯钩：像加粗圆体的小写
///   e/6（特写照片：绿徽章左下白色那个、深蓝徽章顶部红色那个），
///   笔画粗约圈直径的四分之一，圈近似圆形、底部闭合，尾巴从圈顶
///   向外卷出去，个头约等于标题一个字母大。
/// 位置散布在整张卡上（标题下方、边缘、底部），不压文字；
/// 颜色沿用已取样的彩带色。
enum BadgeConfettiShape { dot, tile, wave, loop }

/// 竖向波浪小条的中心线：站着的小“~”，两道弯（1 个完整正弦周期），
/// 高 [height]、横向振幅 0.18 * height；y 从上到下单调递增，x 在
/// 0 附近来回摆动、首尾 x 近 0。粗短胖“S”的效果靠画笔描 4.5 粗线
/// （见 document_card.dart 的 _BadgeConfettiPainter）。纯函数，
/// 方便单测断言。
List<Offset> confettiWaveCenterline(double height) {
  const steps = 16;
  return [
    for (var i = 0; i <= steps; i++)
      Offset(
        0.18 * height * sin(2 * pi * i / steps),
        -height / 2 + height * i / steps,
      ),
  ];
}

/// 圈形弯钩的中心线（特写照片核对，2026-11-25 v5）：粗笔画的“6”/
/// 小麻花形——先绕中心扫 300° 的小圈（半径 0.30 * size，从 -90°
/// 起顺时针），再从圈终点（210°）沿切线方向向外卷一条尾巴：
/// 每步 0.12 * size、方向每步转 18°、共 5 步，总长 0.60 * size、
/// 卷约 90°，像“6”顶上卷出去的尾巴。纯函数，方便单测断言
/// （路径总长远大于首尾直线距离；尾巴偏离切线直线，不是直的）。
List<Offset> confettiLoopCenterline(double size) {
  final r = 0.30 * size;
  final points = <Offset>[];
  for (var i = 0; i <= 20; i++) {
    final a = (-90 + 300 * i / 20) * pi / 180;
    points.add(Offset(r * cos(a), r * sin(a)));
  }
  // 圈终点处的切线方向角（顺时针扫过，终点角 -90°+300°=210°，
  // 切线方向角 300°，即右上方）；尾巴每步转 18° 向外卷。
  var tailAngle = 300.0 * pi / 180;
  var p = points.last;
  for (var i = 0; i < 5; i++) {
    p = p + Offset(cos(tailAngle), sin(tailAngle)) * (0.12 * size);
    points.add(p);
    tailAngle += 18 * pi / 180;
  }
  return points;
}

/// 徽章亮色专属：卡片上的一枚小碎片装饰（照片里撒在徽章上的
/// 小圆点/小方块/竖波浪条/圈形弯钩）。
/// x、y 是碎片中心在卡面上的相对位置（0–1），size 是逻辑像素
/// （圆点直径/方块长边/波浪条高度/弯钩圈直径），angleDegrees
/// 是旋转角（顺时针为正；波浪条本身就是竖的，角度只做微调）。
class BadgeConfetti {
  const BadgeConfetti({
    required this.color,
    required this.x,
    required this.y,
    required this.size,
    required this.angleDegrees,
    required this.shape,
  });

  final Color color;
  final double x;
  final double y;
  final double size;
  final double angleDegrees;
  final BadgeConfettiShape shape;
}

/// 徽章亮色每种证件的小碎片组合（2026-11-25：按照片里对应徽章上
/// 的装饰取色——每块徽章 5 枚，四种形状齐全（一种形状出现两次，
/// 哪种重复按类型轮换）；位置散布全卡：标题下方（y ≈ 0.30）、
/// 左右边缘、底部上方（y ≈ 0.72–0.74），不压标题行（y < 0.28）
/// 与底部号码行（y > 0.78）；大小约卡宽的百分之几（圆点直径 11、
/// 方块边长 15、波浪条高 26、弯钩圈直径 14；卡宽约 380px，
/// 最大 26px ≈ 7%；2026-11-25 v5：用户看 v4b 说碎片太小，
/// 按特写照片放大近一倍）。
/// 碎片色（从照片里真正的小碎片上取准，2026-11-25 复核过取样）：
/// 亮蓝 #0095E9、亮黄 #F4DF00、橙红 #E64E25、紫 #82259E、
/// 绿 #338729、青蓝 #379EFB、橙 #FF7131、粉 #FAD3EE、
/// 浅蓝 #B5DDFF、白 #FFFFFF。
/// 取样复核（像素实测）：亮蓝是石灰徽章上蓝波浪条的颜色
/// （#0095EA），亮黄是绿徽章上黄色碎片的颜色（#F0DB2F）——
/// 这两个都是照片里真实的小碎片色，用户也点名蓝徽章上有黄碎片、
/// 绿徽章上有黄碎片，所以留在池子里；真正的问题是配错了卡
/// （亮蓝碎片配到亮蓝卡、黄碎片配到亮黄卡），已按“每枚与自己
/// 卡面底色对比度 ≥ 1.5”逐枚重配。黄绿 #B5B300 已拿掉：
/// 它就是石灰徽章的底色（#B7B500），照片里没有黄绿碎片。
/// 每枚碎片与自己卡面底色的对比度都 ≥ 1.5（最低 1.55，
/// 身份证绿碎片）。
List<BadgeConfetti> badgeConfettiForType(String typeId) {
  // 五枚碎片的排版（各档共用位置，只换颜色与形状轮换）：
  // (x, y, angle)——散布全卡：右上、左缘、右缘、左下、右下。
  const layout = [
    (0.88, 0.30, 0.0),
    (0.07, 0.44, 18.0),
    (0.93, 0.56, -8.0),
    (0.16, 0.72, 0.0),
    (0.72, 0.74, 12.0),
  ];
  // 四种形状按槽位顺序轮换：槽 0–3 各一种，槽 4 与槽 0 同形
  // （哪种形状出现两次，由类型决定）。
  const shapes = [
    BadgeConfettiShape.dot,
    BadgeConfettiShape.tile,
    BadgeConfettiShape.wave,
    BadgeConfettiShape.loop,
  ];
  // 大小跟形状走，不跟槽位走：圆点 11、方块 15、波浪条 26、弯钩 14
  // （2026-11-25 v5 按特写照片放大近一倍；弯钩 14 是圈直径，
  // 尾巴另向外卷约 0.60 * size）。
  const sizes = {
    BadgeConfettiShape.dot: 11.0,
    BadgeConfettiShape.tile: 15.0,
    BadgeConfettiShape.wave: 26.0,
    BadgeConfettiShape.loop: 14.0,
  };
  // 七套内置类型的碎片色（顺序与槽位一一对应；只改了 v3 的形状
  // 与位置，颜色与 v3 的彩带色完全一致）。
  const typeOrder = [
    'id_card',
    'passport',
    'driver_license',
    'bank_card',
    'social_security',
    'household_register',
    'insurance',
  ];
  const colorSets = {
    'id_card': [
      Color(0xFFFFFFFF), // 白（原亮蓝 #0095E9 与亮蓝底对比度仅 1.11，
      // 右上角几乎看不见；换成图里取样的白，2.92）
      Color(0xFFF4DF00), // 亮黄
      Color(0xFFB5DDFF), // 浅蓝（原橙红 #E64E25 与亮蓝底对比度仅 1.31；
      // 换成图里取样的浅蓝，2.05）
      Color(0xFF82259E), // 紫
      Color(0xFF338729), // 绿
    ],
    'passport': [
      Color(0xFFFAD3EE), // 粉
      Color(0xFFB5DDFF), // 浅蓝
      Color(0xFF0095E9), // 亮蓝（原黄绿 #B5B300 就是石灰徽章的底色，
      // 照片里没有黄绿碎片；换成图里取样的亮蓝，1.96）
      Color(0xFFFF7131), // 橙
      Color(0xFFFFFFFF), // 白
    ],
    'driver_license': [
      Color(0xFFF4DF00), // 亮黄
      Color(0xFFB5DDFF), // 浅蓝
      Color(0xFFFFFFFF), // 白
      Color(0xFFF4DF00), // 亮黄
      Color(0xFF0095E9), // 亮蓝
    ],
    'bank_card': [
      Color(0xFFE64E25), // 橙红
      Color(0xFF338729), // 绿
      Color(0xFFFF7131), // 橙
      Color(0xFFFAD3EE), // 粉（原紫 #82259E 与深蓝底对比度仅 1.31；
      // 换成图里取样的粉，7.53）
      Color(0xFFF4DF00), // 亮黄
    ],
    'social_security': [
      Color(0xFF0095E9), // 亮蓝
      Color(0xFFF4DF00), // 亮黄
      Color(0xFFFAD3EE), // 粉
      Color(0xFF379EFB), // 青蓝
      Color(0xFFFFFFFF), // 白
    ],
    'household_register': [
      Color(0xFF82259E), // 紫
      Color(0xFF338729), // 绿（原浅蓝 #B5DDFF 与亮黄底对比度仅 1.14，
      // 几乎看不见；换成图里取样的绿，3.62）
      Color(0xFF82259E), // 紫
      Color(0xFFE64E25), // 橙红（原浅蓝 #B5DDFF 与亮黄底对比度仅 1.14；
      // 换成图里取样的橙红，3.06）
      Color(0xFF0095E9), // 亮蓝
    ],
    'insurance': [
      Color(0xFFFFFFFF), // 白
      Color(0xFFB5DDFF), // 浅蓝
      Color(0xFF379EFB), // 青蓝
      Color(0xFFFFFFFF), // 白
      Color(0xFFB5DDFF), // 浅蓝
    ],
  };
  // 户口本的真实 typeId 是 'household'（document.dart 与 OCR 解析器），
  // 碎片色表沿用 v3 的 'household_register' 键：这里归一化，
  // 'household_register' 保留以防别处在用。
  final key = typeId == 'household' ? 'household_register' : typeId;
  final colors = colorSets[key] ??
      colorSets.values
          .elementAt(key.hashCode.abs() % colorSets.length);
  final shapeOffset = typeOrder.contains(key)
      ? typeOrder.indexOf(key)
      : key.hashCode.abs() % shapes.length;
  return [
    for (var i = 0; i < layout.length; i++)
      BadgeConfetti(
        color: colors[i],
        x: layout[i].$1,
        y: layout[i].$2,
        angleDegrees: layout[i].$3,
        shape: shapes[(i + shapeOffset) % shapes.length],
        size: sizes[shapes[(i + shapeOffset) % shapes.length]]!,
      ),
  ];
}

/// 徽章亮色主题（2026-11-25 第六版）：按用户发的彩色方形徽章照片
/// （“THIS IS OC BAGEE”，色值从图里取准）——12 色扁平亮色，
/// 渐变极克制（接近徽章的实色感，基本是平色）。
/// 字色按照片里每块徽章上方“THIS IS OC BAGEE”小字的颜色定
/// （2026-11-25 用户要求）：亮蓝徽章白字、亮红徽章荧光黄绿字、
/// 绿徽章白字、深蓝徽章亮黄字、青蓝徽章浅粉字、亮黄徽章绿字、
/// 紫徽章白字、白/浅蓝灰/浅粉徽章黑字、荧光绿徽章浅蓝字、
/// 浅黄徽章橙红字。图上字色有 6 档直接用不上（对比度 < 4.5）：
/// 亮蓝的白字（2.77）只能改深字、与原深字相同；亮红的荧光黄绿字
/// （2.71）提亮到近白的淡黄绿 #FFFA92；青蓝的浅粉字（4.31）
/// 微提亮到 #FCF7FE；亮黄的绿字（2.93）压深到墨绿 #364400；
/// 荧光绿的浅蓝字（1.39）压深到深青灰 #08262F；浅黄的橙红字
/// （2.77）压深到深棕橙 #6C2E08。调整都只动明度、保色相与饱和度，
/// 取同色相最接近的达标色。对照：绿与亮红压深过（白字 0.85 才
/// 保住 ≥ 4.5），亮蓝下档提亮 2%（深字底部行才保住 ≥ 4.5）。
/// 对比度逐档验算 ≥ 4.5（最差 4.51，青蓝副标题）。
CardGradient _badgeGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：亮蓝（下档提亮 2% 保底部行对比度）。亮蓝徽章上方
      // 小字是白字，但白字配亮蓝对比度只有 2.77、怎么调都过不了
      // 4.5（亮底上浅字无解），只能用深字、与原来一致。
      return const CardGradient(
        top: Color(0xFF009DFA),
        mid: Color(0xFF0AA0FB),
        bottom: Color(0xFF0FA2FB),
        foreground: Color(0xFF141419),
      );
    case 'passport':
      // 护照：亮红（压深到 0.9 保白字对比度），字色取亮红徽章
      // 上方小字的荧光黄绿 #B6AD00——直接用对比度只有 2.71，
      // 保色相提亮到近白的淡黄绿 #FFFA92。
      return const CardGradient(
        top: Color(0xFFBD1625),
        mid: Color(0xFFBD1625),
        bottom: Color(0xFFBD1625),
        foreground: Color(0xFFFFFA92),
      );
    case 'driver_license':
      // 驾驶证：绿（压深到 0.85 保白字对比度），字色取绿徽章上方
      // 小字的白字，直接用即达标。
      return const CardGradient(
        top: Color(0xFF00721F),
        mid: Color(0xFF00721F),
        bottom: Color(0xFF00721F),
        foreground: Colors.white,
      );
    case 'bank_card':
      // 银行卡：深蓝，字色取深蓝徽章上方小字的亮黄 #DED40D。
      return const CardGradient(
        top: Color(0xFF2D388F),
        mid: Color(0xFF2D388F),
        bottom: Color(0xFF2D388F),
        foreground: Color(0xFFDED40D),
      );
    case 'social_security':
      // 社保卡：青蓝，字色取青蓝徽章上方小字的浅粉 #E8CCF9——
      // 直接用对比度只有 4.31，保色相微提亮到 #FCF7FE。
      return const CardGradient(
        top: Color(0xFF1A6690),
        mid: Color(0xFF1A6690),
        bottom: Color(0xFF1A6690),
        foreground: Color(0xFFFCF7FE),
      );
    case 'household':
      // 户口本：亮黄，字色取亮黄徽章上方小字的绿 #739000——
      // 直接用对比度只有 2.93，保色相压深到墨绿 #364400。
      return const CardGradient(
        top: Color(0xFFFBE920),
        mid: Color(0xFFFBE920),
        bottom: Color(0xFFFBE920),
        foreground: Color(0xFF364400),
      );
    case 'insurance':
      // 保险：紫，字色取紫徽章上方小字的白字，直接用即达标。
      return const CardGradient(
        top: Color(0xFF4C4BDA),
        mid: Color(0xFF4C4BDA),
        bottom: Color(0xFF4C4BDA),
        foreground: Colors.white,
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.badge);
  }
}

/// 真实卡面主题（2026-11-25 第三版）：照 Apple Wallet 真实
/// 卡片的做法——接近真实证件/银行卡的实色，渐变极克制（三档明度
/// 跨度 ≤ 0.08，只做很细微的明暗过渡，像光落在实体卡面上），白字。
/// 对比度逐档验算 ≥ 4.5（最差 5.77，社保卡上档；副标题最差 4.67）。
CardGradient _walletGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：真实证件的深蓝。
      return const CardGradient(
        top: Color(0xFF2B527C),
        mid: Color(0xFF274C74),
        bottom: Color(0xFF214266),
        foreground: Colors.white,
      );
    case 'passport':
      // 护照：真实护照封面的酒红。
      return const CardGradient(
        top: Color(0xFF892929),
        mid: Color(0xFF7C2323),
        bottom: Color(0xFF6F2020),
        foreground: Colors.white,
      );
    case 'driver_license':
      // 驾驶证：墨绿。
      return const CardGradient(
        top: Color(0xFF2E5D43),
        mid: Color(0xFF28523A),
        bottom: Color(0xFF224631),
        foreground: Colors.white,
      );
    case 'bank_card':
      // 银行卡：深灰蓝（真实银行卡的冷灰蓝底色）。
      return const CardGradient(
        top: Color(0xFF3E4A5E),
        mid: Color(0xFF374254),
        bottom: Color(0xFF2F3847),
        foreground: Colors.white,
      );
    case 'social_security':
      // 社保卡：青蓝。
      return const CardGradient(
        top: Color(0xFF2C6E7E),
        mid: Color(0xFF276274),
        bottom: Color(0xFF215464),
        foreground: Colors.white,
      );
    case 'household':
      // 户口本：古铜。
      return const CardGradient(
        top: Color(0xFF7A5731),
        mid: Color(0xFF6E4E2C),
        bottom: Color(0xFF654629),
        foreground: Colors.white,
      );
    case 'insurance':
      // 保险：深紫。
      return const CardGradient(
        top: Color(0xFF684968),
        mid: Color(0xFF5D4060),
        bottom: Color(0xFF553A5A),
        foreground: Colors.white,
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.wallet);
  }
}

/// 新版深色鲜明主题（2026-11-25 第二版）：同色相、饱和度
/// 比 muted 版提一档，白字；绿/青/金系顶档明度压低以保对比度。
CardGradient _vividGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：宝蓝。
      return const CardGradient(
        top: Color(0xFF1958AC),
        mid: Color(0xFF134787),
        bottom: Color(0xFF0D2C59),
        foreground: Colors.white,
      );
    case 'passport':
      // 护照：正红。
      return const CardGradient(
        top: Color(0xFFAB1515),
        mid: Color(0xFF891111),
        bottom: Color(0xFF620C0C),
        foreground: Colors.white,
      );
    case 'driver_license':
      // 驾驶证：翠绿（顶档明度压低保对比度）。
      return const CardGradient(
        top: Color(0xFF0D733B),
        mid: Color(0xFF09532B),
        bottom: Color(0xFF052D1A),
        foreground: Colors.white,
      );
    case 'bank_card':
      // 银行卡：靛蓝石板（石墨提饱和后的冷蓝灰）。
      return const CardGradient(
        top: Color(0xFF38387D),
        mid: Color(0xFF29295C),
        bottom: Color(0xFF191937),
        foreground: Colors.white,
      );
    case 'social_security':
      // 社保卡：深青（顶档明度压低保对比度）。
      return const CardGradient(
        top: Color(0xFF0F6D83),
        mid: Color(0xFF0B5364),
        bottom: Color(0xFF07333F),
        foreground: Colors.white,
      );
    case 'household':
      // 户口本：古铜（顶档明度压低保对比度）。
      return const CardGradient(
        top: Color(0xFF925512),
        mid: Color(0xFF73400E),
        bottom: Color(0xFF4A2B09),
        foreground: Colors.white,
      );
    case 'insurance':
      // 保险：艳紫。
      return const CardGradient(
        top: Color(0xFF9926A0),
        mid: Color(0xFF741D7E),
        bottom: Color(0xFF551558),
        foreground: Colors.white,
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.vivid);
  }
}

/// 浅色主题的内置类型配色（2026-11-25 改亮版原值，全浅底深字）。
CardGradient _lightGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：天空蓝（明亮、官方感）。
      return const CardGradient(
        top: Color(0xFFB7D9F5),
        mid: Color(0xFF96C6EE),
        bottom: Color(0xFF82BAE9),
        foreground: Color(0xFF12263E),
      );
    case 'passport':
      // 护照：珊瑚红（暖、醒目，与身份证的冷蓝拉开）。
      return const CardGradient(
        top: Color(0xFFF8CDB4),
        mid: Color(0xFFF2B291),
        bottom: Color(0xFFEFAE88),
        foreground: Color(0xFF3D1F14),
      );
    case 'driver_license':
      // 驾驶证：薄荷绿（清新）。
      return const CardGradient(
        top: Color(0xFFBCE3C2),
        mid: Color(0xFF9CD6AB),
        bottom: Color(0xFF82C997),
        foreground: Color(0xFF14301F),
      );
    case 'bank_card':
      // 银行卡：浅灰蓝（冷灰、金融感）。
      return const CardGradient(
        top: Color(0xFFD2D7DF),
        mid: Color(0xFFB9C0CC),
        bottom: Color(0xFFACB4C4),
        foreground: Color(0xFF202634),
      );
    case 'social_security':
      // 社保卡：浅水青（比身份证的天蓝更青、更亮一点区分）。
      return const CardGradient(
        top: Color(0xFFB5E4E7),
        mid: Color(0xFF90D5D9),
        bottom: Color(0xFF74C9D0),
        foreground: Color(0xFF0F2F33),
      );
    case 'household':
      // 户口本：暖杏黄（暖黄、纸质档案感）。
      return const CardGradient(
        top: Color(0xFFF6E0B2),
        mid: Color(0xFFEFCB8C),
        bottom: Color(0xFFE2B566),
        foreground: Color(0xFF33260E),
      );
    case 'insurance':
      // 保险：淡紫（柔和的丁香紫，与酒红、藏青拉开色相）。
      return const CardGradient(
        top: Color(0xFFE7D2F6),
        mid: Color(0xFFD2ADE8),
        bottom: Color(0xFFCEA2E4),
        foreground: Color(0xFF2C1E3A),
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.light);
  }
}

/// 自定义类型的配色池：每套主题 12 色，实验室配色 8 色
/// （参考图就是 8 款，按 8 款循环）。
/// moonwhite 池：近白微色底＋深字＋饱和亮色点缀（accent），
/// 与 vivid 池同色相、同顺序；colorblock 池：近白微色底＋深字＋
/// 左侧饱和大色块（accent），与 moonwhite 池同色相、同顺序，
/// 底色微调过（两套浅底主题的自定义卡不撞色）；
/// wallet 池是真实卡面版：与 vivid 池一一对应色相、同顺序，
/// 但每档都是接近实色的深色调（同色相、更克制、明度跨度 ≤ 0.08）；
/// vivid 池是新版深色高饱和版；浅色池是改亮版的 8 色＋
/// 新增 4 色（浅蜜桃、浅丁香、浅天蓝、浅柠檬）。
/// 取色按类型 id 的哈希稳定取模：同一类型颜色固定不变，加删类型
/// 也不会让已有类型的颜色变掉；池子 12 色，颜色很少重复。
/// 全部逐档验算对比度 ≥ 4.5:1（见 test/card_color_theme_test.dart）。
List<CardGradient> customColorPalettes(CardColorTheme theme) {
  if (theme == CardColorTheme.moonwhite) {
    // 月光白自定义池：近白微色底＋深字＋饱和亮色点缀，
    // 与 vivid 池同色相、同顺序；对比度逐档验算 ≥ 4.5（深字配近白底，
    // 最差也在 12 以上）；点缀色 HSL 饱和度 ≥ 0.69。
    return const [
      CardGradient(
        top: Color(0xFFFDF2F5),
        mid: Color(0xFFFBE9EF),
        bottom: Color(0xFFF6DCE4),
        foreground: Color(0xFF33121F),
        accent: Color(0xFFE11D48),
      ), // 玫红
      CardGradient(
        top: Color(0xFFF0F8F0),
        mid: Color(0xFFE4F1E2),
        bottom: Color(0xFFD6E9D2),
        foreground: Color(0xFF152B18),
        accent: Color(0xFF16A34A),
      ), // 草绿
      CardGradient(
        top: Color(0xFFF1F5FA),
        mid: Color(0xFFE5EDF5),
        bottom: Color(0xFFD8E4F0),
        foreground: Color(0xFF16283C),
        accent: Color(0xFF2563EB),
      ), // 石板蓝
      CardGradient(
        top: Color(0xFFFBF3ED),
        mid: Color(0xFFF7E7D8),
        bottom: Color(0xFFF0D9C2),
        foreground: Color(0xFF331E10),
        accent: Color(0xFFEA580C),
      ), // 陶土
      CardGradient(
        top: Color(0xFFEFF8F7),
        mid: Color(0xFFE0F2F0),
        bottom: Color(0xFFCFE9E6),
        foreground: Color(0xFF0F2A28),
        accent: Color(0xFF0D9488),
      ), // 水绿
      CardGradient(
        top: Color(0xFFF5F4F2),
        mid: Color(0xFFEDEBE7),
        bottom: Color(0xFFE2DDD6),
        foreground: Color(0xFF26221D),
        accent: Color(0xFFB45309),
      ), // 暖灰（点缀是饱和的古铜棕，不是灰）
      CardGradient(
        top: Color(0xFFF1F2FC),
        mid: Color(0xFFE4E6FA),
        bottom: Color(0xFFD5D9F7),
        foreground: Color(0xFF1A1C38),
        accent: Color(0xFF4F46E5),
      ), // 靛蓝
      CardGradient(
        top: Color(0xFFFBF7E9),
        mid: Color(0xFFF6EDCE),
        bottom: Color(0xFFEFE0B4),
        foreground: Color(0xFF33270A),
        accent: Color(0xFFF59E0B),
      ), // 金
      CardGradient(
        top: Color(0xFFFAF1F7),
        mid: Color(0xFFF5E4F0),
        bottom: Color(0xFFEDD2E4),
        foreground: Color(0xFF30142A),
        accent: Color(0xFFC026D3),
      ), // 梅紫
      CardGradient(
        top: Color(0xFFF6F7EA),
        mid: Color(0xFFEDF0D3),
        bottom: Color(0xFFE0E4BC),
        foreground: Color(0xFF2A2E0E),
        accent: Color(0xFF65A30D),
      ), // 橄榄
      CardGradient(
        top: Color(0xFFEFF8FA),
        mid: Color(0xFFDFF1F5),
        bottom: Color(0xFFCBE7EE),
        foreground: Color(0xFF0F2830),
        accent: Color(0xFF0891B2),
      ), // 青
      CardGradient(
        top: Color(0xFFFBF2EE),
        mid: Color(0xFFF7E4DC),
        bottom: Color(0xFFF0D3C6),
        foreground: Color(0xFF33180E),
        accent: Color(0xFFDC2626),
      ), // 锈红
    ];
  }
  if (theme == CardColorTheme.colorblock) {
    // 白底大色块自定义池：近白微色底＋深字＋左侧饱和大色块
    // （accent），与 moonwhite 池同色相、同顺序，底色微调过；
    // 对比度逐档验算 ≥ 4.5（最差 6.45）；点缀色 HSL 饱和度 ≥ 0.69。
    return const [
      CardGradient(
        top: Color(0xFFFEF3F6),
        mid: Color(0xFFFCE9F0),
        bottom: Color(0xFFF7DCE5),
        foreground: Color(0xFF33121F),
        accent: Color(0xFFE11D48),
      ), // 玫红
      CardGradient(
        top: Color(0xFFF1F9F1),
        mid: Color(0xFFE5F2E3),
        bottom: Color(0xFFD7EAD3),
        foreground: Color(0xFF152B18),
        accent: Color(0xFF16A34A),
      ), // 草绿
      CardGradient(
        top: Color(0xFFF2F6FB),
        mid: Color(0xFFE6EEF6),
        bottom: Color(0xFFD9E5F1),
        foreground: Color(0xFF16283C),
        accent: Color(0xFF2563EB),
      ), // 石板蓝
      CardGradient(
        top: Color(0xFFFCF4EE),
        mid: Color(0xFFF8E8D9),
        bottom: Color(0xFFF1DAC3),
        foreground: Color(0xFF331E10),
        accent: Color(0xFFEA580C),
      ), // 陶土
      CardGradient(
        top: Color(0xFFF0F9F8),
        mid: Color(0xFFE1F3F1),
        bottom: Color(0xFFD0EAE7),
        foreground: Color(0xFF0F2A28),
        accent: Color(0xFF0D9488),
      ), // 水绿
      CardGradient(
        top: Color(0xFFF6F5F3),
        mid: Color(0xFFEEECE8),
        bottom: Color(0xFFE3DED7),
        foreground: Color(0xFF26221D),
        accent: Color(0xFFB45309),
      ), // 暖灰（点缀是饱和的古铜棕，不是灰）
      CardGradient(
        top: Color(0xFFF2F3FD),
        mid: Color(0xFFE5E7FB),
        bottom: Color(0xFFD6DAF8),
        foreground: Color(0xFF1A1C38),
        accent: Color(0xFF4F46E5),
      ), // 靛蓝
      CardGradient(
        top: Color(0xFFFCF8EA),
        mid: Color(0xFFF7EECF),
        bottom: Color(0xFFF0E1B5),
        foreground: Color(0xFF33270A),
        accent: Color(0xFFF59E0B),
      ), // 金
      CardGradient(
        top: Color(0xFFFBF2F8),
        mid: Color(0xFFF6E5F1),
        bottom: Color(0xFFEED3E5),
        foreground: Color(0xFF30142A),
        accent: Color(0xFFC026D3),
      ), // 梅紫
      CardGradient(
        top: Color(0xFFF7F8EB),
        mid: Color(0xFFEEF1D4),
        bottom: Color(0xFFE1E5BD),
        foreground: Color(0xFF2A2E0E),
        accent: Color(0xFF65A30D),
      ), // 橄榄
      CardGradient(
        top: Color(0xFFF0F9FB),
        mid: Color(0xFFE0F2F6),
        bottom: Color(0xFFCCE8EF),
        foreground: Color(0xFF0F2830),
        accent: Color(0xFF0891B2),
      ), // 青
      CardGradient(
        top: Color(0xFFFCF3EF),
        mid: Color(0xFFF8E5DD),
        bottom: Color(0xFFF1D4C7),
        foreground: Color(0xFF33180E),
        accent: Color(0xFFDC2626),
      ), // 锈红
    ];
  }
  if (theme == CardColorTheme.colorlab) {
    // 实验室配色自定义池：参考图的 8 款，按 8 款循环（上部浅灰、
    // 下部大色块、中间细色带；下部文字颜色按色块对比度定）；
    // 蓝、红两款下档压深到 0.75（白字 0.85 才保住 ≥ 4.5）。
    return const [
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFA785FE),
        foreground: Color(0xFF141419),
        accent: Color(0xFFA785FE),
        stripe: Color(0xFFFAD3EE),
        bottomForeground: Color(0xFF141419),
      ), // 01 紫
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFFF7BB5),
        foreground: Color(0xFF141419),
        accent: Color(0xFFFF7BB5),
        stripe: Color(0xFF179350),
        bottomForeground: Color(0xFF141419),
      ), // 02 粉
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFDDF977),
        foreground: Color(0xFF141419),
        accent: Color(0xFFDDF977),
        stripe: Color(0xFF02C062),
        bottomForeground: Color(0xFF141419),
      ), // 03 荧光黄绿
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFF405EB6),
        foreground: Color(0xFF141419),
        accent: Color(0xFF557EF2),
        stripe: Color(0xFFFE5417),
        bottomForeground: Colors.white,
      ), // 04 亮蓝（下档压深）
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFF45B4FC),
        foreground: Color(0xFF141419),
        accent: Color(0xFF45B4FC),
        stripe: Color(0xFFE0F978),
        bottomForeground: Color(0xFF141419),
      ), // 05 天蓝
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFFEE717),
        foreground: Color(0xFF141419),
        accent: Color(0xFFFEE717),
        stripe: Color(0xFFFFBB01),
        bottomForeground: Color(0xFF141419),
      ), // 06 黄
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFFF7131),
        foreground: Color(0xFF141419),
        accent: Color(0xFFFF7131),
        stripe: Color(0xFFFFE71E),
        bottomForeground: Color(0xFF141419),
      ), // 07 橙
      CardGradient(
        top: Color(0xFFF2F2F2),
        mid: Color(0xFFF2F2F2),
        bottom: Color(0xFFB92C21),
        foreground: Color(0xFF141419),
        accent: Color(0xFFF73A2C),
        stripe: Color(0xFFB5DDFF),
        bottomForeground: Colors.white,
      ), // 08 红（下档压深）
    ];
  }
  if (theme == CardColorTheme.solid) {
    // 纯色自定义池：实验室配色 8 款的大色块色做整张纯色
    // （蓝、红两款用压深后的下档色，其余用取样色；字色与
    // 实验室配色下部字色一致）。
    return const [
      CardGradient(
        top: Color(0xFFA785FE),
        mid: Color(0xFFA785FE),
        bottom: Color(0xFFA785FE),
        foreground: Color(0xFF141419),
      ), // 01 紫
      CardGradient(
        top: Color(0xFFFF7BB5),
        mid: Color(0xFFFF7BB5),
        bottom: Color(0xFFFF7BB5),
        foreground: Color(0xFF141419),
      ), // 02 粉
      CardGradient(
        top: Color(0xFFDDF977),
        mid: Color(0xFFDDF977),
        bottom: Color(0xFFDDF977),
        foreground: Color(0xFF141419),
      ), // 03 荧光黄绿
      CardGradient(
        top: Color(0xFF405EB6),
        mid: Color(0xFF405EB6),
        bottom: Color(0xFF405EB6),
        foreground: Colors.white,
      ), // 04 亮蓝（压深后的下档色）
      CardGradient(
        top: Color(0xFF45B4FC),
        mid: Color(0xFF45B4FC),
        bottom: Color(0xFF45B4FC),
        foreground: Color(0xFF141419),
      ), // 05 天蓝
      CardGradient(
        top: Color(0xFFFEE717),
        mid: Color(0xFFFEE717),
        bottom: Color(0xFFFEE717),
        foreground: Color(0xFF141419),
      ), // 06 黄
      CardGradient(
        top: Color(0xFFFF7131),
        mid: Color(0xFFFF7131),
        bottom: Color(0xFFFF7131),
        foreground: Color(0xFF141419),
      ), // 07 橙
      CardGradient(
        top: Color(0xFFB92C21),
        mid: Color(0xFFB92C21),
        bottom: Color(0xFFB92C21),
        foreground: Colors.white,
      ), // 08 红（压深后的下档色）
    ];
  }
  if (theme == CardColorTheme.badge) {
    // 徽章亮色自定义池：照片里的 12 色扁平亮色（色值从图里取准）；
    // 字色按照片里对应徽章上方小字的颜色定（亮黄取绿压深到墨绿、
    // 青蓝取浅粉微提亮、荧光绿取浅蓝压深到深青灰、深蓝取亮黄、
    // 亮红取荧光黄绿提亮到淡黄绿、浅黄取橙红压深到深棕橙；
    // 亮蓝的白字用不上、留深字）。绿与亮红压深过
    // （白字 0.85 才保住 ≥ 4.5），亮蓝下档提亮 2%。
    return const [
      CardGradient(
        top: Color(0xFFEFF0FA),
        mid: Color(0xFFEFF0FA),
        bottom: Color(0xFFEFF0FA),
        foreground: Color(0xFF141419),
      ), // 白
      CardGradient(
        top: Color(0xFF009DFA),
        mid: Color(0xFF0AA0FB),
        bottom: Color(0xFF0FA2FB),
        foreground: Color(0xFF141419),
      ), // 亮蓝（下档提亮 2%）
      CardGradient(
        top: Color(0xFFFBE920),
        mid: Color(0xFFFBE920),
        bottom: Color(0xFFFBE920),
        foreground: Color(0xFF364400),
      ), // 亮黄（字色取亮黄徽章小字的绿，压深到墨绿）
      CardGradient(
        top: Color(0xFFC5D6E4),
        mid: Color(0xFFC5D6E4),
        bottom: Color(0xFFC5D6E4),
        foreground: Color(0xFF141419),
      ), // 浅蓝灰
      CardGradient(
        top: Color(0xFF00721F),
        mid: Color(0xFF00721F),
        bottom: Color(0xFF00721F),
        foreground: Colors.white,
      ), // 绿（压深到 0.85）
      CardGradient(
        top: Color(0xFF1A6690),
        mid: Color(0xFF1A6690),
        bottom: Color(0xFF1A6690),
        foreground: Color(0xFFFCF7FE),
      ), // 青蓝（字色取青蓝徽章小字的浅粉，微提亮）
      CardGradient(
        top: Color(0xFFB5B300),
        mid: Color(0xFFB5B300),
        bottom: Color(0xFFB5B300),
        foreground: Color(0xFF08262F),
      ), // 荧光绿（字色取荧光绿徽章小字的浅蓝，压深到深青灰）
      CardGradient(
        top: Color(0xFFE7C6F1),
        mid: Color(0xFFE7C6F1),
        bottom: Color(0xFFE7C6F1),
        foreground: Color(0xFF141419),
      ), // 浅粉
      CardGradient(
        top: Color(0xFF4C4BDA),
        mid: Color(0xFF4C4BDA),
        bottom: Color(0xFF4C4BDA),
        foreground: Colors.white,
      ), // 紫
      CardGradient(
        top: Color(0xFF2D388F),
        mid: Color(0xFF2D388F),
        bottom: Color(0xFF2D388F),
        foreground: Color(0xFFDED40D),
      ), // 深蓝（字色取深蓝徽章小字的亮黄）
      CardGradient(
        top: Color(0xFFBD1625),
        mid: Color(0xFFBD1625),
        bottom: Color(0xFFBD1625),
        foreground: Color(0xFFFFFA92),
      ), // 亮红（压深到 0.9；字色取亮红徽章小字的荧光黄绿，提亮到淡黄绿）
      CardGradient(
        top: Color(0xFFE9E47A),
        mid: Color(0xFFE9E47A),
        bottom: Color(0xFFE9E47A),
        foreground: Color(0xFF6C2E08),
      ), // 浅黄（字色取浅黄徽章小字的橙红，压深到深棕橙）
      // 彩带色（照片里各徽章上的彩带装饰色，也进自定义池）：
      CardGradient(
        top: Color(0xFF0095E9),
        mid: Color(0xFF0A9BEB),
        bottom: Color(0xFF0FA2FB),
        foreground: Color(0xFF141419),
      ), // 彩带亮蓝（下档提亮 2%，深字底部行才保住 ≥ 4.5）
      CardGradient(
        top: Color(0xFFF4DF00),
        mid: Color(0xFFF4DF00),
        bottom: Color(0xFFF4DF00),
        foreground: Color(0xFF141419),
      ), // 彩带亮黄
      CardGradient(
        top: Color(0xFFAD3A1D),
        mid: Color(0xFFAD3A1D),
        bottom: Color(0xFFAD3A1D),
        foreground: Colors.white,
      ), // 彩带橙红（取样 #E64E25 压深到 0.75，白字才保住 ≥ 4.5）
      CardGradient(
        top: Color(0xFF82259E),
        mid: Color(0xFF82259E),
        bottom: Color(0xFF82259E),
        foreground: Colors.white,
      ), // 彩带紫
      CardGradient(
        top: Color(0xFF276B20),
        mid: Color(0xFF276B20),
        bottom: Color(0xFF276B20),
        foreground: Colors.white,
      ), // 彩带绿（取样 #338729 压深，白字才保住 ≥ 4.5）
      CardGradient(
        top: Color(0xFF379EFB),
        mid: Color(0xFF379EFB),
        bottom: Color(0xFF379EFB),
        foreground: Color(0xFF141419),
      ), // 彩带青蓝
      CardGradient(
        top: Color(0xFFFF7131),
        mid: Color(0xFFFF7131),
        bottom: Color(0xFFFF7131),
        foreground: Color(0xFF141419),
      ), // 彩带橙
      CardGradient(
        top: Color(0xFFFAD3EE),
        mid: Color(0xFFFAD3EE),
        bottom: Color(0xFFFAD3EE),
        foreground: Color(0xFF141419),
      ), // 彩带粉
      CardGradient(
        top: Color(0xFFB5DDFF),
        mid: Color(0xFFB5DDFF),
        bottom: Color(0xFFB5DDFF),
        foreground: Color(0xFF141419),
      ), // 彩带浅蓝
    ];
  }
  if (theme == CardColorTheme.wallet) {
    // 真实卡面版自定义池：与 vivid 池同色相、同顺序，每档都是
    // 接近实色的深色调（明度跨度 ≤ 0.08），白字；对比度逐档验算
    // ≥ 4.5（最差 6.08，金色上档；副标题最差 4.93）。
    return const [
      CardGradient(
        top: Color(0xFF7A2E44),
        mid: Color(0xFF6E283D),
        bottom: Color(0xFF5E2235),
        foreground: Colors.white,
      ), // 玫红
      CardGradient(
        top: Color(0xFF2F5D36),
        mid: Color(0xFF295130),
        bottom: Color(0xFF224528),
        foreground: Colors.white,
      ), // 草绿
      CardGradient(
        top: Color(0xFF2E4A68),
        mid: Color(0xFF28425D),
        bottom: Color(0xFF223850),
        foreground: Colors.white,
      ), // 石板蓝
      CardGradient(
        top: Color(0xFF7A482C),
        mid: Color(0xFF6D4027),
        bottom: Color(0xFF633A24),
        foreground: Colors.white,
      ), // 陶土
      CardGradient(
        top: Color(0xFF2A5E5E),
        mid: Color(0xFF245252),
        bottom: Color(0xFF1E4646),
        foreground: Colors.white,
      ), // 水绿
      CardGradient(
        top: Color(0xFF575048),
        mid: Color(0xFF4E4740),
        bottom: Color(0xFF47413A),
        foreground: Colors.white,
      ), // 暖灰
      CardGradient(
        top: Color(0xFF3A3E6A),
        mid: Color(0xFF33365D),
        bottom: Color(0xFF2E3155),
        foreground: Colors.white,
      ), // 靛蓝
      CardGradient(
        top: Color(0xFF7A5E22),
        mid: Color(0xFF6B521E),
        bottom: Color(0xFF5B461A),
        foreground: Colors.white,
      ), // 金
      CardGradient(
        top: Color(0xFF6E2F5E),
        mid: Color(0xFF622A53),
        bottom: Color(0xFF532347),
        foreground: Colors.white,
      ), // 梅紫
      CardGradient(
        top: Color(0xFF5E5E2A),
        mid: Color(0xFF525225),
        bottom: Color(0xFF45451F),
        foreground: Colors.white,
      ), // 橄榄
      CardGradient(
        top: Color(0xFF2A5E6E),
        mid: Color(0xFF245260),
        bottom: Color(0xFF1E4552),
        foreground: Colors.white,
      ), // 青
      CardGradient(
        top: Color(0xFF7E3A22),
        mid: Color(0xFF6F331E),
        bottom: Color(0xFF5F2C1A),
        foreground: Colors.white,
      ), // 锈红
    ];
  }
  if (theme == CardColorTheme.vivid) {
    return const [
      CardGradient(
        top: Color(0xFF891634),
        mid: Color(0xFF6D122A),
        bottom: Color(0xFF500D20),
        foreground: Colors.white,
      ), // 鲜玫红
      CardGradient(
        top: Color(0xFF187329),
        mid: Color(0xFF125527),
        bottom: Color(0xFF0B351B),
        foreground: Colors.white,
      ), // 鲜草绿
      CardGradient(
        top: Color(0xFF154383),
        mid: Color(0xFF113169),
        bottom: Color(0xFF0C224B),
        foreground: Colors.white,
      ), // 鲜石板蓝
      CardGradient(
        top: Color(0xFF9B4319),
        mid: Color(0xFF7C3414),
        bottom: Color(0xFF59250F),
        foreground: Colors.white,
      ), // 鲜陶土
      CardGradient(
        top: Color(0xFF136C73),
        mid: Color(0xFF0F545C),
        bottom: Color(0xFF0A3A3F),
        foreground: Colors.white,
      ), // 鲜水绿
      CardGradient(
        top: Color(0xFF6C563A),
        mid: Color(0xFF55442E),
        bottom: Color(0xFF3C3020),
        foreground: Colors.white,
      ), // 鲜暖灰
      CardGradient(
        top: Color(0xFF14199F),
        mid: Color(0xFF10157E),
        bottom: Color(0xFF0B105B),
        foreground: Colors.white,
      ), // 鲜靛蓝
      CardGradient(
        top: Color(0xFF7D6014),
        mid: Color(0xFF624910),
        bottom: Color(0xFF42310B),
        foreground: Colors.white,
      ), // 鲜金
      CardGradient(
        top: Color(0xFF7D1863),
        mid: Color(0xFF61134F),
        bottom: Color(0xFF440D39),
        foreground: Colors.white,
      ), // 鲜梅紫
      CardGradient(
        top: Color(0xFF676711),
        mid: Color(0xFF4E4E0D),
        bottom: Color(0xFF313108),
        foreground: Colors.white,
      ), // 鲜橄榄
      CardGradient(
        top: Color(0xFF12697B),
        mid: Color(0xFF0E5261),
        bottom: Color(0xFF0A3844),
        foreground: Colors.white,
      ), // 鲜青
      CardGradient(
        top: Color(0xFF913615),
        mid: Color(0xFF732A10),
        bottom: Color(0xFF501E0B),
        foreground: Colors.white,
      ), // 鲜锈红
    ];
  }
  if (theme == CardColorTheme.light) {
    return const [
      CardGradient(
        top: Color(0xFFF8D2DA),
        mid: Color(0xFFF2B2C0),
        bottom: Color(0xFFE88FA5),
        foreground: Color(0xFF3A1420),
      ), // 浅玫红
      CardGradient(
        top: Color(0xFFD2E4C4),
        mid: Color(0xFFB5D4A2),
        bottom: Color(0xFF9CC78B),
        foreground: Color(0xFF1E2F16),
      ), // 鼠尾草绿
      CardGradient(
        top: Color(0xFFC6D2E8),
        mid: Color(0xFFA6B8D8),
        bottom: Color(0xFF9DB0D4),
        foreground: Color(0xFF1B2438),
      ), // 浅石板蓝
      CardGradient(
        top: Color(0xFFF5D3B2),
        mid: Color(0xFFEDB988),
        bottom: Color(0xFFE4A973),
        foreground: Color(0xFF381E0F),
      ), // 浅陶土
      CardGradient(
        top: Color(0xFFBAE6E2),
        mid: Color(0xFF93D6CF),
        bottom: Color(0xFF6FC6BA),
        foreground: Color(0xFF0F2B28),
      ), // 浅水绿
      CardGradient(
        top: Color(0xFFDDD8CD),
        mid: Color(0xFFC8BFB1),
        bottom: Color(0xFFC0B6A6),
        foreground: Color(0xFF2A251F),
      ), // 暖浅灰
      CardGradient(
        top: Color(0xFFCDCFEF),
        mid: Color(0xFFAFB2E4),
        bottom: Color(0xFFA9ACE2),
        foreground: Color(0xFF1A1C3A),
      ), // 浅靛蓝
      CardGradient(
        top: Color(0xFFF5E4B2),
        mid: Color(0xFFEDD28A),
        bottom: Color(0xFFE0BE67),
        foreground: Color(0xFF33270C),
      ), // 浅金
      CardGradient(
        top: Color(0xFFFBE7C9),
        mid: Color(0xFFF5CF9E),
        bottom: Color(0xFFEDBE7E),
        foreground: Color(0xFF3A2410),
      ), // 浅蜜桃（新增）
      CardGradient(
        top: Color(0xFFE9D9F7),
        mid: Color(0xFFDCC0EE),
        bottom: Color(0xFFCDA9E5),
        foreground: Color(0xFF2E1B40),
      ), // 浅丁香（新增）
      CardGradient(
        top: Color(0xFFC2DFF8),
        mid: Color(0xFFA5CCF0),
        bottom: Color(0xFF8FBFEB),
        foreground: Color(0xFF12283F),
      ), // 浅天蓝（新增）
      CardGradient(
        top: Color(0xFFF7EFB9),
        mid: Color(0xFFF0DF8E),
        bottom: Color(0xFFE3CB66),
        foreground: Color(0xFF33290B),
      ), // 浅柠檬（新增）
    ];
  }
  throw ArgumentError('未知的卡片颜色主题：$theme');
}

/// 自定义类型：按 id 哈希稳定地从该主题的配色池里选一个。
CardGradient gradientForCustomType(
  String typeId, [
  CardColorTheme theme = CardColorTheme.colorlab,
]) {
  final palette = customColorPalettes(theme);
  var hash = 7;
  for (final unit in typeId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return palette[hash % palette.length];
}

/// 设置页“卡片颜色”选项里的小色块预览：该主题下四个内置类型的
/// 代表色（身份证、护照、驾驶证、保险）；月光白与白底大色块的卡面
/// 是近白的，色块改用它们的点缀色（accent），否则四个色块几乎
/// 全白、看不出区别。
List<Color> themeSwatches(CardColorTheme theme) => [
      gradientForType('id_card', theme).accent ??
          gradientForType('id_card', theme).top,
      gradientForType('passport', theme).accent ??
          gradientForType('passport', theme).top,
      gradientForType('driver_license', theme).accent ??
          gradientForType('driver_license', theme).top,
      gradientForType('insurance', theme).accent ??
          gradientForType('insurance', theme).top,
    ];
