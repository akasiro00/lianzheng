import 'package:flutter/material.dart';

import '../domain/models.dart';
import '../domain/organization.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';

/// 与左侧组织架构一致的树形「调整归属」选择弹窗（支持任意多级展开折叠 + 实时关键词过滤）。
class OrgTreePickerDialog extends StatefulWidget {
  const OrgTreePickerDialog({
    super.key,
    required this.orgRoot,
    required this.orgIndex,
    required this.selectedPeopleCount,
    this.title = '调整组织归属',
    this.subtitle,
  });

  final OrgNode orgRoot;
  final OrganizationIndex orgIndex;
  final int selectedPeopleCount;
  final String title;
  final String? subtitle;

  @override
  State<OrgTreePickerDialog> createState() => _OrgTreePickerDialogState();
}

class _OrgTreePickerDialogState extends State<OrgTreePickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _expanded = {};
  String _query = '';
  String? _selectedCode;

  @override
  void initState() {
    super.initState();
    // 默认展开前两层，避免深层村委会一开始过于冗长
    _expanded.add(widget.orgRoot.code);
    for (final child in widget.orgRoot.children) {
      _expanded.add(child.code);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesFilter(OrgNode node, String q) {
    if (q.isEmpty) return true;
    if (node.name.toLowerCase().contains(q)) return true;
    for (final c in node.children) {
      if (_matchesFilter(c, q)) return true;
    }
    return false;
  }

  void _buildTreeWidgets(
    OrgNode node,
    int depth,
    String q,
    List<Widget> out,
  ) {
    if (!_matchesFilter(node, q)) return;
    final hasChildren = node.children.isNotEmpty;
    final isExpanded = q.isNotEmpty || _expanded.contains(node.code);
    final selectable = widget.orgIndex.targets.containsKey(node.code);
    final selected = _selectedCode == node.code;

    out.add(
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: selected ? NebulaColors.selectedTint : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: () {
              setState(() {
                if (selectable) {
                  _selectedCode = node.code;
                } else if (hasChildren) {
                  if (!_expanded.remove(node.code)) {
                    _expanded.add(node.code);
                  }
                }
              });
            },
            child: Container(
              padding: EdgeInsets.only(
                left: 8.0 + depth * 18.0,
                right: 10,
                top: 7,
                bottom: 7,
              ),
              decoration: selected
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: NebulaColors.cobalt.withValues(alpha: 0.35),
                      ),
                    )
                  : null,
              child: Row(
                children: [
                  if (hasChildren)
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          if (!_expanded.remove(node.code)) {
                            _expanded.add(node.code);
                          }
                        });
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          isExpanded
                              ? Icons.keyboard_arrow_down_rounded
                              : Icons.keyboard_arrow_right_rounded,
                          size: 18,
                          color: NebulaColors.textMuted,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 22),
                  Icon(
                    depth == 0
                        ? Icons.account_balance_outlined
                        : hasChildren
                        ? Icons.apartment_outlined
                        : Icons.groups_outlined,
                    size: 16,
                    color: selected
                        ? NebulaColors.cobalt
                        : selectable
                        ? NebulaColors.textSecondary
                        : NebulaColors.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      node.name,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : hasChildren
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: selected
                            ? NebulaColors.cobalt
                            : NebulaColors.textPrimary,
                      ),
                    ),
                  ),
                  if (selected)
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 17,
                      color: NebulaColors.cobalt,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (hasChildren && isExpanded) {
      for (final child in node.children) {
        _buildTreeWidgets(child, depth + 1, q, out);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    _buildTreeWidgets(widget.orgRoot, 0, _query.trim().toLowerCase(), rows);
    final selectedPath =
        _selectedCode != null ? (widget.orgIndex.paths[_selectedCode!] ?? '') : '';

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle ??
                              '为选中的 ${widget.selectedPeopleCount} 名人员选择目标单位、部门或直属机构（村委会）',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              NebulaGlowField(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: '搜索乡镇、部门或村委会名称...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: NebulaCard(
                  padding: const EdgeInsets.all(8),
                  child: rows.isEmpty
                      ? const Center(
                          child: Text(
                            '未找到匹配的机构节点',
                            style: TextStyle(color: NebulaColors.textMuted),
                          ),
                        )
                      : ListView(children: rows),
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: NebulaColors.subtleBorder),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '已选路径：',
                      style: TextStyle(
                        fontSize: 12,
                        color: NebulaColors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        selectedPath.isEmpty ? '请在上方机构树中点选目标节点' : selectedPath,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: selectedPath.isEmpty
                              ? FontWeight.w400
                              : FontWeight.w600,
                          color: selectedPath.isEmpty
                              ? NebulaColors.textMuted
                              : NebulaColors.cobalt,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  NebulaOutlineButton(
                    label: '取消',
                    compact: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 8),
                  NebulaGradientButton(
                    label: '保存归属',
                    icon: Icons.check_rounded,
                    compact: true,
                    onPressed: _selectedCode == null
                        ? null
                        : () => Navigator.pop(context, _selectedCode),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 同名村委会 / 直属机构批后集中归属确认弹窗（避免中途打断导入进度）。
class AmbiguousOrgResolveDialog extends StatefulWidget {
  const AmbiguousOrgResolveDialog({
    super.key,
    required this.matches,
    required this.orgIndex,
  });

  final List<AmbiguousOrgMatch> matches;
  final OrganizationIndex orgIndex;

  @override
  State<AmbiguousOrgResolveDialog> createState() =>
      _AmbiguousOrgResolveDialogState();
}

class _AmbiguousOrgResolveDialogState extends State<AmbiguousOrgResolveDialog> {
  final Map<String, String?> _choices = {};

  @override
  void initState() {
    super.initState();
    for (final m in widget.matches) {
      _choices[m.person.number] = null;
    }
  }

  void _applySameUnit(String rawUnit, String chosenCode) {
    setState(() {
      for (final m in widget.matches) {
        if (m.person.unit == rawUnit && m.candidateCodes.contains(chosenCode)) {
          _choices[m.person.number] = chosenCode;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final chosenMap = <String, String>{
      for (final e in _choices.entries)
        if (e.value != null) e.key: e.value!,
    };

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: NebulaColors.warningSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.alt_route_rounded,
                      size: 19,
                      color: NebulaColors.warningAmber,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '发现 ${widget.matches.length} 名人员的机构存在同名，请确认归属',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                        const Text(
                          '不同乡镇存在同名村委会/机构，系统已先完成建档入库，请在此统一指定准确归属：',
                          style: TextStyle(
                            fontSize: 12,
                            color: NebulaColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.separated(
                  itemCount: widget.matches.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final item = widget.matches[idx];
                    final person = item.person;
                    final current = _choices[person.number];
                    final sameUnitCount = widget.matches
                        .where((m) => m.person.unit == person.unit)
                        .length;
                    return NebulaCard(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                person.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: NebulaColors.textPrimary,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: NebulaColors.panelTint,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: NebulaColors.subtleBorder,
                                  ),
                                ),
                                child: Text(
                                  '原填：${person.unit}${person.department.isNotEmpty ? ' · ${person.department}' : ''}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: NebulaColors.textSecondary,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (sameUnitCount > 1 && current != null)
                                TextButton(
                                  onPressed: () =>
                                      _applySameUnit(person.unit, current),
                                  child: Text('套用到全部 $sameUnitCount 位同单位人员'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          for (final code in item.candidateCodes)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Material(
                                color: current == code
                                    ? NebulaColors.selectedTint
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(9),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(9),
                                  onTap: () => setState(
                                    () => _choices[person.number] =
                                        current == code ? null : code,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(9),
                                      border: Border.all(
                                        color: current == code
                                            ? NebulaColors.cobalt
                                                .withValues(alpha: 0.45)
                                            : NebulaColors.divider,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          current == code
                                              ? Icons.radio_button_checked
                                              : Icons.radio_button_off,
                                          size: 16,
                                          color: current == code
                                              ? NebulaColors.cobalt
                                              : NebulaColors.textMuted,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            widget.orgIndex.paths[code] ?? code,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: current == code
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: NebulaColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  NebulaOutlineButton(
                    label: '稍后手动调整',
                    compact: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 8),
                  NebulaGradientButton(
                    label: chosenMap.isEmpty
                        ? '确认归属'
                        : '确认归属 (${chosenMap.length}/${widget.matches.length})',
                    icon: Icons.check_rounded,
                    compact: true,
                    onPressed: chosenMap.isEmpty
                        ? null
                        : () => Navigator.pop(context, chosenMap),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分组集中归属弹窗返回值：每人最终目标节点 + 需持久化记忆的单位名映射。
class GroupedOrgResolveResult {
  const GroupedOrgResolveResult({
    required this.personAssignments,
    required this.unitMappingsToSave,
  });

  final Map<String, String> personAssignments;
  final Map<String, String> unitMappingsToSave;
}

/// 按填写单位名称聚合的未归属/歧义人员集中归属弹窗：
/// 支持选一次组织节点覆盖整组，也支持展开单人微调，并可选记住映射供后续自动命中。
class GroupedOrgResolveDialog extends StatefulWidget {
  const GroupedOrgResolveDialog({
    super.key,
    required this.orgRoot,
    required this.orgIndex,
    required this.groups,
  });

  final OrgNode orgRoot;
  final OrganizationIndex orgIndex;
  final List<UnassignedOrgGroup> groups;

  @override
  State<GroupedOrgResolveDialog> createState() => _GroupedOrgResolveDialogState();
}

class _GroupedOrgResolveDialogState extends State<GroupedOrgResolveDialog> {
  final Map<String, String?> _groupChoices = {};
  final Map<String, String?> _memberOverrides = {};
  final Set<String> _expandedGroups = {};
  bool _rememberMapping = true;

  String _groupKey(int idx, UnassignedOrgGroup g) => '${idx}_${g.rawUnitName}';

  int get _totalPeopleCount =>
      widget.groups.fold(0, (sum, g) => sum + g.members.length);

  int get _assignedCount {
    var count = 0;
    for (var i = 0; i < widget.groups.length; i++) {
      final g = widget.groups[i];
      final gk = _groupKey(i, g);
      final groupCode = _groupChoices[gk];
      for (final m in g.members) {
        final code = _memberOverrides[m.person.number] ?? groupCode;
        if (code != null && code.isNotEmpty) count++;
      }
    }
    return count;
  }

  Future<void> _pickOrgForGroup(int idx, UnassignedOrgGroup group) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => OrgTreePickerDialog(
        orgRoot: widget.orgRoot,
        orgIndex: widget.orgIndex,
        selectedPeopleCount: group.members.length,
        title: '为「${group.rawUnitName}」选择归属节点',
        subtitle: '共 ${group.members.length} 人将整组归属至所选单位、部门或村委会',
      ),
    );
    if (chosen == null || !mounted) return;
    final gk = _groupKey(idx, group);
    setState(() {
      _groupChoices[gk] = chosen;
      // 重设整组节点时，清除该组内尚未特殊微调的冲突覆盖，保持整组一致
      for (final m in group.members) {
        _memberOverrides.remove(m.person.number);
      }
    });
  }

  Future<void> _pickOrgForMember(UnassignedOrgMember member) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => OrgTreePickerDialog(
        orgRoot: widget.orgRoot,
        orgIndex: widget.orgIndex,
        selectedPeopleCount: 1,
        title: '单人微调：${member.person.name}',
        subtitle:
            '原填：${member.person.unit}${member.person.department.isNotEmpty ? ' · ${member.person.department}' : ''}',
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _memberOverrides[member.person.number] = chosen;
    });
  }

  void _confirm() {
    final personAssignments = <String, String>{};
    final unitMappings = <String, String>{};

    for (var i = 0; i < widget.groups.length; i++) {
      final g = widget.groups[i];
      final gk = _groupKey(i, g);
      final groupCode = _groupChoices[gk];
      if (_rememberMapping &&
          groupCode != null &&
          g.normalizedKey.isNotEmpty &&
          !isGenericOrgNodeName(g.rawUnitName)) {
        unitMappings[g.rawUnitName] = groupCode;
      }
      for (final m in g.members) {
        final code = _memberOverrides[m.person.number] ?? groupCode;
        if (code != null && code.isNotEmpty) {
          personAssignments[m.person.number] = code;
        }
      }
    }

    Navigator.pop(
      context,
      GroupedOrgResolveResult(
        personAssignments: personAssignments,
        unitMappingsToSave: unitMappings,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalPeople = _totalPeopleCount;
    final assignedPeople = _assignedCount;

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 660),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: NebulaColors.warningSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.account_tree_outlined,
                      size: 20,
                      color: NebulaColors.warningAmber,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '未归属人员集中归属（共 ${widget.groups.length} 组 · $totalPeople 人）',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                        const Text(
                          '已按填写单位名自动分组：选一次组织节点覆盖整组，可随时展开微调单人归属',
                          style: TextStyle(
                            fontSize: 12,
                            color: NebulaColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: NebulaColors.subtleBorder),
                ),
                child: Row(
                  children: [
                    Checkbox(
                      value: _rememberMapping,
                      onChanged: (v) =>
                          setState(() => _rememberMapping = v ?? true),
                    ),
                    const Expanded(
                      child: Text(
                        '记住人工选定的「填写单位名 → 组织节点」映射（下次导入同写法自动命中，可在全局设置中管理）',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: NebulaColors.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  itemCount: widget.groups.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final group = widget.groups[idx];
                    final gk = _groupKey(idx, group);
                    final groupCode = _groupChoices[gk];
                    final isExpanded = _expandedGroups.contains(gk);
                    final groupPath = groupCode != null
                        ? (widget.orgIndex.paths[groupCode] ?? groupCode)
                        : '';
                    final canRemember = group.normalizedKey.isNotEmpty &&
                        !isGenericOrgNodeName(group.rawUnitName);

                    return NebulaCard(
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      group.rawUnitName,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: NebulaColors.textPrimary,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: NebulaColors.selectedTint,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '${group.members.length} 人',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: NebulaColors.cobalt,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: group.hasCandidates
                                            ? NebulaColors.warningSoft
                                            : NebulaColors.panelTint,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        group.hasCandidates ? '同名歧义' : '未自动匹配',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: group.hasCandidates
                                              ? NebulaColors.warningAmber
                                              : NebulaColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              NebulaGradientButton(
                                label: groupCode == null ? '选择组织节点' : '重选节点',
                                icon: Icons.account_tree_outlined,
                                compact: true,
                                onPressed: () => _pickOrgForGroup(idx, group),
                              ),
                            ],
                          ),
                          if (groupPath.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: NebulaColors.selectedTint
                                    .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: NebulaColors.cobalt
                                      .withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.check_circle_rounded,
                                    size: 16,
                                    color: NebulaColors.cobalt,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '整组目标：$groupPath${canRemember && _rememberMapping ? '（将记忆映射）' : ''}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: NebulaColors.cobalt,
                                      ),
                                    ),
                                  ),
                                  InkWell(
                                    onTap: () => setState(
                                      () => _groupChoices.remove(gk),
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 15,
                                        color: NebulaColors.textMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (group.sharedCandidates.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            for (final candCode in group.sharedCandidates)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => setState(() {
                                    _groupChoices[gk] =
                                        groupCode == candCode ? null : candCode;
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: groupCode == candCode
                                          ? NebulaColors.selectedTint
                                          : const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: groupCode == candCode
                                            ? NebulaColors.cobalt
                                                .withValues(alpha: 0.45)
                                            : NebulaColors.divider,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          groupCode == candCode
                                              ? Icons.radio_button_checked
                                              : Icons.radio_button_off,
                                          size: 15,
                                          color: groupCode == candCode
                                              ? NebulaColors.cobalt
                                              : NebulaColors.textMuted,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            widget.orgIndex.paths[candCode] ??
                                                candCode,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: groupCode == candCode
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: NebulaColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                ),
                                onPressed: () => setState(() {
                                  if (!_expandedGroups.remove(gk)) {
                                    _expandedGroups.add(gk);
                                  }
                                }),
                                icon: Icon(
                                  isExpanded
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 17,
                                ),
                                label: Text(
                                  isExpanded
                                      ? '收起人员明细'
                                      : '展开单人微调 (${group.members.length}人)',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                          if (isExpanded) ...[
                            const Divider(height: 10),
                            for (final member in group.members)
                              _buildMemberRow(member, groupCode),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  NebulaOutlineButton(
                    label: '稍后处理',
                    compact: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 8),
                  NebulaGradientButton(
                    label: assignedPeople == 0
                        ? '确认归属'
                        : '确认归属 ($assignedPeople/$totalPeople)',
                    icon: Icons.check_rounded,
                    compact: true,
                    onPressed: assignedPeople == 0 ? null : _confirm,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMemberRow(UnassignedOrgMember member, String? groupCode) {
    final p = member.person;
    final overrideCode = _memberOverrides[p.number];
    final effectiveCode = overrideCode ?? groupCode;
    final effectivePath = effectiveCode != null
        ? (widget.orgIndex.paths[effectiveCode] ?? effectiveCode)
        : '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${p.name}${p.department.isNotEmpty ? ' · ${p.department}' : ''}${p.job.isNotEmpty ? '（${p.job}）' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: NebulaColors.textPrimary,
                  ),
                ),
                Text(
                  effectivePath.isEmpty
                      ? '尚未指定归属'
                      : '${overrideCode != null ? '[单人微调] ' : '[随整组] '}$effectivePath',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: effectivePath.isEmpty
                        ? NebulaColors.textMuted
                        : NebulaColors.cobalt,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => _pickOrgForMember(member),
            child: Text(overrideCode == null ? '微调' : '修改'),
          ),
        ],
      ),
    );
  }
}
