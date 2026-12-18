import 'package:flutter/material.dart';

import '../domain/models.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';

/// 单位档案库顶部 5 项统计指标：档案总数 / 已归档 / 待补详表 / 本年度更新 / 全年更新率。
///
/// - `strip == true`（手机与平板）：单行 5 格紧凑统计条（高度 ~60px），极度节省纵向空间；
/// - `strip == false`（宽屏桌面）：5 张精致横排指标卡，去除冗余截断副标题，信息完整清晰。
class StatCardsRow extends StatelessWidget {
  const StatCardsRow({
    super.key,
    required this.stats,
    required this.activeFilter,
    required this.onSelectFilter,
    this.compact = false,
    this.strip = false,
  });

  final ArchiveStats stats;
  final ArchiveFilterFlag activeFilter;
  final ValueChanged<ArchiveFilterFlag> onSelectFilter;
  final bool compact;
  final bool strip;

  @override
  Widget build(BuildContext context) {
    final items = [
      _StatItem(
        title: '档案总数',
        shortTitle: '档案总数',
        badge: null,
        valueText: '${stats.totalCount}',
        icon: Icons.badge_outlined,
        accent: NebulaColors.cobalt,
        flag: ArchiveFilterFlag.all,
      ),
      _StatItem(
        title: '已归档',
        shortTitle: '已归档',
        badge: null,
        valueText: '${stats.archivedCount}',
        icon: Icons.verified_outlined,
        accent: NebulaColors.successTeal,
        flag: ArchiveFilterFlag.archived,
      ),
      _StatItem(
        title: '待补详表',
        shortTitle: '待补详表',
        badge: null,
        valueText: '${stats.pendingCount}',
        icon: Icons.pending_actions_outlined,
        accent: NebulaColors.warningAmber,
        flag: ArchiveFilterFlag.pending,
      ),
      _StatItem(
        title: '本年度更新',
        shortTitle: '${stats.calendarYear}更新',
        badge: '${stats.calendarYear}',
        valueText: '${stats.updatedThisYearCount}',
        icon: Icons.event_available_rounded,
        accent: NebulaColors.auroraCyan,
        flag: ArchiveFilterFlag.updatedThisYear,
      ),
      _StatItem(
        title: '全年更新率',
        shortTitle: '更新率',
        badge: '${stats.updatedThisYearCount}/${stats.totalCount}',
        valueText: stats.annualUpdateRateText,
        icon: Icons.trending_up_rounded,
        accent: const Color(0xFF4F46E5),
        flag: ArchiveFilterFlag.updatedThisYear,
      ),
    ];

    if (strip || compact) {
      return NebulaCard(
        borderRadius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0)
                Container(
                  width: 1,
                  height: 30,
                  color: NebulaColors.divider,
                ),
              Expanded(
                child: _StripStatCell(
                  item: items[i],
                  selected: activeFilter == items[i].flag &&
                      items[i].flag != ArchiveFilterFlag.all,
                  onTap: () => onSelectFilter(
                    activeFilter == items[i].flag
                        ? ArchiveFilterFlag.all
                        : items[i].flag,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: _DesktopStatCard(
              item: items[i],
              selected: activeFilter == items[i].flag &&
                  items[i].flag != ArchiveFilterFlag.all,
              onTap: () => onSelectFilter(
                activeFilter == items[i].flag
                    ? ArchiveFilterFlag.all
                    : items[i].flag,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _StatItem {
  const _StatItem({
    required this.title,
    required this.shortTitle,
    required this.badge,
    required this.valueText,
    required this.icon,
    required this.accent,
    required this.flag,
  });

  final String title;
  final String shortTitle;
  final String? badge;
  final String valueText;
  final IconData icon;
  final Color accent;
  final ArchiveFilterFlag flag;
}

class _StripStatCell extends StatelessWidget {
  const _StripStatCell({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _StatItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? NebulaColors.selectedTint : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: item.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      item.valueText,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: selected
                            ? NebulaColors.cobalt
                            : NebulaColors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.shortTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? NebulaColors.cobalt
                      : NebulaColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopStatCard extends StatelessWidget {
  const _DesktopStatCard({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _StatItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return NebulaCard(
      selected: selected,
      borderRadius: 13,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: item.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(item.icon, size: 18, color: item.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: NebulaColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (item.badge != null) ...[
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: item.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          item.badge!,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: item.accent,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    item.valueText,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: NebulaColors.textPrimary,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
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
