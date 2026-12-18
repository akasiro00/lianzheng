import 'package:flutter/material.dart';

import '../config/edition.dart';
import '../domain/models.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';

/// 组织机构树面板（适配桌面可拉伸常驻侧栏 / 平板抽屉 / 手机独立组织架构页，支持双向滚动完整显示）。
class OrgTreePanel extends StatefulWidget {
  const OrgTreePanel({
    super.key,
    required this.controller,
    required this.onImportOrg,
    this.onManageOrg,
    this.onSelectedCallback,
    this.useGlass = true,
  });

  final ArchiveController controller;
  final VoidCallback onImportOrg;
  final VoidCallback? onManageOrg;
  final VoidCallback? onSelectedCallback;
  final bool useGlass;

  @override
  State<OrgTreePanel> createState() => _OrgTreePanelState();
}

class _OrgTreePanelState extends State<OrgTreePanel> {
  final Set<String> _expanded = {'xg-root', 'u-jw'};
  final ScrollController _verticalCtrl = ScrollController();
  final ScrollController _horizontalCtrl = ScrollController();

  @override
  void dispose() {
    _verticalCtrl.dispose();
    _horizontalCtrl.dispose();
    super.dispose();
  }

  void _select(String key) {
    widget.controller.selectOrg(key);
    widget.onSelectedCallback?.call();
  }

  double _measureContentWidth(BuildContext context, List<_OrgTreeRowData> rows) {
    final textDirection = Directionality.of(context);
    var maxWidth = 0.0;
    final painter = TextPainter(textDirection: textDirection, maxLines: 1);
    for (final row in rows) {
      painter.text = TextSpan(
        text: row.label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      );
      painter.layout();
      // 左缩进 + 展开箭头(21) + 图标(16) + 间距(8) + 文本 + 右边距与选中指示条(24)
      final rowWidth = 8.0 + row.depth * 14.0 + 21.0 + 16.0 + 8.0 + painter.width + 24.0;
      if (rowWidth > maxWidth) {
        maxWidth = rowWidth;
      }
    }
    return maxWidth;
  }

  @override
  Widget build(BuildContext context) {
    final orgIndex = widget.controller.orgIndex;
    final root = widget.controller.orgRoot;
    final selected = widget.controller.selectedOrgKey;

    final rows = <_OrgTreeRowData>[
      _OrgTreeRowData(
        label: '全部档案',
        icon: Icons.folder_copy_outlined,
        selected: selected == 'all',
        depth: 0,
        onTap: () => _select('all'),
      ),
      _OrgTreeRowData(
        label: '未关联机构',
        icon: Icons.link_off_rounded,
        selected: selected == 'unassigned',
        depth: 0,
        onTap: () => _select('unassigned'),
      ),
      if (root != null) ..._collectNodes(root, 0, selected),
    ];

    final canManageOrg = kCanManageOrganization &&
        widget.controller.canManageOrganization &&
        widget.onManageOrg != null;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text(
              '组织机构',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                orgIndex.nodeCount > 0
                    ? '${orgIndex.nodeCount} 节点'
                    : '未导入',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 11.5, color: NebulaColors.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (canManageOrg) ...[
              Expanded(
                child: NebulaOutlineButton(
                  label: '管理机构',
                  compact: true,
                  onPressed: widget.onManageOrg,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: NebulaOutlineButton(
                label: '导入机构',
                compact: true,
                onPressed: widget.onImportOrg,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Divider(),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final measured = _measureContentWidth(context, rows);
              final contentWidth = measured > constraints.maxWidth
                  ? measured
                  : constraints.maxWidth;
              return Scrollbar(
                controller: _horizontalCtrl,
                thumbVisibility: contentWidth > constraints.maxWidth + 0.5,
                child: SingleChildScrollView(
                  controller: _horizontalCtrl,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: contentWidth,
                    height: constraints.maxHeight,
                    child: Scrollbar(
                      controller: _verticalCtrl,
                      child: ListView.builder(
                        controller: _verticalCtrl,
                        itemCount: rows.length,
                        itemBuilder: (_, index) => _TreeRow(data: rows[index]),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );

    if (widget.useGlass) {
      return NebulaGlassPanel(
        borderRadius: 18,
        color: NebulaColors.sidebarFill,
        padding: const EdgeInsets.all(14),
        child: content,
      );
    }
    return Container(
      color: NebulaColors.canvas,
      padding: const EdgeInsets.all(14),
      child: content,
    );
  }

  List<_OrgTreeRowData> _collectNodes(OrgNode node, int depth, String selected) {
    final hasChildren = node.children.isNotEmpty;
    final isExpanded = _expanded.contains(node.code);
    final rows = <_OrgTreeRowData>[
      _OrgTreeRowData(
        label: node.name,
        icon: _iconForNode(node),
        selected: selected == node.code,
        depth: depth,
        hasChildren: hasChildren,
        expanded: isExpanded,
        onToggleExpand: hasChildren
            ? () => setState(() {
                if (!_expanded.remove(node.code)) {
                  _expanded.add(node.code);
                }
              })
            : null,
        onTap: () => _select(node.code),
      ),
    ];
    if (hasChildren && isExpanded) {
      for (final child in node.children) {
        rows.addAll(_collectNodes(child, depth + 1, selected));
      }
    }
    return rows;
  }

  IconData _iconForNode(OrgNode node) {
    if (node.type == 'group') return Icons.account_balance_outlined;
    if (node.type == 'unit') return Icons.apartment_rounded;
    return Icons.groups_2_outlined;
  }
}

class _OrgTreeRowData {
  const _OrgTreeRowData({
    required this.label,
    required this.icon,
    required this.selected,
    required this.depth,
    required this.onTap,
    this.hasChildren = false,
    this.expanded = false,
    this.onToggleExpand,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final int depth;
  final VoidCallback onTap;
  final bool hasChildren;
  final bool expanded;
  final VoidCallback? onToggleExpand;
}

class _TreeRow extends StatelessWidget {
  const _TreeRow({required this.data});

  final _OrgTreeRowData data;

  @override
  Widget build(BuildContext context) {
    final selected = data.selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Tooltip(
        message: data.label,
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          color: selected ? NebulaColors.selectedTint : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: data.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: EdgeInsets.only(
                left: 8.0 + data.depth * 14.0,
                right: 8,
                top: 8,
                bottom: 8,
              ),
              decoration: selected
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: NebulaColors.cobalt.withValues(alpha: 0.25),
                      ),
                    )
                  : null,
              child: Row(
                children: [
                  if (data.hasChildren)
                    GestureDetector(
                      onTap: data.onToggleExpand,
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          data.expanded
                              ? Icons.keyboard_arrow_down_rounded
                              : Icons.keyboard_arrow_right_rounded,
                          size: 17,
                          color: NebulaColors.textMuted,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 21),
                  Icon(
                    data.icon,
                    size: 16,
                    color: selected
                        ? NebulaColors.cobalt
                        : NebulaColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      data.label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected
                            ? NebulaColors.cobalt
                            : NebulaColors.textPrimary,
                      ),
                    ),
                  ),
                  if (selected)
                    Container(
                      width: 4,
                      height: 16,
                      decoration: BoxDecoration(
                        gradient: NebulaColors.brandGradient,
                        borderRadius: BorderRadius.circular(999),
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
