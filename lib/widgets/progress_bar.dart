import 'package:flutter/material.dart';

import '../theme/nebula_theme.dart';

/// 表格与卡片行内填报进度条（100% 青绿、80-99% 钴蓝、<80% 暖橙）。
class ArchiveProgressBar extends StatelessWidget {
  const ArchiveProgressBar({
    super.key,
    required this.percentage,
    this.isArchived = true,
    this.compact = false,
  });

  final int percentage;
  final bool isArchived;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!isArchived) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: NebulaColors.warningSoft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: NebulaColors.warningAmber.withValues(alpha: 0.35),
          ),
        ),
        child: const Text(
          '待补详表',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: NebulaColors.warningAmber,
          ),
        ),
      );
    }

    final clamped = percentage.clamp(0, 100);
    final List<Color> gradientColors;
    final Color labelColor;
    if (clamped >= 100) {
      gradientColors = const [NebulaColors.auroraCyan, NebulaColors.successTeal];
      labelColor = NebulaColors.successTeal;
    } else if (clamped >= 80) {
      gradientColors = const [NebulaColors.cobalt, NebulaColors.auroraCyan];
      labelColor = NebulaColors.cobalt;
    } else {
      gradientColors = const [Color(0xFFF59E0B), Color(0xFFEA580C)];
      labelColor = NebulaColors.warningAmber;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$clamped%',
          style: TextStyle(
            fontSize: compact ? 11.5 : 12,
            fontWeight: FontWeight.w600,
            color: labelColor,
          ),
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: compact ? 5 : 6,
            width: compact ? double.infinity : 84,
            color: const Color(0xFFE5EEF9),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: clamped / 100,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: gradientColors),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
