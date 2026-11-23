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
    case 'custom':
    default:
      return Icons.folder_outlined;
  }
}

/// 卡片左上角主信息：持有人姓名 + 证件类型；没有识别到姓名时用证件名称。
String cardTitleFor(DocumentRecord doc, String typeName) {
  final name = doc.fields['name'] ??
      doc.fields['holder_name'] ??
      doc.fields['member_name'];
  final trimmed = (name ?? '').trim();
  if (trimmed.isEmpty) return doc.label;
  return '$trimmed $typeName';
}

/// 钱包风格的证件卡片：圆角、渐变配色、柔和阴影，样式参考 Apple Wallet。
class WalletCard extends StatelessWidget {
  const WalletCard({
    super.key,
    required this.doc,
    required this.typeName,
    required this.typeIcon,
    this.title,
    this.showNumber = false,
    this.onTap,
    this.heroTag,
  });

  final DocumentRecord doc;
  final String typeName;
  final String typeIcon;

  /// 卡片左上角主信息；不传时显示证件类型名。
  final String? title;

  /// true 显示完整号码，false 打码显示。
  final bool showNumber;
  final VoidCallback? onTap;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final gradient = gradientForType(doc.typeId);
    final card = Container(
      height: 200,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: gradient.gradient,
        // 玻璃高光描边：细白边 + 轻阴影，配色仍按证件类型区分。
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.35),
        ),
        boxShadow: [
          BoxShadow(
            color: gradient.bottom.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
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
                Row(
                  children: [
                    Icon(iconForType(typeIcon),
                        color: Colors.white.withValues(alpha: 0.9), size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title ?? typeName,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 1.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (doc.isExpiringSoon)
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
                ),
                const Spacer(),
                Text(
                  doc.label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 10),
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
                        '有效期至 ${formatDateShort(doc.expiryDate)}',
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
