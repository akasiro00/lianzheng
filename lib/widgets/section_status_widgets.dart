import 'package:flutter/material.dart';

import '../domain/progress.dart';
import '../theme/nebula_theme.dart';

const Color kStatusGreen = Color(0xFF10B981);
const Color kStatusRed = NebulaColors.dangerRed;
const Color kStatusOptionalGrey = Color(0xFFCBD5E1);

/// 章节导航树三态色点：
/// - 绿色：已填完/已完善；
/// - 红色：必填未完善或存在业务联动缺失；
/// - 浅灰：选填未填（保持原有外观）。
class SectionStatusDot extends StatelessWidget {
  const SectionStatusDot({
    super.key,
    required this.status,
    this.size = 8,
  });

  final SectionFillStatus status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Color color;
    final bool glow;
    switch (status) {
      case SectionFillStatus.completed:
        color = kStatusGreen;
        glow = true;
      case SectionFillStatus.incompleteRequired:
        color = kStatusRed;
        glow = true;
      case SectionFillStatus.optionalEmpty:
        color = kStatusOptionalGrey;
        glow = false;
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: glow
            ? [
                BoxShadow(
                  color: color.withValues(alpha: 0.42),
                  blurRadius: 5,
                ),
              ]
            : null,
      ),
    );
  }
}

/// 章节导航树顶部紧凑三态微图例。
class SectionStatusLegend extends StatelessWidget {
  const SectionStatusLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _LegendItem(status: SectionFillStatus.completed, label: '已完善'),
          _LegendItem(status: SectionFillStatus.incompleteRequired, label: '待完善'),
          _LegendItem(status: SectionFillStatus.optionalEmpty, label: '选填'),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.status, required this.label});

  final SectionFillStatus status;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionStatusDot(status: status, size: 7),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: NebulaColors.textMuted),
        ),
      ],
    );
  }
}

/// 章节内容区顶部的柔和珊瑚红缺失提醒条（不阻断导入/浏览，明确标出缺失项）。
class SectionIssueBanner extends StatelessWidget {
  const SectionIssueBanner({
    super.key,
    required this.issues,
  });

  final List<String> issues;

  @override
  Widget build(BuildContext context) {
    if (issues.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: NebulaColors.dangerSoft,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: NebulaColors.dangerBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.error_outline_rounded,
              size: 16,
              color: NebulaColors.dangerRed,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '存在待完善信息',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: NebulaColors.dangerRed,
                  ),
                ),
                const SizedBox(height: 2),
                for (final msg in issues)
                  Text(
                    '• $msg',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF991B1B),
                      height: 1.4,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
