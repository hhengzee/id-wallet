import 'package:flutter/material.dart';

/// 钱包卡片配色：每种证件类型一个双色渐变，灵感来自 Apple Wallet。
class CardGradient {
  const CardGradient(this.top, this.bottom);

  final Color top;
  final Color bottom;

  LinearGradient get gradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [top, bottom],
      );
}

/// 内置证件类型的配色。
CardGradient gradientForType(String typeId) {
  switch (typeId) {
    case 'id_card':
      // 身份证：深蓝
      return const CardGradient(Color(0xFF2563EB), Color(0xFF1E3A8A));
    case 'passport':
      // 护照：深红 / 酒红
      return const CardGradient(Color(0xFFB42318), Color(0xFF7A1F1F));
    case 'driver_license':
      // 驾驶证：墨绿
      return const CardGradient(Color(0xFF15803D), Color(0xFF14532D));
    case 'bank_card':
      // 银行卡：深灰 / 黑
      return const CardGradient(Color(0xFF4B5563), Color(0xFF111827));
    case 'social_security':
      // 社保卡：天蓝
      return const CardGradient(Color(0xFF0284C7), Color(0xFF0369A1));
    case 'household':
      // 户口本：棕色
      return const CardGradient(Color(0xFFB45309), Color(0xFF78350F));
    case 'insurance':
      // 保险：紫色（与深蓝/酒红/墨绿/深灰/天蓝/棕色均不撞）
      return const CardGradient(Color(0xFF7C3AED), Color(0xFF4C1D95));
    default:
      return gradientForCustomType(typeId);
  }
}

/// 自定义类型：按 id 稳定地从一组柔和配色中选一个。
CardGradient gradientForCustomType(String typeId) {
  const palette = <CardGradient>[
    CardGradient(Color(0xFF7C3AED), Color(0xFF4C1D95)), // 紫
    CardGradient(Color(0xFFDB2777), Color(0xFF9D174D)), // 玫红
    CardGradient(Color(0xFF0891B2), Color(0xFF155E75)), // 青
    CardGradient(Color(0xFF65A30D), Color(0xFF365314)), // 橄榄绿
    CardGradient(Color(0xFFEA580C), Color(0xFF9A3412)), // 橙
    CardGradient(Color(0xFF475569), Color(0xFF1E293B)), // 石板灰
    CardGradient(Color(0xFF0D9488), Color(0xFF134E4A)), // 蓝绿
    CardGradient(Color(0xFFBE185D), Color(0xFF831843)), // 品红
  ];
  var hash = 7;
  for (final unit in typeId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return palette[hash % palette.length];
}
