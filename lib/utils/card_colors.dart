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
/// - [CardColorTheme.dark]：v1.0.21 第一版的 muted 深色＋白字，
///   沉稳；户口本上档由 #8A6238 微调到 #7E5A33、暗金上档由 #7D6428
///   微调到 #755E24——原值配 0.85 透明度副标题只有 4.41:1 / 4.61:1，
///   调深后 4.99:1 / 5.02:1（见 test/card_color_theme_test.dart）。
/// - [CardColorTheme.light]：2026-11-25 改亮版的浅色 pastel＋深字，
///   明亮；用户不太喜欢这套，但要求保留下来当可选项。
/// - [CardColorTheme.colorblock]：2026-11-25 第五版“白底大色块”——
///   近白卡面（上档明度 ≥ 0.9）、深字，左侧一条 84px 宽的醒目饱和
///   色块（[CardGradient.accent]，HSL 饱和度 ≥ 0.69），比月光白更
///   大胆；色块后内容左移，标题从色块右侧起。
/// - [CardColorTheme.metal]：2026-11-25 第五版“金属光泽”——
///   饱和的底色＋细腻拉丝金属光泽（见 document_card.dart 的
///   _BrushedMetalPainter，横向细线），白字；绿/青/金系顶档明度
///   压深过（0.85 副标题对比度 ≥ 4.62），像高端金属银行卡。
/// - [CardColorTheme.candy]（默认）：2026-11-25 第五版“糖果亮渐变”——
///   浅底上的亮色糖果渐变（饱和但轻快，下档提亮过，底部行在通用
///   0.067 暗角下也 ≥ 4.6），深字；与绚彩的区别是底子亮、渐变只在
///   浅色带里走，不做深色多色相。
/// - [CardColorTheme.moonwhite]：2026-11-25 第四版“月光白”——
///   近白/极浅灰卡面（上档明度 ≥ 0.94）、深字，颜色只留在右上角
///   图标与顶部一条细色带上（[CardGradient.accent]，饱和亮色，
///   HSL 饱和度 ≥ 0.69），Apple Card 钛金属那种极简高级感。
/// 用户 2026-11-25 14:01：月光白留下，绚彩与浓彩亮色删掉、再做三档
/// （即上面三档）；用户口味：不要莫兰迪、不要低饱和、不要灰调——
/// 三档新主题的上档 HSL 饱和度全部 ≥ 0.6（colorblock 点缀色 ≥ 0.65）。
///
/// 质感做法按主题走（见 document_card.dart 的分层材质）：
/// vivid 与 metal 质感最浓（光源更亮、斜光更明显、暗角更收、高光更清晰；
/// metal 另加拉丝细线层），dark/light 保留旧参数——旧版是“存起来”的，
/// 质感不动；wallet 版用另一套真实卡面做法（顶部微光＋颗粒＋底部内阴影）。
/// moonwhite、colorblock、candy 质感最轻（光源与斜光都很淡、暗角只 0.04，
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

  /// 金属光泽：拉丝金属质感，饱和底色＋细腻拉丝光泽。
  metal('metal', '金属光泽'),

  /// 糖果亮渐变（默认）：浅底上的亮色糖果渐变，饱和但轻快。
  candy('candy', '糖果亮渐变'),

  /// 新版深色·鲜明。
  vivid('vivid', '深色'),

  /// 旧版深色 muted（保留为可选项）。
  dark('dark', '深色·柔和'),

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
      case 'metal':
        return metal;
      case 'candy':
        return candy;
      case 'vivid':
        return vivid;
      case 'dark':
        return dark;
      case 'light':
        return light;
      case 'wallet':
        return wallet;
      default:
        // 盘里没有值或值非法时默认糖果亮渐变。
        return candy;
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
  final Color? accent;

  LinearGradient get gradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [top, mid, bottom],
        stops: const [0.0, 0.55, 1.0],
      );
}

/// 内置证件类型的配色（默认糖果亮渐变主题；新版深色鲜明传
/// [CardColorTheme.vivid]，旧深色传 [CardColorTheme.dark]，
/// 浅色传 [CardColorTheme.light]，月光白传
/// [CardColorTheme.moonwhite]，白底大色块传
/// [CardColorTheme.colorblock]，金属光泽传 [CardColorTheme.metal]，
/// 糖果亮渐变传 [CardColorTheme.candy]）。
CardGradient gradientForType(
  String typeId, [
  CardColorTheme theme = CardColorTheme.candy,
]) {
  if (theme == CardColorTheme.light) return _lightGradientForType(typeId);
  if (theme == CardColorTheme.dark) return _darkGradientForType(typeId);
  if (theme == CardColorTheme.vivid) return _vividGradientForType(typeId);
  if (theme == CardColorTheme.moonwhite) {
    return _moonwhiteGradientForType(typeId);
  }
  if (theme == CardColorTheme.colorblock) {
    return _colorblockGradientForType(typeId);
  }
  if (theme == CardColorTheme.metal) {
    return _metalGradientForType(typeId);
  }
  if (theme == CardColorTheme.candy) {
    return _candyGradientForType(typeId);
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

/// 金属光泽主题（2026-11-25 第五版）：饱和的底色＋细腻拉丝金属光泽
/// （document_card.dart 的 _BrushedMetalPainter），白字；绿/青/金系
/// 顶档明度压深过（0.85 副标题对比度 ≥ 4.62），像高端金属银行卡。
/// 对比度逐档验算 ≥ 4.5（最差 4.62，户口本副标题）。
CardGradient _metalGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：金属宝蓝。
      return const CardGradient(
        top: Color(0xFF1D4ED8),
        mid: Color(0xFF1A45C0),
        bottom: Color(0xFF153A9E),
        foreground: Colors.white,
      );
    case 'passport':
      // 护照：金属正红。
      return const CardGradient(
        top: Color(0xFFB91C1C),
        mid: Color(0xFFA11717),
        bottom: Color(0xFF871212),
        foreground: Colors.white,
      );
    case 'driver_license':
      // 驾驶证：金属绿（顶档压深保副标题对比度）。
      return const CardGradient(
        top: Color(0xFF047354),
        mid: Color(0xFF03684B),
        bottom: Color(0xFF02543C),
        foreground: Colors.white,
      );
    case 'bank_card':
      // 银行卡：金属靛蓝（饱和度提到 0.67，区别于 vivid 的石板蓝）。
      return const CardGradient(
        top: Color(0xFF3B2FD6),
        mid: Color(0xFF3A31B2),
        bottom: Color(0xFF2F2792),
        foreground: Colors.white,
      );
    case 'social_security':
      // 社保卡：金属青（顶档压深保副标题对比度）。
      return const CardGradient(
        top: Color(0xFF0D6F8A),
        mid: Color(0xFF0C647C),
        bottom: Color(0xFF0A5266),
        foreground: Colors.white,
      );
    case 'household':
      // 户口本：金属琥珀（顶档压深保副标题对比度）。
      return const CardGradient(
        top: Color(0xFFA64C08),
        mid: Color(0xFF9C4708),
        bottom: Color(0xFF7E3906),
        foreground: Colors.white,
      );
    case 'insurance':
      // 保险：金属紫。
      return const CardGradient(
        top: Color(0xFF7E22CE),
        mid: Color(0xFF6D1DB2),
        bottom: Color(0xFF5B1894),
        foreground: Colors.white,
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.metal);
  }
}

/// 糖果亮渐变主题（2026-11-25 第五版）：浅底上的亮色糖果渐变，
/// 饱和但轻快（上档 HSL 饱和度 ≥ 0.6），深字；与已删的绚彩的区别
/// 是底子亮、渐变只在浅色带里走，不做深色多色相。下档提亮过，
/// 底部行在通用 0.067 暗角下也 ≥ 4.6。对比度逐档验算 ≥ 4.5
/// （最差 4.60，身份证底部行）。
CardGradient _candyGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：天空糖果蓝。
      return const CardGradient(
        top: Color(0xFFBFDBFE),
        mid: Color(0xFF93C5FD),
        bottom: Color(0xFF73B0FB),
        foreground: Color(0xFF0F2540),
      );
    case 'passport':
      // 护照：草莓糖果红。
      return const CardGradient(
        top: Color(0xFFFECACA),
        mid: Color(0xFFFCA5A5),
        bottom: Color(0xFFF97F7F),
        foreground: Color(0xFF3A0E0E),
      );
    case 'driver_license':
      // 驾驶证：薄荷糖果绿。
      return const CardGradient(
        top: Color(0xFFA7F3D0),
        mid: Color(0xFF6EE7B7),
        bottom: Color(0xFF34D399),
        foreground: Color(0xFF06281A),
      );
    case 'bank_card':
      // 银行卡：薰衣草糖果蓝。
      return const CardGradient(
        top: Color(0xFFC7D2FE),
        mid: Color(0xFFA5B4FC),
        bottom: Color(0xFF8E98F9),
        foreground: Color(0xFF141738),
      );
    case 'social_security':
      // 社保卡：冰爽糖果青。
      return const CardGradient(
        top: Color(0xFFA5F3FC),
        mid: Color(0xFF67E8F9),
        bottom: Color(0xFF22D3EE),
        foreground: Color(0xFF082A30),
      );
    case 'household':
      // 户口本：柠檬糖果黄。
      return const CardGradient(
        top: Color(0xFFFDE68A),
        mid: Color(0xFFFCD34D),
        bottom: Color(0xFFFBBF24),
        foreground: Color(0xFF2E2005),
      );
    case 'insurance':
      // 保险：葡萄糖果紫（下档提亮保底部行对比度）。
      return const CardGradient(
        top: Color(0xFFDDD6FE),
        mid: Color(0xFFC4B5FD),
        bottom: Color(0xFFAE96FB),
        foreground: Color(0xFF1E1238),
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.candy);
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

/// 旧版深色 muted 主题（v1.0.21 第一版原值，保留为可选项）。
CardGradient _darkGradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：深海蓝。
      return const CardGradient(
        top: Color(0xFF3D5A80),
        mid: Color(0xFF2F4A6B),
        bottom: Color(0xFF22344E),
        foreground: Colors.white,
      );
    case 'passport':
      // 护照：酒红。
      return const CardGradient(
        top: Color(0xFF7D3B3B),
        mid: Color(0xFF6B2F2F),
        bottom: Color(0xFF542424),
        foreground: Colors.white,
      );
    case 'driver_license':
      // 驾驶证：墨绿。
      return const CardGradient(
        top: Color(0xFF2F6B4A),
        mid: Color(0xFF27583D),
        bottom: Color(0xFF1D4230),
        foreground: Colors.white,
      );
    case 'bank_card':
      // 银行卡：石墨。
      return const CardGradient(
        top: Color(0xFF52525B),
        mid: Color(0xFF3F3F46),
        bottom: Color(0xFF2A2A30),
        foreground: Colors.white,
      );
    case 'social_security':
      // 社保卡：青钢蓝。
      return const CardGradient(
        top: Color(0xFF2A6E7E),
        mid: Color(0xFF225D6B),
        bottom: Color(0xFF1A4854),
        foreground: Colors.white,
      );
    case 'household':
      // 户口本：古铜（上档微调，见文件头注释）。
      return const CardGradient(
        top: Color(0xFF7E5A33),
        mid: Color(0xFF6B4A2A),
        bottom: Color(0xFF523A20),
        foreground: Colors.white,
      );
    case 'insurance':
      // 保险：烟紫。
      return const CardGradient(
        top: Color(0xFF6E4E70),
        mid: Color(0xFF5A3E5D),
        bottom: Color(0xFF463047),
        foreground: Colors.white,
      );
    default:
      return gradientForCustomType(typeId, CardColorTheme.dark);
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

/// 自定义类型的配色池：每套主题 12 色。
/// moonwhite 池：近白微色底＋深字＋饱和亮色点缀（accent），
/// 与 vivid 池同色相、同顺序；colorblock 池：近白微色底＋深字＋
/// 左侧饱和大色块（accent），与 moonwhite 池同色相、同顺序，
/// 底色微调过（两套浅底主题的自定义卡不撞色）；metal 池：
/// 饱和中深底色＋白字＋拉丝光泽，与 vivid 池同色相、同顺序，
/// 绿/青/金系顶档压深过（0.85 副标题对比度 ≥ 4.62）；
/// candy 池：浅底糖果渐变＋深字，与 vivid 池同色相、同顺序，
/// 下档提亮过（底部行在通用 0.067 暗角下也 ≥ 4.6）；
/// wallet 池是真实卡面版：与 vivid 池一一对应色相、同顺序，
/// 但每档都是接近实色的深色调（同色相、更克制、明度跨度 ≤ 0.08）；
/// vivid 池是新版深色高饱和版，与旧深色池一一对应色相、同顺序
/// （暗玫红→鲜玫红……深锈红→鲜锈红）；深色池是 v1.0.21 原版的
/// 8 色 muted 深色（原值未留档，按同亮度带重建）＋新增 4 色
/// （深梅紫、深橄榄、深青、深锈红）；浅色池是改亮版的 8 色＋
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
  if (theme == CardColorTheme.metal) {
    // 金属光泽自定义池：饱和中深底色＋白字＋拉丝光泽，与 vivid 池
    // 同色相、同顺序；绿/青/金系顶档压深过（0.85 副标题 ≥ 4.62）。
    return const [
      CardGradient(
        top: Color(0xFF9F1239),
        mid: Color(0xFF88102F),
        bottom: Color(0xFF6E0D26),
        foreground: Colors.white,
      ), // 玫红
      CardGradient(
        top: Color(0xFF166534),
        mid: Color(0xFF12542B),
        bottom: Color(0xFF0E4222),
        foreground: Colors.white,
      ), // 草绿
      CardGradient(
        top: Color(0xFF1E40AF),
        mid: Color(0xFF1A3696),
        bottom: Color(0xFF142C7A),
        foreground: Colors.white,
      ), // 石板蓝
      CardGradient(
        top: Color(0xFF9A3412),
        mid: Color(0xFF7F2D10),
        bottom: Color(0xFF65230D),
        foreground: Colors.white,
      ), // 陶土
      CardGradient(
        top: Color(0xFF0E716A),
        mid: Color(0xFF0C5F59),
        bottom: Color(0xFF094A45),
        foreground: Colors.white,
      ), // 水绿（顶档压深过）
      CardGradient(
        top: Color(0xFF92400E),
        mid: Color(0xFF7C360C),
        bottom: Color(0xFF622A09),
        foreground: Colors.white,
      ), // 暖棕
      CardGradient(
        top: Color(0xFF2F27B8),
        mid: Color(0xFF2E2889),
        bottom: Color(0xFF241F6E),
        foreground: Colors.white,
      ), // 靛蓝（饱和度提到 0.65）
      CardGradient(
        top: Color(0xFF915806),
        mid: Color(0xFF854D05),
        bottom: Color(0xFF683D04),
        foreground: Colors.white,
      ), // 金（顶档压深过）
      CardGradient(
        top: Color(0xFF86198F),
        mid: Color(0xFF6E1476),
        bottom: Color(0xFF57105D),
        foreground: Colors.white,
      ), // 梅紫
      CardGradient(
        top: Color(0xFF47720E),
        mid: Color(0xFF3F660C),
        bottom: Color(0xFF31500A),
        foreground: Colors.white,
      ), // 橄榄（顶档压深过）
      CardGradient(
        top: Color(0xFF155E75),
        mid: Color(0xFF114C5F),
        bottom: Color(0xFF0D3B4B),
        foreground: Colors.white,
      ), // 青
      CardGradient(
        top: Color(0xFF991B1B),
        mid: Color(0xFF7F1515),
        bottom: Color(0xFF651111),
        foreground: Colors.white,
      ), // 锈红
    ];
  }
  if (theme == CardColorTheme.candy) {
    // 糖果亮渐变自定义池：浅底糖果渐变＋深字，与 vivid 池同色相、
    // 同顺序；下档提亮过（底部行在通用 0.067 暗角下也 ≥ 4.6）。
    return const [
      CardGradient(
        top: Color(0xFFFBCFE8),
        mid: Color(0xFFF9A8D4),
        bottom: Color(0xFFF57DBC),
        foreground: Color(0xFF3B0F24),
      ), // 玫红（下档提亮过）
      CardGradient(
        top: Color(0xFFBBF7D0),
        mid: Color(0xFF86EFAC),
        bottom: Color(0xFF4ADE80),
        foreground: Color(0xFF0B2E16),
      ), // 草绿
      CardGradient(
        top: Color(0xFFBFDBFE),
        mid: Color(0xFF93C5FD),
        bottom: Color(0xFF73B0FB),
        foreground: Color(0xFF0F2540),
      ), // 石板蓝（下档提亮过）
      CardGradient(
        top: Color(0xFFFED7AA),
        mid: Color(0xFFFDBA74),
        bottom: Color(0xFFFB923C),
        foreground: Color(0xFF331A06),
      ), // 陶土
      CardGradient(
        top: Color(0xFF99F6E4),
        mid: Color(0xFF5EEAD4),
        bottom: Color(0xFF2DD4BF),
        foreground: Color(0xFF0A2B26),
      ), // 水绿
      CardGradient(
        top: Color(0xFFFDE68A),
        mid: Color(0xFFFCD34D),
        bottom: Color(0xFFFBBF24),
        foreground: Color(0xFF2E2005),
      ), // 暖棕
      CardGradient(
        top: Color(0xFFC7D2FE),
        mid: Color(0xFFA5B4FC),
        bottom: Color(0xFF8E98F9),
        foreground: Color(0xFF141738),
      ), // 靛蓝（下档提亮过）
      CardGradient(
        top: Color(0xFFFEF08A),
        mid: Color(0xFFFDE047),
        bottom: Color(0xFFFACC15),
        foreground: Color(0xFF2B2103),
      ), // 金
      CardGradient(
        top: Color(0xFFE9D5FF),
        mid: Color(0xFFD8B4FE),
        bottom: Color(0xFFCE93FD),
        foreground: Color(0xFF2A1038),
      ), // 梅紫（下档提亮过）
      CardGradient(
        top: Color(0xFFD9F99D),
        mid: Color(0xFFBEF264),
        bottom: Color(0xFFA3E635),
        foreground: Color(0xFF1F2A05),
      ), // 橄榄
      CardGradient(
        top: Color(0xFFA5F3FC),
        mid: Color(0xFF67E8F9),
        bottom: Color(0xFF22D3EE),
        foreground: Color(0xFF082A30),
      ), // 青
      CardGradient(
        top: Color(0xFFFECACA),
        mid: Color(0xFFFCA5A5),
        bottom: Color(0xFFF97F7F),
        foreground: Color(0xFF3A0E0E),
      ), // 锈红（下档提亮过）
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
  return const [
    CardGradient(
      top: Color(0xFF6B2D3D),
      mid: Color(0xFF5A2533),
      bottom: Color(0xFF47202B),
      foreground: Colors.white,
    ), // 暗玫红
    CardGradient(
      top: Color(0xFF3F5A44),
      mid: Color(0xFF33493A),
      bottom: Color(0xFF28382E),
      foreground: Colors.white,
    ), // 暗鼠尾草绿
    CardGradient(
      top: Color(0xFF33455E),
      mid: Color(0xFF2A3850),
      bottom: Color(0xFF212C40),
      foreground: Colors.white,
    ), // 暗石板蓝
    CardGradient(
      top: Color(0xFF7A4A33),
      mid: Color(0xFF653D2B),
      bottom: Color(0xFF4F3023),
      foreground: Colors.white,
    ), // 暗陶土
    CardGradient(
      top: Color(0xFF24565A),
      mid: Color(0xFF1E484D),
      bottom: Color(0xFF17393D),
      foreground: Colors.white,
    ), // 暗水绿
    CardGradient(
      top: Color(0xFF55504A),
      mid: Color(0xFF46423D),
      bottom: Color(0xFF38342F),
      foreground: Colors.white,
    ), // 暗暖灰
    CardGradient(
      top: Color(0xFF3D3F6E),
      mid: Color(0xFF32345C),
      bottom: Color(0xFF282A49),
      foreground: Colors.white,
    ), // 暗靛蓝
    CardGradient(
      top: Color(0xFF755E24),
      mid: Color(0xFF634E1E),
      bottom: Color(0xFF4E3D18),
      foreground: Colors.white,
    ), // 暗金（上档微调，见文件头注释）
    CardGradient(
      top: Color(0xFF5E2F52),
      mid: Color(0xFF4D2744),
      bottom: Color(0xFF3C1F36),
      foreground: Colors.white,
    ), // 深梅紫（新增）
    CardGradient(
      top: Color(0xFF56562A),
      mid: Color(0xFF474723),
      bottom: Color(0xFF37371C),
      foreground: Colors.white,
    ), // 深橄榄（新增）
    CardGradient(
      top: Color(0xFF1F5A66),
      mid: Color(0xFF1A4A55),
      bottom: Color(0xFF143A44),
      foreground: Colors.white,
    ), // 深青（新增）
    CardGradient(
      top: Color(0xFF7C3A22),
      mid: Color(0xFF66301D),
      bottom: Color(0xFF4F2617),
      foreground: Colors.white,
    ), // 深锈红（新增）
  ];
}

/// 自定义类型：按 id 哈希稳定地从该主题的配色池里选一个。
CardGradient gradientForCustomType(
  String typeId, [
  CardColorTheme theme = CardColorTheme.candy,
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
