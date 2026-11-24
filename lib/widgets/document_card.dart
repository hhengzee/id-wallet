import 'package:flutter/material.dart';

import '../models/document.dart';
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
/// - 其他证件显示有效期（起止都有时 “2020.09-2023.06”，只有截止时 “2028-09-08”）；
/// - 号码和日期都没有时返回 null（不占位置）。
///
/// 副标题只在展开态显示（第 9 条 v1.0.18）→ 第 4 条 v1.0.19 改为全览
/// 和展开都显示：用户靠它分辨不同的卡，折叠露出态不再只显示大字。
/// 由调用方传 [WalletCard.showSubtitle]，首页现在恒传 true。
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
    final gradient = gradientForType(doc.typeId);
    final subtitle = cardSubtitleFor(doc);
    final card = Container(
      height: 200,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: gradient.gradient,
        // 玻璃高光描边：细白边；卡片不要阴影，只留圆角和类型配色。
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.35),
        ),
      ),
      child: Stack(
        children: [
          // 液态玻璃高光：左上斜向的柔和反光（不做内层模糊，
          // 避免把卡片本身的渐变配色洗淡）。
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: 0.22),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                  stops: const [0.0, 0.55],
                ),
              ),
            ),
          ),
          // 右下角淡淡的大图标装饰，保持克制。
          Positioned(
            right: -12,
            bottom: -18,
            child: Icon(
              iconForType(typeIcon),
              size: 120,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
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
                              style: const TextStyle(
                                color: Colors.white,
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
                                    color: Colors.white.withValues(alpha: 0.85),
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
                          color: Colors.white.withValues(alpha: 0.9),
                          size: 20,
                        ),
                        if (doc.isExpiringSoon) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.warning_amber_rounded,
                                    size: 13, color: Colors.white),
                                const SizedBox(width: 3),
                                Text(
                                  doc.isExpired ? '已过期' : '即将到期',
                                  style: const TextStyle(
                                    color: Colors.white,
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        showNumber
                            ? (doc.number.isEmpty ? '未填写号码' : doc.number)
                            : maskNumber(doc.number),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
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
                          color: Colors.white.withValues(alpha: 0.85),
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
    );

    final tappable = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: card,
      ),
    );

    if (heroTag == null) return tappable;
    return Hero(tag: heroTag!, child: tappable);
  }
}
