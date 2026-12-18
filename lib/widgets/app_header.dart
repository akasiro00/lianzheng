import 'package:flutter/material.dart';

import '../config/edition.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';
import 'shield_logo.dart';

enum WorkspaceTab { person, unit }

/// 单行悬浮毛玻璃顶栏：左盾牌 Logo + 居中胶囊双模式切换 + 右侧微光状态胶囊。
class AppHeader extends StatelessWidget {
  const AppHeader({
    super.key,
    required this.activeTab,
    required this.onTabChanged,
    required this.statusText,
    required this.isCompact,
    this.onOpenDrawer,
    this.onSyncToUnitAction,
    this.onExportAction,
    this.onOpenSettings,
  });

  final WorkspaceTab activeTab;
  final ValueChanged<WorkspaceTab> onTabChanged;
  final String statusText;
  final bool isCompact;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onSyncToUnitAction;
  final VoidCallback? onExportAction;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final tightHeader = !isCompact && screenWidth < 960;
    return NebulaGlassPanel(
      borderRadius: 16,
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 12 : (tightHeader ? 12 : 18),
        vertical: isCompact ? 8 : 10,
      ),
      child: Row(
        children: [
          if (onOpenDrawer != null) ...[
            IconButton(
              tooltip: '展开目录',
              onPressed: onOpenDrawer,
              icon: const Icon(Icons.menu_rounded, color: NebulaColors.textPrimary),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 4),
          ],
          ShieldLogo(size: isCompact ? 28 : 34),
          const SizedBox(width: 10),
          Flexible(
            flex: isCompact ? 1 : 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '廉政档案管理工作台',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isCompact ? 15 : 17,
                          fontWeight: FontWeight.w700,
                          color: NebulaColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: kIsAdminEdition
                            ? NebulaColors.selectedTint
                            : NebulaColors.successSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: (kIsAdminEdition
                                  ? NebulaColors.cobalt
                                  : NebulaColors.successTeal)
                              .withValues(alpha: 0.28),
                        ),
                      ),
                      child: Text(
                        kEditionLabel,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: kIsAdminEdition
                              ? NebulaColors.cobalt
                              : NebulaColors.successTeal,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!isCompact) ...[
            const Spacer(),
            _ModeCapsuleSwitcher(
              activeTab: activeTab,
              onChanged: onTabChanged,
            ),
            const Spacer(),
          ],
          if (!isCompact)
            _StatusPill(
              text: tightHeader ? '本地离线' : statusText,
              compact: tightHeader,
            )
          else
            const _StatusPill(text: '本地离线', compact: true),
          if (!isCompact && activeTab == WorkspaceTab.person) ...[
            if (onSyncToUnitAction != null) ...[
              const SizedBox(width: 8),
              NebulaOutlineButton(
                label: '同步至单位',
                icon: Icons.sync_rounded,
                compact: true,
                onPressed: onSyncToUnitAction,
              ),
            ],
            if (onExportAction != null) ...[
              const SizedBox(width: 8),
              NebulaGradientButton(
                label: '保存并导出',
                icon: Icons.file_upload_outlined,
                compact: true,
                onPressed: onExportAction,
              ),
            ],
          ],
          if (onOpenSettings != null) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: '全局设置（统计年度、必填项与系统维护）',
              child: Material(
                color: Colors.white.withValues(alpha: 0.9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                  side: BorderSide(
                    color: NebulaColors.iceBorder.withValues(alpha: 0.75),
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onOpenSettings,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isCompact ? 8 : 11,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.settings_outlined,
                          size: 16,
                          color: NebulaColors.textPrimary,
                        ),
                        if (!isCompact) ...[
                          const SizedBox(width: 5),
                          const Text(
                            '设置',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: NebulaColors.textPrimary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeCapsuleSwitcher extends StatelessWidget {
  const _ModeCapsuleSwitcher({
    required this.activeTab,
    required this.onChanged,
  });

  final WorkspaceTab activeTab;
  final ValueChanged<WorkspaceTab> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF1FB),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: NebulaColors.subtleBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CapsuleItem(
            label: '个人填报',
            selected: activeTab == WorkspaceTab.person,
            onTap: () => onChanged(WorkspaceTab.person),
          ),
          _CapsuleItem(
            label: '单位汇聚',
            selected: activeTab == WorkspaceTab.unit,
            onTap: () => onChanged(WorkspaceTab.unit),
          ),
        ],
      ),
    );
  }
}

class _CapsuleItem extends StatelessWidget {
  const _CapsuleItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        decoration: BoxDecoration(
          gradient: selected ? NebulaColors.brandGradient : null,
          borderRadius: BorderRadius.circular(999),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: NebulaColors.cobalt.withValues(alpha: 0.30),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : NebulaColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text, this.compact = false});

  final String text;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 9 : 12,
        vertical: compact ? 5 : 6,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: NebulaColors.iceBorder.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: NebulaColors.auroraCyan,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: NebulaColors.auroraCyan.withValues(alpha: 0.55),
                  blurRadius: 6,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          Text(
            text,
            style: TextStyle(
              fontSize: compact ? 11.5 : 12,
              fontWeight: FontWeight.w500,
              color: NebulaColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
