import 'package:flutter/material.dart';

/// 字段行：标签 + 值 + 复制按钮同一行、与首行文字基线对齐。
///
/// 复制按钮收紧到 32×28（默认 IconButton 是 48×48，会把行高撑大、
/// 看起来和文字不对齐还浪费空间）；值过长时自动换行，按钮保持与
/// 第一行文字对齐。供详情页、首页展开面板复用。
class FieldRow extends StatelessWidget {
  const FieldRow({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.subValue,
    this.issue,
    this.lowConfidence = false,
    this.onCopy,
    this.copyTooltip,
    this.trailing,
  });

  /// 左侧标签，如“姓名”。
  final String label;

  /// 字段值。
  final String value;

  /// 值颜色（不传时有问题标橙色，否则默认色）。
  final Color? valueColor;

  /// 值下方的小字（如到期提示），错误色显示。
  final String? subValue;

  /// 值下方的问题说明，橙色显示。
  final String? issue;

  /// 低置信度时在值旁显示橙色小点与“待确认”。
  final bool lowConfidence;

  /// 复制回调；为 null 时不显示复制按钮。
  final VoidCallback? onCopy;

  /// 复制按钮提示；不传时为“复制$label”。
  final String? copyTooltip;

  /// 复制按钮右侧的额外小按钮（如号码显示/隐藏），调用方自备紧凑尺寸。
  final Widget? trailing;

  bool get _hasIssue => issue != null && issue!.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: SizedBox(
              width: 84,
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    value,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: valueColor ??
                          (_hasIssue ? Colors.orange : null),
                    ),
                  ),
                ),
                if (subValue != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subValue!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                if (_hasIssue)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      issue!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.orange,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (lowConfidence) ...[
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Colors.orange,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Padding(
              padding: EdgeInsets.only(top: 3),
              child: Text(
                '待确认',
                style: TextStyle(color: Colors.orange, fontSize: 12),
              ),
            ),
          ],
          if (onCopy != null)
            SizedBox(
              width: 32,
              height: 28,
              child: IconButton(
                tooltip: copyTooltip ?? '复制$label',
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints.tightFor(width: 32, height: 28),
                icon: const Icon(Icons.copy_outlined, size: 18),
                onPressed: onCopy,
              ),
            ),
          if (trailing != null) ...[
            const SizedBox(width: 2),
            trailing!,
          ],
        ],
      ),
    );
  }

  /// 紧凑小按钮（32×28），供 FieldRow 的 trailing 使用，
  /// 如号码显示/隐藏切换。
  static Widget compactIconButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
    double iconSize = 20,
  }) {
    return SizedBox(
      width: 32,
      height: 28,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 28),
        icon: Icon(icon, size: iconSize),
        onPressed: onPressed,
      ),
    );
  }
}
