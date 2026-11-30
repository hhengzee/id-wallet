import 'dart:math' show Random, pi;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/card_color_theme_service.dart';
import '../utils/card_colors.dart';
import '../utils/format.dart';

/// 证件类型图标映射（内置类型用语义图标，自定义类型用通用图标）。
IconData iconForType(String iconKey) {
  switch (iconKey) {
    case 'id_card':
      return Icons.badge_outlined;
    case 'passport':
      return Icons.book_outlined;
    case 'driver_license':
      return Icons.drive_eta_outlined;
    case 'bank_card':
      return Icons.credit_card_outlined;
    case 'social_security':
      return Icons.health_and_safety_outlined;
    case 'household':
      return Icons.home_outlined;
    case 'insurance':
      return Icons.shield_outlined;
    case 'custom':
    default:
      return Icons.folder_outlined;
  }
}

/// 卡片副标题（参考随身卡夹排版）：
/// - 银行卡：银行名＋卡类（第 4 条，如“招商银行储蓄卡”）；只有银行名
///   时只显示银行名，只有卡类时只显示卡类；两者都没有时显示“尾号XXXX”
///   兜底；号码也没有时返回 null（不占位置）。
/// - 保险：保单名称（去掉括号段，如“机动车商业保险保险单（电子保单）”
///   显示为“机动车商业保险保险单”）；没有保单名称时回落到有效期逻辑。
/// - 其他证件显示有效期（起止都有时 “2020.09-2023.06”，只有截止时 “2028-09-08”）；
/// - 号码和日期都没有时返回 null（不占位置）。
///
/// 副标题只在展开态显示（第 9 条 v1.0.18）→ 第 4 条 v1.0.19 改为全览
/// 和展开都显示：用户靠它分辨不同的卡，折叠露出态不再只显示大字。
/// 由调用方传 [WalletCard.showSubtitle]，首页现在恒传 true。
/// 去掉名称里的括号段：全角（）、半角 ()，含括号内的空格；循环去掉
/// 直到没有成对括号为止（可处理多段与嵌套），再把多余空白并成一格。
/// 如“机动车商业保险保险单（电子保单）”→“机动车商业保险保险单”。
String _stripParenthetical(String text) {
  final fullWidth = RegExp(r'（[^（）]*）');
  final halfWidth = RegExp(r'\([^()]*\)');
  var result = text;
  var previous = '';
  while (previous != result) {
    previous = result;
    result = result.replaceAll(fullWidth, '').replaceAll(halfWidth, '');
  }
  return result.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String? cardSubtitleFor(DocumentRecord doc) {
  final number = doc.number.trim();
  final start = validityStartOf(
    issueDate: doc.issueDate,
    periodText: doc.fields['valid_period'],
  );
  final end = doc.expiryDate;
  if (doc.typeId == 'bank_card') {
    final bankName = (doc.fields['bank_name'] ?? '').trim();
    final cardType = (doc.fields['card_type'] ?? '').trim();
    final bankAndType = '$bankName$cardType'.trim();
    if (bankAndType.isNotEmpty) return bankAndType;
    if (number.length >= 4) {
      return '尾号${number.substring(number.length - 4)}';
    }
    return null;
  }
  if (doc.typeId == 'insurance') {
    final policyName = _stripParenthetical(doc.fields['policy_name'] ?? '');
    if (policyName.isNotEmpty) return policyName;
  }
  if (start != null && end != null) {
    return formatDateText('${_yearMonth(start)}-${_yearMonth(end)}');
  }
  if (end != null) return formatDate(end);
  if (start != null) return formatDate(start);
  if (number.length >= 4) {
    return '尾号${number.substring(number.length - 4)}';
  }
  return null;
}

String _yearMonth(DateTime d) =>
    '${d.year}.${d.month.toString().padLeft(2, '0')}';

/// 钱包卡片圆角（第 9 条 v1.0.21：20→24，稍大一点；全套卡片、
/// 左滑操作区底色、展开面板统一用它，照片等小元素另用小圆角）。
const double kWalletCardRadius = 24;

/// 钱包风格的证件卡片：圆角、渐变配色、柔和阴影，样式参考 Apple Wallet。
///
/// 正面排版（参考随身卡夹）：左上角大字类型名加粗、紧跟其后的小字副标题
/// 在同一行（第 9 条 v1.0.18：基线对齐，副标题过长时截断，不挤占右上角
/// 图标；第 4 条 v1.0.19：折叠露出态也显示副标题，用来分辨不同的卡），
/// 右上角只留小图标；所有卡片一样大。
class WalletCard extends StatelessWidget {
  const WalletCard({
    super.key,
    required this.doc,
    required this.typeName,
    required this.typeIcon,
    this.showNumber = false,
    this.showSubtitle = true,
    this.onTap,
    this.heroTag,
  });

  final DocumentRecord doc;
  final String typeName;
  final String typeIcon;

  /// true 显示完整号码，false 打码显示。
  final bool showNumber;

  /// true 显示副标题（详情页、展开态、首页全览都显示，
  /// 第 4 条 v1.0.19：折叠态也显示，用来分辨不同的卡），
  /// false 只显示大字证件名。
  final bool showSubtitle;
  final VoidCallback? onTap;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    // 卡片颜色跟随当前主题（2026-11-25：设置里可切换八套主题）：
    // 监听 CardColorThemeService 的 notifier，设置页一点即换色，
    // 不用重启；首页卡堆、详情页用的都是同一个 WalletCard，
    // 两处一起换。
    return ValueListenableBuilder<CardColorTheme>(
      valueListenable: CardColorThemeService.instance.notifier,
      builder: (context, theme, _) => _buildCard(context, theme),
    );
  }

  Widget _buildCard(BuildContext context, CardColorTheme theme) {
    final gradient = gradientForType(doc.typeId, theme);
    // 卡面前景色（第 8 条 v1.0.21）：每种底色配指定的 on* 色，
    // 不再全写死白色——浅底用深色、深底用白色（见 card_colors.dart）。
    final onCard = gradient.foreground;
    // 点缀色（月光白与白底大色块有）：月光白是右上角图标与顶部细色带，
    // 白底大色块是左侧大色块与右上角图标；其他元素仍用前景色。
    // 实验室配色也用点缀色：大色块的颜色（右上角图标用它）。
    final accent = gradient.accent;
    // 实验室配色专属：下部大色块上的文字颜色（白字或深字，按色块
    // 对比度定）；其他主题为 null，下部直接用前景色。
    final bottomOnCard = gradient.bottomForeground ?? onCard;
    final subtitle = cardSubtitleFor(doc);
    // 分层材质的强度按主题走（2026-11-25 第二版）：
    // vivid（新版深色）质感更浓——光源更亮、斜光更明显、暗角更收、
    // 高光更清晰。浅色保留旧参数（它是“存起来”的版本，质感不动）。
    // wallet（真实卡面，2026-11-25 第三版）走另一套做法：
    // 顶部微光＋细腻颗粒＋底部内阴影＋顶部 1px 高光边，
    // 像光落在实体卡面上，不要“设计感渐变卡片”的味道。
    // moonwhite（月光白）、colorblock（白底大色块）质感最轻：
    // 光源与斜光都很淡、暗角只 0.04，近白/浅底经不起强光；
    // 月光白顶部高光边不要（白底上看不见），改由点缀色细带来收边；
    // 白底大色块也不要高光边（左侧色块收边），内容左移让出色块。
    // colorlab（实验室配色）与 badge（徽章亮色）也走轻质感：
    // 实验室配色上部是浅灰、下部是大色块，暗角只 0.04（下部 0.85
    // 白字/深字配下档要保住 ≥ 4.5）；徽章亮色是扁平实色，
    // 暗角 0.04、顶部保留 1px 高光边。
    final richTexture = theme == CardColorTheme.vivid;
    final walletTexture = theme == CardColorTheme.wallet;
    final moonwhiteTexture = theme == CardColorTheme.moonwhite;
    final colorblockTexture = theme == CardColorTheme.colorblock;
    final colorlabTexture = theme == CardColorTheme.colorlab;
    final badgeTexture = theme == CardColorTheme.badge;
    // 浅底四套（月光白、白底大色块、实验室配色、徽章亮色）
    // 共用轻质感参数。
    final lightTexture = moonwhiteTexture ||
        colorblockTexture ||
        colorlabTexture ||
        badgeTexture;
    final card = Container(
      height: 200,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kWalletCardRadius),
        // 实验室配色：背景不是对角渐变，是上部浅灰的纯色底，
        // 下部大色块与细色带由下面两层 Positioned 画（见 ⑨⑩），
        // 所以这里只给纯色，不挂渐变。
        color: colorlabTexture ? gradient.top : null,
        gradient: colorlabTexture ? null : gradient.gradient,
        // 细边：前景色低透明度描边，比白边更贴合底色（浅底不刺眼）；
        // 月光白与白底大色块再淡一档（0.12），近白卡面只要一道很轻的边。
        border: Border.all(
          color: onCard.withValues(
              alpha: moonwhiteTexture || colorblockTexture ? 0.12 : 0.28),
        ),
      ),
      // 圆角裁剪（第 9 条 v1.0.21）：光影层与右下角大图标都收进圆角内，
      // 不让它们从圆角外漏出来（之前只靠各层自己的圆角装饰兜底）。
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kWalletCardRadius),
        child: Stack(
          children: [
            // ⑨ 实验室配色专属：下部大色块（高 78px，约占卡面 39%），
            // 从取准的大色块色（accent）渐变到下档（bottom；蓝、红两款
            // 下档压深到 0.75，白字 0.85 才保住 ≥ 4.5）。
            // 画在质感层下面，质感层统一盖在上面。
            if (colorlabTexture && accent != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 78,
                child: Container(
                  height: 78,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [accent, gradient.bottom],
                    ),
                  ),
                ),
              ),
            // ⑩ 实验室配色专属：上部浅灰与下部大色块之间一条 6px 细色带
            // （stripe），按参考图的结构画在色块顶沿。
            if (colorlabTexture && gradient.stripe != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 78,
                height: 6,
                child: Container(height: 6, color: gradient.stripe),
              ),
            // 分层材质（第 8 条 v1.0.21，全套统一做法；都是纯渐变容器，
            // 不用 BackdropFilter/Opacity，卡片光栅已缓存、代价低）：
            // ① 左上柔和光源（径向高光，像光从左上方照在卡面上）；
            // vivid 版更亮、覆盖更广，光源更有存在感。
            // 真实卡面版：改成顶部微光（竖向、像光从上方落在实体卡上），
            // 不做左上径向光源。
            // 浅底五套：光源很淡（0.10），近白/浅底经不起强光。
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: walletTexture
                      ? const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color.fromRGBO(255, 255, 255, 0.10),
                            Color.fromRGBO(255, 255, 255, 0.0),
                          ],
                          stops: [0.0, 0.45],
                        )
                      : RadialGradient(
                          center: const Alignment(-0.7, -0.9),
                          radius: richTexture ? 1.3 : 1.1,
                          colors: [
                            Color.fromRGBO(255, 255, 255,
                                richTexture
                                    ? 0.26
                                    : lightTexture
                                        ? 0.10
                                        : 0.16),
                            const Color.fromRGBO(255, 255, 255, 0.0),
                          ],
                          stops: richTexture
                              ? const [0.0, 0.65]
                              : const [0.0, 0.7],
                        ),
                ),
              ),
            ),
            // ② 斜向微光（液态玻璃高光，左上到右下逐渐消失）；
            // vivid 版更明显，但峰值 0.30 不过曝。
            // 真实卡面版：不要斜向微光（实体卡没有这道光）。
            // 浅底五套：只留 0.08 的淡光，浅底上太亮会发灰。
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(
                          alpha: walletTexture
                              ? 0.0
                              : richTexture
                                  ? 0.30
                                  : lightTexture
                                      ? 0.08
                                      : 0.18),
                      Colors.white.withValues(alpha: 0.0),
                    ],
                    stops: richTexture
                        ? const [0.0, 0.6]
                        : const [0.0, 0.55],
                  ),
                ),
              ),
            ),
            // ③ 底部暗角（下方压暗一档，卡面有前后纵深）；
            // vivid 版收一点（0.10→0.06、从 0.62 起），不抢底色。
            // 真实卡面版：底部内阴影（只压最下面一小段、0.14），
            // 像实体卡底沿的阴影。
            // 浅底五套：只压 0.04——亮底配深字，暗角太深
            // 会吃掉底部一行（号码与有效期）的对比度。
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.0),
                      Colors.black.withValues(
                          alpha: walletTexture
                              ? 0.14
                              : richTexture
                                  ? 0.06
                                  : lightTexture
                                      ? 0.04
                                      : 0.10),
                    ],
                    stops: walletTexture
                        ? const [0.82, 1.0]
                        : richTexture
                            ? const [0.62, 1.0]
                            : lightTexture
                                ? const [0.70, 1.0]
                                : const [0.55, 1.0],
                  ),
                ),
              ),
            ),
            // ④ 顶部 1px 高光边（光线掠过卡片顶沿，材质感的点睛）；
            // vivid 版更清晰：更亮（0.55）、更粗（1.5px）。
            // 真实卡面版：1px、0.5（实体卡顶沿的一道亮边）。
            // 月光白与白底大色块：不要高光边（白底上看不见；
            // 色块主题由左侧色块收边）；实验室配色也不要高光边
            // （上部是浅灰，参考图里没有这道边）；徽章亮色保留。
            if (!moonwhiteTexture && !colorblockTexture && !colorlabTexture)
              Positioned(
                top: 0,
                left: 16,
                right: 16,
                child: Container(
                  height: richTexture ? 1.5 : 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0.0),
                        Colors.white.withValues(
                            alpha: walletTexture
                                ? 0.5
                                : richTexture
                                    ? 0.55
                                    : 0.35),
                        Colors.white.withValues(alpha: 0.0),
                      ],
                      stops: const [0.0, 0.5, 1.0],
                    ),
                  ),
                ),
              ),
            // ⑤ 细腻颗粒（只真实卡面有）：磨砂颗粒，像实体卡的表面
            // 纹理；透明度很低，不影响文字清晰度。
            if (walletTexture)
              Positioned.fill(
                child: CustomPaint(painter: _GrainPainter()),
              ),
            // ⑦ 月光白专属：顶部一条 5px 细色带（点缀色），卡面是近白的，
            // 颜色只留在这里与右上角图标上；ClipRRect 已把顶部两角
            // 收进卡片圆角，不用再单独处理。
            if (moonwhiteTexture && accent != null)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(height: 5, color: accent),
              ),
            // ⑧ 白底大色块专属：左侧一条 84px 宽的饱和色块（点缀色），
            // 通高；内容区左移 104px（见下方 padding），标题从色块
            // 右侧起；ClipRRect 把左侧两角收进卡片圆角。
            if (colorblockTexture && accent != null)
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                child: Container(width: 84, color: accent),
              ),
            // ⑪ 徽章亮色专属：四种形状的小碎片（小实心圆点、方正小
            // 方块、竖向短波浪条、细小圈形弯钩，见 card_colors.dart
            // 的 BadgeConfettiShape——照片里方形徽章上的装饰就是这
            // 些撒在整块徽章上的小碎片），散布全卡，不压文字；画在
            // 质感层之上、文字之下，颜色见 card_colors.dart 的
            // badgeConfettiForType。
            if (badgeTexture)
              Positioned.fill(
                child: CustomPaint(
                  key: const ValueKey('badge-confetti'),
                  painter: _BadgeConfettiPainter(
                    badgeConfettiForType(doc.typeId),
                    gradient.top,
                  ),
                ),
              ),
            // 右下角淡淡的大图标装饰，保持克制；落在下部大色块上时
            // （实验室配色）用下部文字色，只做装饰，不参与对比度。
            Positioned(
              right: -12,
              bottom: -18,
              child: Icon(
                iconForType(typeIcon),
                size: 120,
                color: bottomOnCard.withValues(alpha: 0.07),
              ),
            ),
          Padding(
            // 白底大色块：左侧 84px 色块，内容左移 104px（色块＋20 间距），
            // 标题从色块右侧起；其他主题左 20。
            padding: EdgeInsets.fromLTRB(
                colorblockTexture ? 104 : 20, 18, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 顶部：左大字证件名 + 紧跟其后的小字副标题（同一行，
                // 第 9 条），右证件类型 + 小图标。
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      // 标题行：大字证件名 + 小字副标题同一行、基线对齐；
                      // 副标题过长时截断（Flexible + ellipsis），不挤占
                      // 右上角的图标；折叠态不显示副标题（showSubtitle）。
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            flex: 0,
                            child: Text(
                              typeName,
                              style: TextStyle(
                                color: onCard,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (subtitle != null && showSubtitle)
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Text(
                                  subtitle,
                                  style: TextStyle(
                                    color: onCard.withValues(alpha: 0.85),
                                    fontSize: 13,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Icon(
                          iconForType(typeIcon),
                          // 月光白、白底大色块与实验室配色：图标用点缀色
                          // （卡面近白或上部浅灰，颜色只留在这里与
                          // 色带/色块/大色块上）；
                          // 其他主题用前景色。
                          color: accent ?? onCard.withValues(alpha: 0.9),
                          size: 20,
                        ),
                        if (doc.isExpiringSoon) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: onCard.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.warning_amber_rounded,
                                    size: 13, color: onCard),
                                const SizedBox(width: 3),
                                Text(
                                  doc.isExpired ? '已过期' : '即将到期',
                                  style: TextStyle(
                                    color: onCard,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const Spacer(),
                // 底部一行（号码与有效期）：落在下部大色块上时
                // （实验室配色）用下部文字色（白字或深字，按色块
                // 对比度定）；其他主题与前景色一致。
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        showNumber
                            ? (doc.number.isEmpty ? '未填写号码' : doc.number)
                            : maskNumber(doc.number),
                        style: TextStyle(
                          color: bottomOnCard.withValues(alpha: 0.85),
                          fontSize: 15,
                          letterSpacing: 1.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (doc.expiryDate != null)
                      Text(
                        '有效期至 ${formatDate(doc.expiryDate)}',
                        style: TextStyle(
                          color: bottomOnCard.withValues(alpha: 0.85),
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );

    final tappable = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(kWalletCardRadius),
        onTap: onTap,
        child: card,
      ),
    );

    if (heroTag == null) return tappable;
    return Hero(tag: heroTag!, child: tappable);
  }
}

/// 真实卡面颗粒：细腻的磨砂颗粒，像实体卡的表面纹理。
/// 点位按固定种子生成，同一张卡每次画出来一样；白黑各半、
/// 透明度 0.04，只做质感，不影响文字清晰度。画在卡片的
/// RepaintBoundary 缓存层里，只录一次，不随滚动重画。
class _GrainPainter extends CustomPainter {
  _GrainPainter() {
    final random = Random(0x2A5E6E);
    for (var i = 0; i < 360; i++) {
      final point = Offset(random.nextDouble(), random.nextDouble());
      if (i.isEven) {
        _white.add(point);
      } else {
        _black.add(point);
      }
    }
  }

  final _white = <Offset>[];
  final _black = <Offset>[];

  @override
  void paint(Canvas canvas, Size size) {
    final whitePaint = Paint()
      ..color = const Color.fromRGBO(255, 255, 255, 0.04)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    final blackPaint = Paint()
      ..color = const Color.fromRGBO(0, 0, 0, 0.04)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    Offset scale(Offset p) =>
        Offset(p.dx * size.width, p.dy * size.height);
    canvas.drawPoints(
        PointMode.points, _white.map(scale).toList(), whitePaint);
    canvas.drawPoints(
        PointMode.points, _black.map(scale).toList(), blackPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 徽章亮色小碎片：照片里撒在方形徽章上的小圆点/小方块/竖波浪条/
/// 圈形弯钩（见 card_colors.dart 的 BadgeConfettiShape），散布
/// 全卡，不压文字。画法按形状走：圆点填实心圆、方块填旋转等边
/// 正方形（四角 90° 直角、无圆角；特写照片里的方块就是方正的）、
/// 波浪条与弯钩沿各自中心线（confettiWaveCenterline /
/// confettiLoopCenterline）描粗线（波浪条 4.5、弯钩 4.0；特写
/// 照片里笔画很粗，约等于圈直径的四分之一），端头平切
/// （butt cap / miter join：断面与笔画方向成直角，不是圆头；
/// 中心线采样密，miter join 在弯曲处不出尖刺）。
/// 只徽章亮色主题画，画在卡片的 RepaintBoundary 缓存层里，只录一次，
/// 不随滚动重画。与底色太接近（对比度 < 1.10）的碎片跳过，
/// 自定义类型轮用的组合里万一撞色也不会出现一枚看不见的碎片。
class _BadgeConfettiPainter extends CustomPainter {
  _BadgeConfettiPainter(this.confetti, this.background);

  final List<BadgeConfetti> confetti;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    for (final piece in confetti) {
      if (_contrast(piece.color, background) < 1.10) continue;
      canvas.save();
      canvas.translate(
        piece.x * size.width,
        piece.y * size.height,
      );
      canvas.rotate(piece.angleDegrees * pi / 180);
      switch (piece.shape) {
        case BadgeConfettiShape.dot:
          canvas.drawCircle(
            Offset.zero,
            piece.size / 2,
            Paint()..color = piece.color,
          );
        case BadgeConfettiShape.tile:
          // 方正的正方形：四角 90° 直角、无圆角（特写照片核对，
          // 2026-11-25 v6：之前 0.2×边长的圆角是错的）。
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset.zero,
              width: piece.size,
              height: piece.size,
            ),
            Paint()..color = piece.color,
          );
        case BadgeConfettiShape.wave:
          _strokePath(
            canvas,
            confettiWaveCenterline(piece.size),
            piece.color,
            4.5,
          );
        case BadgeConfettiShape.loop:
          _strokePath(
            canvas,
            confettiLoopCenterline(piece.size),
            piece.color,
            4.0,
          );
      }
      canvas.restore();
    }
  }

  void _strokePath(
    Canvas canvas,
    List<Offset> points,
    Color color,
    double width,
  ) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.butt
      ..strokeJoin = StrokeJoin.miter;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, paint);
  }

  double _contrast(Color a, Color b) {
    final l1 = a.computeLuminance();
    final l2 = b.computeLuminance();
    final hi = l1 > l2 ? l1 : l2;
    final lo = l1 > l2 ? l2 : l1;
    return (hi + 0.05) / (lo + 0.05);
  }

  @override
  bool shouldRepaint(_BadgeConfettiPainter oldDelegate) =>
      oldDelegate.confetti != confetti ||
      oldDelegate.background != background;
}
