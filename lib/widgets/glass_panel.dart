import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/nebula_theme.dart';

/// 静态区域毛玻璃面板（按实施方案 4.1 性能约束：仅用于顶栏、侧栏等静态区域）。
class NebulaGlassPanel extends StatelessWidget {
  const NebulaGlassPanel({
    super.key,
    required this.child,
    this.borderRadius = 18,
    this.padding,
    this.blurSigma = 12,
    this.color = NebulaColors.glassFill,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: NebulaColors.iceBorder.withValues(alpha: 0.72),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF1E3A8A).withValues(alpha: 0.06),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 高性能轻拟态实色白卡（用于列表项、表单分组白卡、统计卡，确保中低端安卓 60fps 滚动）。
class NebulaCard extends StatelessWidget {
  const NebulaCard({
    super.key,
    required this.child,
    this.borderRadius = 16,
    this.padding = const EdgeInsets.all(16),
    this.selected = false,
    this.color = NebulaColors.surface,
    this.onTap,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final bool selected;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: padding,
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFF2F7FF) : color,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: selected
              ? NebulaColors.cobalt.withValues(alpha: 0.65)
              : NebulaColors.subtleBorder,
          width: selected ? 1.4 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: (selected ? NebulaColors.cobalt : const Color(0xFF1E3A8A))
                .withValues(alpha: selected ? 0.10 : 0.045),
            blurRadius: selected ? 16 : 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );

    if (onTap == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(borderRadius),
        child: box,
      ),
    );
  }
}

/// 科技渐变主按钮（电光钴蓝 -> 极光青）。
class NebulaGradientButton extends StatelessWidget {
  const NebulaGradientButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: NebulaColors.brandGradient,
          borderRadius: BorderRadius.circular(11),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: NebulaColors.cobalt.withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(11),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 16,
                vertical: compact ? 8 : 10,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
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

/// 次级冰蓝描边白底按钮。
class NebulaOutlineButton extends StatelessWidget {
  const NebulaOutlineButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.danger = false,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool danger;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = danger ? NebulaColors.dangerRed : NebulaColors.textPrimary;
    final bg = danger ? NebulaColors.dangerSoft : NebulaColors.surface;
    final border = danger ? NebulaColors.dangerBorder : NebulaColors.subtleBorder;

    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: border),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 13,
              vertical: compact ? 7 : 9,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
