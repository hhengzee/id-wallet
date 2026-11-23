import 'package:flutter/material.dart';

/// PIN 数字键盘（6 位），附带 6 个圆点指示。
class PinPad extends StatelessWidget {
  const PinPad({
    super.key,
    required this.enteredLength,
    required this.onDigit,
    required this.onDelete,
    this.enabled = true,
  });

  /// 已输入的位数（0-6）。
  final int enteredLength;
  final ValueChanged<String> onDigit;
  final VoidCallback onDelete;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(6, (i) {
            final filled = i < enteredLength;
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 8),
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: filled
                    ? theme.colorScheme.primary
                    : theme.colorScheme.surfaceContainerHighest,
                border: Border.all(
                  color: theme.colorScheme.outline.withValues(alpha: 0.4),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 28),
        for (final row in [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final d in row) _keyButton(context, d),
              ],
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 76, height: 76),
            _keyButton(context, '0'),
            _iconButton(
              context,
              Icons.backspace_outlined,
              enabled ? onDelete : null,
              tooltip: '删除',
            ),
          ],
        ),
      ],
    );
  }

  Widget _keyButton(BuildContext context, String digit) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(
        width: 76,
        height: 76,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            foregroundColor: theme.colorScheme.onSurface,
            shape: const CircleBorder(),
            padding: EdgeInsets.zero,
          ),
          onPressed: enabled ? () => onDigit(digit) : null,
          child: Text(
            digit,
            style: theme.textTheme.headlineMedium,
          ),
        ),
      ),
    );
  }

  Widget _iconButton(
    BuildContext context,
    IconData icon,
    VoidCallback? onPressed, {
    required String tooltip,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(
        width: 76,
        height: 76,
        child: IconButton(
          tooltip: tooltip,
          iconSize: 32,
          color: theme.colorScheme.onSurfaceVariant,
          onPressed: enabled ? onPressed : null,
          icon: Icon(icon),
        ),
      ),
    );
  }
}
