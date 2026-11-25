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
    this.baseColor,
    this.brightGlass = false,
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

  /// 不透明底色（第 12 条）：传了则先铺一层不透明底色，再叠半透明
  /// 渐变——遮罩/背景的暗色透不进来，框内恢复正常亮度；不传时保持
  /// 原来的纯玻璃（透出下方内容，如顶部悬浮按钮、展开面板）。
  final Color? baseColor;

  /// 亮玻璃（第 7 条 v1.0.20）：保留 BackdropFilter 模糊、但渐变改成
  /// 更亮的白（约 0.88→0.72，替代默认的 0.55→0.18）——模糊透出来，
  /// 框内仍明亮。只在 [baseColor] 为空时生效（传了底色仍是实色板）。
  final bool brightGlass;

  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final tintColor =
        tint ?? Colors.white.withValues(alpha: 0.28);
    final radius = BorderRadius.circular(borderRadius);
    // 有不透光底色时不做 BackdropFilter——底色不透光，后面的暗背景
    // 本来就透不进来，模糊层是白做的工，还会把暗色混进来。
    final opaque = baseColor != null;
    // 亮玻璃（第 7 条 v1.0.20）：底色为空时才生效，见字段注释。
    final bright = brightGlass && baseColor == null;
    final content = Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: radius,
            // 不透明底色（第 12 条 + 第 4 条 v1.0.18）：有底色时不画渐变——
            // BoxDecoration 里 color 和 gradient 同时存在时，同一个 Paint
            // 先设 color、再设 shader，shader 会盖掉 color，底色根本画
            // 不出来，半透明渐变直接盖在变暗的模糊背景上，框内还是暗灰。
            color: baseColor,
            // 上亮下暗的微渐变，模拟玻璃表面的反光（只在纯玻璃时画）；
            // 亮玻璃用更亮的白（第 7 条 v1.0.20）。
            gradient: baseColor == null
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      tintColor.withValues(alpha: bright ? 0.88 : 0.55),
                      tintColor.withValues(alpha: bright ? 0.72 : 0.18),
                    ],
                  )
                : null,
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
          // 有不透明底色时（第 12 条）：ListTile 等可点内容的水波纹画在
          // 最近的 Material 祖先上——不包这一层时最近的是脚手架的
          // Material，在不透明底之下，涟漪会被盖住（Flutter 在 debug
          // 下直接断言）。透明 Material 垫在装饰层之上，涟漪可见；
          // 无 baseColor 的纯玻璃不包，保持原样。
          child: opaque
              ? Material(
                  type: MaterialType.transparency,
                  child: child,
                )
              : child,
    );
    final Widget panel = opaque
        ? content
        : ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: blurSigma,
                sigmaY: blurSigma,
              ),
              child: content,
            ),
          );
    if (margin == null) return panel;
    return Padding(padding: margin!, child: panel);
  }
}

/// 顶部悬浮玻璃长条（第 10 条）：详情页、设置页顶部的导航条——
/// 与首页顶部悬浮按钮同款玻璃（GlassContainer，blurSigma 16、
/// 圆角 28、半透明白、1px 高光边），横向一根长条浮在内容上方；
/// 内容滚动时它保持悬浮不动（调用方把它放在 Stack 上层，内容顶部留空）。
class FloatingGlassBar extends StatelessWidget {
  const FloatingGlassBar({
    super.key,
    required this.title,
    this.actions = const [],
  });

  final String title;

  /// 标题右侧的操作按钮（IconButton 等）。
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 56,
      child: GlassContainer(
        borderRadius: 28,
        blurSigma: 16,
        child: Row(
          children: [
            const BackButton(),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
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
