import 'package:flutter/material.dart';

import '../codec/legacy_package_codec.dart';
import '../data/local_file_io.dart';
import '../domain/models.dart';
import '../domain/organization.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';
import 'task_progress_dialog.dart';

/// 统一组织机构包（.zip）导入流程：若本地已有机构树则弹窗询问「增量合并」或「完全覆盖」。
Future<void> importOrgPackageWithModePrompt({
  required BuildContext context,
  required ArchiveController controller,
  required ValueChanged<String> onFeedback,
}) async {
  final handle = await pickSingleLocalFileHandle(
    allowedExtensions: const ['zip'],
    dialogTitle: '选择组织机构包（当前部门.zip）',
  );
  if (handle == null || !context.mounted) return;
  try {
    final bytes = await runWithTaskProgress(
      context: context,
      initialTitle: '正在读取组织机构包...',
      initialLabel: '正在解析机构包文件：${handle.name}',
      icon: Icons.account_tree_outlined,
      task: (_) async {
        final raw = await handle.readAsBytes();
        decodeOrganizationPackage(raw);
        return raw;
      },
    );
    if (!context.mounted) return;
    final incoming = decodeOrganizationPackage(bytes);
    var mode = OrgImportMode.replace;
    if (controller.orgRoot != null) {
      final chosen = await askOrgImportModeDialog(
        context,
        existingNodeCount: controller.orgIndex.nodeCount,
        incomingNodeCount: OrganizationIndex(incoming).nodeCount,
      );
      if (chosen == null || !context.mounted) return;
      mode = chosen;
    }
    final count = await runWithTaskProgress<int>(
      context: context,
      initialTitle: '正在导入组织机构包...',
      initialLabel: mode == OrgImportMode.merge && controller.orgRoot != null
          ? '正在增量合并机构树并重匹配人员归属...'
          : '正在更新机构树并重匹配全库人员归属...',
      initialTotal: 3,
      icon: Icons.account_tree_outlined,
      task: (update) => controller.importOrganizationPackageBytes(
        bytes,
        mode: mode,
        onProgress: (done, total, label) =>
            update(done: done, total: total, label: label),
      ),
    );
    onFeedback(
      mode == OrgImportMode.merge
          ? '已增量合并组织机构树，当前共 $count 个机构节点并已重匹配人员归属'
          : '组织机构树已更新，共导入 $count 个机构节点并已重新匹配人员归属',
    );
  } catch (err) {
    onFeedback('导入组织机构失败：$err');
  }
}

/// 导入组织机构包时询问「增量合并」或「完全覆盖」。
Future<OrgImportMode?> askOrgImportModeDialog(
  BuildContext context, {
  required int existingNodeCount,
  required int incomingNodeCount,
}) {
  return showDialog<OrgImportMode>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.account_tree_outlined, color: NebulaColors.cobalt, size: 22),
          SizedBox(width: 8),
          Expanded(child: Text('选择组织机构导入方式')),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '当前本地已有 $existingNodeCount 个机构节点，新机构包共包含 $incomingNodeCount 个节点。请选择导入策略：',
              style: const TextStyle(fontSize: 13, color: NebulaColors.textSecondary),
            ),
            const SizedBox(height: 12),
            _ImportModeOptionCard(
              title: '增量合并（推荐）',
              subtitle: '按机构编码融合双方独有分支，重叠节点以新包名称与类型为基准更新',
              icon: Icons.merge_type_rounded,
              recommended: true,
              onTap: () => Navigator.pop(ctx, OrgImportMode.merge),
            ),
            const SizedBox(height: 8),
            _ImportModeOptionCard(
              title: '完全覆盖',
              subtitle: '使用新机构包完整替换本地组织机构树，并重算全库人员归属',
              icon: Icons.sync_alt_rounded,
              onTap: () => Navigator.pop(ctx, OrgImportMode.replace),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
      ],
    ),
  );
}

class _ImportModeOptionCard extends StatelessWidget {
  const _ImportModeOptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.recommended = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: recommended ? NebulaColors.selectedTint : const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: recommended
                  ? NebulaColors.cobalt.withValues(alpha: 0.45)
                  : NebulaColors.subtleBorder,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  icon,
                  size: 19,
                  color: recommended ? NebulaColors.cobalt : NebulaColors.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: recommended
                            ? NebulaColors.cobalt
                            : NebulaColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: NebulaColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: NebulaColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// 独立宽敞的「组织架构管理」弹窗（仅管理版可见与可用）。
class OrgManageDialog extends StatefulWidget {
  const OrgManageDialog({
    super.key,
    required this.controller,
    required this.onFeedback,
  });

  final ArchiveController controller;
  final ValueChanged<String> onFeedback;

  @override
  State<OrgManageDialog> createState() => _OrgManageDialogState();
}

class _OrgManageDialogState extends State<OrgManageDialog> {
  OrgNode? _draftRoot;
  OrganizationIndex _draftIndex = OrganizationIndex(null);
  final Set<String> _expanded = {};
  final Set<String> _deletedCodes = {};
  final ScrollController _treeVScroll = ScrollController();
  final ScrollController _treeHScroll = ScrollController();

  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _rootNameCtrl = TextEditingController();
  final TextEditingController _editNameCtrl = TextEditingController();
  final TextEditingController _addNameCtrl = TextEditingController();

  String _rootType = 'group';
  String _editType = 'unit';
  String _addType = 'dept';
  String? _selectedCode;
  String _searchQuery = '';
  String? _inlineMessage;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _draftRoot = _cloneTree(widget.controller.orgRoot);
    _rebuildIndex();
    if (_draftRoot != null) {
      _expanded.add(_draftRoot!.code);
      for (final c in _draftRoot!.children) {
        _expanded.add(c.code);
      }
      _selectNode(_draftRoot!);
    }
  }

  @override
  void dispose() {
    _treeVScroll.dispose();
    _treeHScroll.dispose();
    _searchCtrl.dispose();
    _rootNameCtrl.dispose();
    _editNameCtrl.dispose();
    _addNameCtrl.dispose();
    super.dispose();
  }

  static OrgNode? _cloneTree(OrgNode? node) {
    if (node == null) return null;
    return OrgNode(
      code: node.code,
      name: node.name,
      type: node.type,
      children: [for (final c in node.children) _cloneTree(c)!],
    );
  }

  static String _normalizeNodeType(String raw) {
    if (raw == 'group' || raw == 'unit' || raw == 'dept') return raw;
    return 'dept';
  }

  static String _typeLabel(String raw) {
    return switch (raw) {
      'group' => '分组',
      'unit' => '单位',
      _ => '部门',
    };
  }

  void _rebuildIndex() {
    _draftIndex = OrganizationIndex(_draftRoot);
  }

  OrgNode? _findNode(OrgNode? cursor, String code) {
    if (cursor == null) return null;
    if (cursor.code == code) return cursor;
    for (final c in cursor.children) {
      final hit = _findNode(c, code);
      if (hit != null) return hit;
    }
    return null;
  }

  (OrgNode? parent, int index) _findParentAndIndex(
    OrgNode cursor,
    String targetCode,
  ) {
    for (var i = 0; i < cursor.children.length; i++) {
      if (cursor.children[i].code == targetCode) {
        return (cursor, i);
      }
      final deep = _findParentAndIndex(cursor.children[i], targetCode);
      if (deep.$1 != null) return deep;
    }
    return (null, -1);
  }

  void _selectNode(OrgNode node) {
    setState(() {
      _selectedCode = node.code;
      _editNameCtrl.text = node.name;
      _editType = _normalizeNodeType(node.type);
      _inlineMessage = null;
    });
  }

  void _createRoot() {
    final name = _rootNameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _inlineMessage = '请输入顶级组织名称');
      return;
    }
    final root = OrgNode(
      code: generateUniqueOrgCode(null, _rootType),
      name: name,
      type: _rootType,
    );
    setState(() {
      _draftRoot = root;
      _expanded.add(root.code);
      _rebuildIndex();
      _dirty = true;
      _rootNameCtrl.clear();
    });
    _selectNode(root);
    setState(() => _inlineMessage = '已创建顶级组织「$name」');
  }

  void _applyNodeEdit() {
    final root = _draftRoot;
    final code = _selectedCode;
    if (root == null || code == null) return;
    final name = _editNameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _inlineMessage = '节点名称不能为空');
      return;
    }
    setState(() {
      _draftRoot = orgUpdateNode(root, code, name: name, type: _editType);
      _rebuildIndex();
      _dirty = true;
      _inlineMessage = '已更新「$name」（编码保持不变，保存后自动同步人员单位/部门显示）';
    });
  }

  void _addChildNode() {
    final root = _draftRoot;
    final parentCode = _selectedCode;
    if (root == null || parentCode == null) return;
    final name = _addNameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _inlineMessage = '请输入要添加的下级节点名称');
      return;
    }
    final child = OrgNode(
      code: generateUniqueOrgCode(root, _addType),
      name: name,
      type: _addType,
    );
    setState(() {
      _draftRoot = orgAddChild(root, parentCode, child);
      _expanded.add(parentCode);
      _rebuildIndex();
      _dirty = true;
      _addNameCtrl.clear();
      _inlineMessage = '已添加下级「$name」';
    });
  }

  void _moveSelectedSibling(int delta) {
    final root = _draftRoot;
    final code = _selectedCode;
    if (root == null || code == null || root.code == code) return;
    setState(() {
      _draftRoot = orgMoveSibling(root, code, delta);
      _rebuildIndex();
      _dirty = true;
      _inlineMessage = delta < 0 ? '已在同级中上移一位' : '已在同级中下移一位';
    });
  }

  Future<void> _reparentSelected() async {
    final root = _draftRoot;
    final code = _selectedCode;
    if (root == null || code == null || root.code == code) return;
    final selected = _findNode(root, code);
    if (selected == null) return;
    final forbidden = collectOrgSubtreeCodes(selected);
    final currentParent = _draftIndex.parents[code];

    final newParentCode = await showDialog<String>(
      context: context,
      builder: (ctx) => _ParentPickerDialog(
        root: root,
        forbiddenCodes: forbidden,
        currentParentCode: currentParent,
      ),
    );
    if (newParentCode == null || !mounted) return;
    try {
      setState(() {
        _draftRoot = orgReparentNode(root, code, newParentCode);
        _expanded.add(newParentCode);
        _rebuildIndex();
        _dirty = true;
        _inlineMessage = '已将「${selected.name}」调整至「${_draftIndex.labels[newParentCode]}」下';
      });
    } on FormatException catch (err) {
      setState(() => _inlineMessage = err.message);
    }
  }

  Future<void> _deleteSelected() async {
    final root = _draftRoot;
    final code = _selectedCode;
    if (root == null || code == null) return;
    final selected = _findNode(root, code);
    if (selected == null) return;

    final subtreeCodes = collectOrgSubtreeCodes(selected);
    final affectedPeople = widget.controller.countPeopleInOrgCodes(subtreeCodes);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除组织节点'),
        content: Text(
          '确定删除「${selected.name}」吗？\n\n'
          '• 将移除 ${subtreeCodes.length} 个组织节点（含所有子孙节点）；\n'
          '• 当前关联的 $affectedPeople 名人员将在保存后转为「未归属」，绝不会删除任何人员档案。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: NebulaColors.dangerRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() {
      _deletedCodes.addAll(subtreeCodes);
      _draftRoot = orgDeleteNode(root, code);
      _rebuildIndex();
      _dirty = true;
      if (_draftRoot != null) {
        _selectedCode = _draftRoot!.code;
        _editNameCtrl.text = _draftRoot!.name;
        _editType = _normalizeNodeType(_draftRoot!.type);
      } else {
        _selectedCode = null;
        _editNameCtrl.clear();
      }
      _inlineMessage = '已从草稿中删除「${selected.name}」（关联 $affectedPeople 人将转为未归属）';
    });
  }

  Future<void> _exportPackage() async {
    final tree = _draftRoot;
    if (tree == null) {
      setState(() => _inlineMessage = '请先创建或导入组织机构树后再导出');
      return;
    }
    try {
      final bytes = await runWithTaskProgress(
        context: context,
        initialTitle: '正在导出组织机构包...',
        initialLabel: '正在生成 1.1.0 兼容格式机构包（.zip）...',
        icon: Icons.file_download_outlined,
        hint: '请稍候，打包完成后将自动弹出保存窗口',
        task: (_) async => widget.controller.exportOrganizationPackageBytes(
          treeOverride: tree,
        ),
      );
      final saved = await saveLocalFile(
        fileName: '当前部门.zip',
        bytes: bytes,
        allowedExtensions: const ['zip'],
        dialogTitle: '导出组织机构包（可用于用户版导入）',
      );
      if (saved != null) {
        widget.onFeedback('组织机构包（.zip）已导出，共 ${_draftIndex.nodeCount} 个节点');
        if (mounted) {
          setState(() => _inlineMessage = '已导出组织机构包（可发给用户版导入）');
        }
      }
    } catch (err) {
      if (mounted) setState(() => _inlineMessage = '导出失败：$err');
    }
  }

  Future<void> _saveAllChanges() async {
    try {
      await runWithTaskProgress<void>(
        context: context,
        initialTitle: '正在保存组织机构调整...',
        initialLabel: '正在保存机构树并同步更新人员归属...',
        initialTotal: 3,
        icon: Icons.save_outlined,
        task: (update) async {
          await widget.controller.saveManagedOrganization(
            _draftRoot,
            deletedCodes: _deletedCodes,
            onProgress: (done, total, label) =>
                update(done: done, total: total, label: label),
          );
        },
      );
      if (!mounted) return;
      widget.onFeedback('组织机构架构已保存，人员归属与显示名已同步更新');
      Navigator.pop(context, true);
    } catch (err) {
      if (mounted) setState(() => _inlineMessage = '保存失败：$err');
    }
  }

  Future<void> _handleClose() async {
    if (!_dirty) {
      Navigator.pop(context, false);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃未保存的架构修改？'),
        content: const Text('当前有尚未保存的组织机构调整，关闭后将不会写入本地档案库。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      Navigator.pop(context, false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isNarrow = screen.width < 760;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleClose();
      },
      child: Dialog(
        backgroundColor: NebulaColors.canvas,
        insetPadding: EdgeInsets.all(isNarrow ? 10 : 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960, maxHeight: 680),
          child: Padding(
            padding: EdgeInsets.all(isNarrow ? 14 : 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(isNarrow),
                const SizedBox(height: 12),
                if (_inlineMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: NebulaColors.selectedTint,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: NebulaColors.cobalt.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      _inlineMessage!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: NebulaColors.cobalt,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Expanded(
                  child: _draftRoot == null
                      ? _buildEmptyTreeCard()
                      : isNarrow
                      ? Column(
                          children: [
                            Expanded(child: _buildTreeCard()),
                            const SizedBox(height: 10),
                            Expanded(child: _buildInspectorCard()),
                          ],
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 5, child: _buildTreeCard()),
                            const SizedBox(width: 14),
                            Expanded(flex: 6, child: _buildInspectorCard()),
                          ],
                        ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      _dirty ? '有未保存的架构变更' : '尚未修改',
                      style: TextStyle(
                        fontSize: 12,
                        color: _dirty
                            ? NebulaColors.warningAmber
                            : NebulaColors.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    NebulaOutlineButton(
                      label: '取消',
                      compact: true,
                      onPressed: _handleClose,
                    ),
                    const SizedBox(width: 8),
                    NebulaGradientButton(
                      label: '保存全部变更',
                      icon: Icons.save_outlined,
                      compact: true,
                      onPressed: _dirty ? _saveAllChanges : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isNarrow) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: NebulaColors.selectedTint,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.account_tree_rounded,
            size: 20,
            color: NebulaColors.cobalt,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '组织架构管理',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: NebulaColors.panelTint,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: NebulaColors.subtleBorder),
                    ),
                    child: Text(
                      '共 ${_draftIndex.nodeCount} 个节点',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: NebulaColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              if (!isNarrow)
                const Text(
                  '支持新建、改名（保编码同步人员）、排序、调整上级、删除（仅转未归属）与导出机构包',
                  style: TextStyle(fontSize: 11.5, color: NebulaColors.textMuted),
                ),
            ],
          ),
        ),
        NebulaOutlineButton(
          label: '导出机构包 (.zip)',
          icon: Icons.file_download_outlined,
          compact: true,
          onPressed: _draftRoot == null ? null : _exportPackage,
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: '关闭',
          onPressed: _handleClose,
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }

  Widget _buildEmptyTreeCard() {
    return NebulaCard(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(
                Icons.account_tree_outlined,
                size: 42,
                color: NebulaColors.cobalt,
              ),
              const SizedBox(height: 10),
              const Text(
                '当前尚无组织机构树',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: NebulaColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                '请先创建一个顶级组织节点（例如：XX县 或 县直单位总览），随后即可逐级添加下级单位与部门。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: NebulaColors.textMuted),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _rootNameCtrl,
                decoration: const InputDecoration(
                  labelText: '顶级组织名称',
                  hintText: '如：新干县',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _rootType,
                decoration: const InputDecoration(labelText: '节点类型'),
                items: const [
                  DropdownMenuItem(value: 'group', child: Text('分组 / 区域')),
                  DropdownMenuItem(value: 'unit', child: Text('实体单位')),
                  DropdownMenuItem(value: 'dept', child: Text('部门 / 科室')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _rootType = v);
                },
              ),
              const SizedBox(height: 14),
              NebulaGradientButton(
                label: '创建顶级组织',
                icon: Icons.add_rounded,
                onPressed: _createRoot,
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _matchesFilter(OrgNode node, String q) {
    if (q.isEmpty) return true;
    if (node.name.toLowerCase().contains(q)) return true;
    for (final c in node.children) {
      if (_matchesFilter(c, q)) return true;
    }
    return false;
  }

  List<_ManageTreeRow> _collectManageRows(
    OrgNode node,
    int depth,
    String q,
  ) {
    if (!_matchesFilter(node, q)) return const [];
    final hasChildren = node.children.isNotEmpty;
    final isExpanded = q.isNotEmpty || _expanded.contains(node.code);
    final rows = <_ManageTreeRow>[
      _ManageTreeRow(
        node: node,
        depth: depth,
        hasChildren: hasChildren,
        expanded: isExpanded,
      ),
    ];
    if (hasChildren && isExpanded) {
      for (final c in node.children) {
        rows.addAll(_collectManageRows(c, depth + 1, q));
      }
    }
    return rows;
  }

  Widget _buildTreeCard() {
    final root = _draftRoot!;
    final q = _searchQuery.trim().toLowerCase();
    final rows = _collectManageRows(root, 0, q);

    return NebulaCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索机构节点名称...',
              prefixIcon: const Icon(Icons.search_rounded, size: 17),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 15),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                var maxW = constraints.maxWidth;
                final painter = TextPainter(
                  textDirection: Directionality.of(context),
                  maxLines: 1,
                );
                for (final r in rows) {
                  painter.text = TextSpan(
                    text: r.node.name,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  );
                  painter.layout();
                  final w = 10.0 + r.depth * 16.0 + 22 + 16 + 8 + painter.width + 64;
                  if (w > maxW) maxW = w;
                }
                return Scrollbar(
                  controller: _treeHScroll,
                  thumbVisibility: maxW > constraints.maxWidth + 0.5,
                  child: SingleChildScrollView(
                    controller: _treeHScroll,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: maxW,
                      height: constraints.maxHeight,
                      child: Scrollbar(
                        controller: _treeVScroll,
                        child: ListView.builder(
                          controller: _treeVScroll,
                          itemCount: rows.length,
                          itemBuilder: (_, idx) {
                            final item = rows[idx];
                            final selected = _selectedCode == item.node.code;
                            return Material(
                              color: selected
                                  ? NebulaColors.selectedTint
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () => _selectNode(item.node),
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    left: 8.0 + item.depth * 16.0,
                                    right: 8,
                                    top: 7,
                                    bottom: 7,
                                  ),
                                  child: Row(
                                    children: [
                                      if (item.hasChildren)
                                        GestureDetector(
                                          onTap: () => setState(() {
                                            if (!_expanded.remove(item.node.code)) {
                                              _expanded.add(item.node.code);
                                            }
                                          }),
                                          behavior: HitTestBehavior.opaque,
                                          child: Icon(
                                            item.expanded
                                                ? Icons.keyboard_arrow_down_rounded
                                                : Icons.keyboard_arrow_right_rounded,
                                            size: 18,
                                            color: NebulaColors.textMuted,
                                          ),
                                        )
                                      else
                                        const SizedBox(width: 18),
                                      const SizedBox(width: 4),
                                      Icon(
                                        item.node.type == 'group'
                                            ? Icons.account_balance_outlined
                                            : item.node.type == 'unit'
                                            ? Icons.apartment_rounded
                                            : Icons.groups_2_outlined,
                                        size: 15,
                                        color: selected
                                            ? NebulaColors.cobalt
                                            : NebulaColors.textSecondary,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          item.node.name,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: selected
                                                ? NebulaColors.cobalt
                                                : NebulaColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: NebulaColors.panelTint,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          _typeLabel(item.node.type),
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            color: NebulaColors.textMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInspectorCard() {
    final root = _draftRoot!;
    final selected =
        _selectedCode != null ? _findNode(root, _selectedCode!) : null;
    if (selected == null) {
      return const NebulaCard(
        padding: EdgeInsets.all(16),
        child: Center(
          child: Text(
            '请在左侧机构树中选择一个节点进行管理',
            style: TextStyle(color: NebulaColors.textMuted),
          ),
        ),
      );
    }

    final isRoot = selected.code == root.code;
    final (parentNode, siblingIdx) = isRoot
        ? (null, -1)
        : _findParentAndIndex(root, selected.code);
    final canMoveUp = parentNode != null && siblingIdx > 0;
    final canMoveDown =
        parentNode != null && siblingIdx >= 0 && siblingIdx < parentNode.children.length - 1;
    final subtreeCodes = collectOrgSubtreeCodes(selected);
    final affectedPeople = widget.controller.countPeopleInOrgCodes(subtreeCodes);

    return NebulaCard(
      padding: const EdgeInsets.all(14),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '当前节点：${selected.name}',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: NebulaColors.panelTint,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '当前关联 $affectedPeople 人',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: NebulaColors.cobalt,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              '路径：${_draftIndex.paths[selected.code] ?? selected.name} · 编码：${selected.code}',
              style: const TextStyle(fontSize: 11.5, color: NebulaColors.textMuted),
            ),
            const Divider(height: 18),

            // 1. 基本属性编辑
            const Text(
              '编辑名称与类型',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _editNameCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: '节点名称',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('edit-type-${selected.code}-$_editType'),
                    initialValue: _editType,
                    isDense: true,
                    decoration: const InputDecoration(labelText: '类型'),
                    items: const [
                      DropdownMenuItem(value: 'group', child: Text('分组')),
                      DropdownMenuItem(value: 'unit', child: Text('单位')),
                      DropdownMenuItem(value: 'dept', child: Text('部门')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _editType = v);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                NebulaGradientButton(
                  label: '应用修改',
                  compact: true,
                  onPressed: _applyNodeEdit,
                ),
              ],
            ),
            const Divider(height: 22),

            // 2. 新增下级节点
            const Text(
              '新增下级节点',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _addNameCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: '下级节点名称',
                      hintText: '输入单位、内设部门或下属机构名',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    initialValue: _addType,
                    isDense: true,
                    decoration: const InputDecoration(labelText: '类型'),
                    items: const [
                      DropdownMenuItem(value: 'group', child: Text('分组')),
                      DropdownMenuItem(value: 'unit', child: Text('单位')),
                      DropdownMenuItem(value: 'dept', child: Text('部门')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _addType = v);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                NebulaOutlineButton(
                  label: '添加下级',
                  icon: Icons.add_rounded,
                  compact: true,
                  onPressed: _addChildNode,
                ),
              ],
            ),
            const Divider(height: 22),

            // 3. 结构调整与删除
            const Text(
              '层级排序与危险操作',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NebulaOutlineButton(
                  label: '同级上移',
                  icon: Icons.arrow_upward_rounded,
                  compact: true,
                  onPressed: canMoveUp ? () => _moveSelectedSibling(-1) : null,
                ),
                NebulaOutlineButton(
                  label: '同级下移',
                  icon: Icons.arrow_downward_rounded,
                  compact: true,
                  onPressed: canMoveDown ? () => _moveSelectedSibling(1) : null,
                ),
                NebulaOutlineButton(
                  label: '调整上级节点',
                  icon: Icons.drive_file_move_outlined,
                  compact: true,
                  onPressed: isRoot ? null : _reparentSelected,
                ),
                NebulaOutlineButton(
                  label: '删除节点',
                  icon: Icons.delete_outline_rounded,
                  danger: true,
                  compact: true,
                  onPressed: _deleteSelected,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ManageTreeRow {
  const _ManageTreeRow({
    required this.node,
    required this.depth,
    required this.hasChildren,
    required this.expanded,
  });

  final OrgNode node;
  final int depth;
  final bool hasChildren;
  final bool expanded;
}

class _ParentPickerDialog extends StatefulWidget {
  const _ParentPickerDialog({
    required this.root,
    required this.forbiddenCodes,
    required this.currentParentCode,
  });

  final OrgNode root;
  final Set<String> forbiddenCodes;
  final String? currentParentCode;

  @override
  State<_ParentPickerDialog> createState() => _ParentPickerDialogState();
}

class _ParentPickerDialogState extends State<_ParentPickerDialog> {
  String? _picked;

  void _collect(OrgNode node, int depth, List<(OrgNode, int)> out) {
    if (widget.forbiddenCodes.contains(node.code)) return;
    out.add((node, depth));
    for (final c in node.children) {
      _collect(c, depth + 1, out);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = <(OrgNode, int)>[];
    _collect(widget.root, 0, rows);

    return AlertDialog(
      title: const Text('选择新的上级节点'),
      content: SizedBox(
        width: 440,
        height: 360,
        child: ListView.builder(
          itemCount: rows.length,
          itemBuilder: (_, idx) {
            final (node, depth) = rows[idx];
            final isCurrent = node.code == widget.currentParentCode;
            final selected = _picked == node.code;
            return Material(
              color: selected ? NebulaColors.selectedTint : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _picked = node.code),
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 8.0 + depth * 16.0,
                    right: 10,
                    top: 8,
                    bottom: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          node.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                            color: selected
                                ? NebulaColors.cobalt
                                : NebulaColors.textPrimary,
                          ),
                        ),
                      ),
                      if (isCurrent)
                        const Text(
                          '当前上级',
                          style: TextStyle(
                            fontSize: 11,
                            color: NebulaColors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _picked == null
              ? null
              : () => Navigator.pop(context, _picked),
          child: const Text('确定调整'),
        ),
      ],
    );
  }
}
