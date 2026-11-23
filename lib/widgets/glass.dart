import 'dart:ui';

import 'package:flutter/material.dart';

import 'apple_design.dart';

/// 液态玻璃风格（拟态实现）。
///
/// Flutter 没有原生 Liquid Glass 控件，这里用 [BackdropFilter] 高斯模糊 +
/// 半透明底色 + 顶部高光描边 + 大圆角来模拟；iOS 15 即可用，不引入第三方包。
///
/// 注意：模糊只对容器“下方已绘制的内容”生效——放在纯色背景上时，
/// 玻璃感主要来自半透明底色与高光描边；放在渐变背景或证件卡片上方时，
/// 才能看到真正的磨砂折射效果。

/// 磨砂玻璃面板。
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius = 24,
    this.blurSigma = 18,
    this.tint,
    this.padding,
    this.margin,
  });

  final Widget child;

  /// 圆角半径（默认 24，液态玻璃风格的大圆角）。
  final double borderRadius;

  /// 高斯模糊强度。
  final double blurSigma;

  /// 玻璃底色（默认半透明白，浅色主题下使用）。
  /// 传自定义颜色可做带色玻璃（如证件卡片上的提示条）。
  final Color? tint;

  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final tintColor =
        tint ?? Colors.white.withValues(alpha: 0.28);
    final radius = BorderRadius.circular(borderRadius);
    final panel = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: radius,
            // 上亮下暗的微渐变，模拟玻璃表面的反光。
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                tintColor.withValues(alpha: 0.55),
                tintColor.withValues(alpha: 0.18),
              ],
            ),
            // 细高光描边：上沿更亮，下沿更淡。
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.55),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
    if (margin == null) return panel;
    return Padding(padding: margin!, child: panel);
  }
}

/// 液态玻璃按钮：磨砂圆角胶囊，点击有水波纹 + 按下即时缩放反馈。
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.tint,
    this.foregroundColor,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  /// 玻璃底色；不传则为半透明白。
  final Color? tint;

  /// 文字与图标颜色；不传则跟随主题 onSurface。
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = foregroundColor ?? theme.colorScheme.onSurface;
    return PressScale(
      child: GlassContainer(
        borderRadius: 999,
        blurSigma: 14,
        tint: tint,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onPressed,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 18, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 页面底部的柔和渐变背景：给玻璃面板提供可折射的底色。
/// 浅色主题下的淡蓝 → 淡紫 → 米白竖向渐变。
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFFE4EEFC),
            Color(0xFFF1EFFA),
            Color(0xFFF7F7F9),
          ],
          stops: [0.0, 0.45, 1.0],
        ),
      ),
      child: child,
    );
  }
}
