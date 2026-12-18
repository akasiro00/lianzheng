import 'dart:convert';

import 'package:flutter/material.dart';

import '../config/edition.dart';
import '../data/local_file_io.dart';
import '../data/repository_factory.dart';
import '../domain/archive_dates.dart';
import '../domain/identity.dart';
import '../domain/models.dart';
import '../state/archive_controller.dart';
import '../state/draft_controller.dart';
import '../theme/nebula_theme.dart';
import '../widgets/archive_detail_dialog.dart';
import '../widgets/glass_panel.dart';
import '../widgets/import_report_dialog.dart';
import '../widgets/kinship_star_dialog.dart';
import '../widgets/masked_value_text.dart';
import '../widgets/org_assign_dialogs.dart';
import '../widgets/org_manage_dialog.dart';
import '../widgets/org_tree_panel.dart';
import '../widgets/progress_bar.dart';
import '../widgets/progress_ring.dart';
import '../widgets/required_rules_dialog.dart';
import '../widgets/stat_cards.dart';
import '../widgets/surname_avatar.dart';
import '../widgets/task_progress_dialog.dart';
import '../widgets/version_history_dialog.dart';

enum LayoutTier { desktop, tablet, mobile }

/// 单位汇聚（单位档案库）三端自适应工作区。
class UnitArchiveView extends StatefulWidget {
  const UnitArchiveView({
    super.key,
    required this.controller,
    required this.draftController,
    required this.tier,
    required this.onFeedback,
  });

  final ArchiveController controller;
  final DraftController draftController;
  final LayoutTier tier;
  final ValueChanged<String> onFeedback;

  @override
  State<UnitArchiveView> createState() => _UnitArchiveViewState();
}

class _UnitArchiveViewState extends State<UnitArchiveView> {
  late final TextEditingController _searchCtrl;
  final ScrollController _tableHorizontalCtrl = ScrollController();
  bool _sidebarCollapsed = false;
  double _sidebarWidth = 232.0;
  bool _resizingSidebar = false;

  bool get _canEdit =>
      kCanEditUnitArchive && widget.controller.canEditUnitArchive;

  bool get _canConfigRules =>
      kCanConfigureRequiredRules && widget.controller.canConfigureRequiredRules;

  bool get _canViewKinshipStar =>
      kCanViewKinshipStar && widget.controller.canViewKinshipStar;

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(text: widget.controller.searchQuery);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _tableHorizontalCtrl.dispose();
    super.dispose();
  }

  Future<void> _openDetail(
    PersonRecord person, {
    bool edit = false,
    VersionRecord? specificVersion,
  }) async {
    final version =
        specificVersion ?? await widget.controller.getCurrentVersion(person.number);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ArchiveDetailDialog(
        person: person,
        version: version,
        controller: widget.controller,
        initialEditing: edit && _canEdit,
      ),
    );
  }

  Future<void> _openHistory(PersonRecord person) async {
    await showDialog<void>(
      context: context,
      builder: (_) => VersionHistoryDialog(
        person: person,
        controller: widget.controller,
        onInspectVersion: (v) => _openDetail(person, specificVersion: v),
      ),
    );
  }

  Future<void> _openKinship(PersonRecord person) async {
    if (!_canViewKinshipStar) return;
    final graph = await widget.controller.buildKinshipFor(person.number);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => KinshipStarDialog(
        graph: graph,
        onOpenProfile: (target) => _openDetail(target),
        onRecenter: (personNumber) =>
            widget.controller.buildKinshipFor(personNumber),
        onLoadPersonVersion: (personNumber) =>
            widget.controller.getCurrentVersion(personNumber),
        onFeedback: widget.onFeedback,
      ),
    );
  }

  Future<void> _openRulesDialog() async {
    if (!_canConfigRules) return;
    await showDialog<void>(
      context: context,
      builder: (_) => RequiredRulesDialog(
        controller: widget.controller,
        onRulesSaved: (rules) => widget.draftController.syncRules(rules),
      ),
    );
  }

  Future<void> _openImportConfigBundleDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入配置包（同步组织机构与必填规则）'),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            decoration: const InputDecoration(
              hintText: '请粘贴管理版导出的配置包 JSON...',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('导入并重算进度'),
          ),
        ],
      ),
    );
    final raw = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true || raw.isEmpty || !mounted) return;
    try {
      await runWithTaskProgress<void>(
        context: context,
        initialTitle: '正在导入配置包...',
        initialLabel: '正在解析配置包并同步规则...',
        initialTotal: 2,
        icon: Icons.sync_rounded,
        task: (update) async {
          final parsed = jsonDecode(raw) as Map<String, dynamic>;
          await widget.controller.importConfigBundle(
            parsed,
            onProgress: (done, total, label) =>
                update(done: done, total: total, label: label),
          );
          widget.draftController.syncRules(widget.controller.rules);
        },
      );
      widget.onFeedback('配置包已导入，当前规则版本 ${widget.controller.rules.version}');
    } catch (e) {
      widget.onFeedback('配置包格式错误：$e');
    }
  }

  Future<void> _openAssignDialog() async {
    final selected = widget.controller.selectedNumbers;
    if (selected.isEmpty) {
      widget.onFeedback('请先勾选要调整组织归属的人员');
      return;
    }
    final orgRoot = widget.controller.orgRoot;
    final orgIndex = widget.controller.orgIndex;
    if (orgRoot == null || orgIndex.targets.isEmpty) {
      widget.onFeedback('请先导入组织机构树');
      return;
    }
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => OrgTreePickerDialog(
        orgRoot: orgRoot,
        orgIndex: orgIndex,
        selectedPeopleCount: selected.length,
      ),
    );
    if (chosen != null) {
      await widget.controller.assignSelectedOrganization(chosen);
      widget.onFeedback(
        '已将 ${selected.length} 名人员归属调整至 ${orgIndex.paths[chosen] ?? chosen}',
      );
    }
  }

  Future<void> _confirmBatchDelete() async {
    final selected = widget.controller.selectedNumbers;
    if (selected.isEmpty) {
      widget.onFeedback('请先勾选要删除的档案');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认批量删除'),
        content: Text(
          '确定删除选中的 ${selected.length} 份档案及其全部历史详表版本？删除后无法恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: NebulaColors.dangerRed,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.controller.deleteSelectedArchives();
      widget.onFeedback('已删除 ${selected.length} 份档案');
    }
  }

  PersonRecord? _requireSingleSelected(List<PersonRecord> visible) {
    final sel = widget.controller.selectedNumbers;
    if (sel.length != 1) {
      widget.onFeedback('此操作请勾选 1 名人员');
      return null;
    }
    final target = sel.first;
    return visible.where((p) => p.number == target).firstOrNull;
  }

  Future<void> _showReport(String title, List<ImportOutcome> outcomes) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ImportReportDialog(title: title, outcomes: outcomes),
    );
  }

  /// 弹出按填写单位名称分组的集中归属弹窗（批后与工具栏快捷入口共用）。
  Future<void> _openGroupedUnassignedResolveDialog() async {
    final orgRoot = widget.controller.orgRoot;
    if (orgRoot == null || widget.controller.orgIndex.targets.isEmpty) {
      widget.onFeedback('请先导入组织机构树');
      return;
    }
    final groups = widget.controller.findUnassignedOrgGroups();
    if (groups.isEmpty) {
      widget.onFeedback('当前所有人员均已匹配到组织机构');
      return;
    }
    final result = await showDialog<GroupedOrgResolveResult>(
      context: context,
      builder: (_) => GroupedOrgResolveDialog(
        orgRoot: orgRoot,
        orgIndex: widget.controller.orgIndex,
        groups: groups,
      ),
    );
    if (result == null || result.personAssignments.isEmpty) return;
    final stats = await widget.controller.applyGroupedOrgAssignments(
      personAssignments: result.personAssignments,
      unitMappingsToSave: result.unitMappingsToSave,
    );
    final memHint = stats.savedMappingCount > 0
        ? '，并记忆 ${stats.savedMappingCount} 条单位映射关系'
        : '';
    widget.onFeedback('已为 ${stats.assignedCount} 名未归属人员完成归属$memHint');
  }

  /// 统一带锁屏模态进度弹窗的导入执行器：
  /// 先立即弹出不可关闭的进度弹窗，依次执行“扫描/读取文档”与“解析入库”，彻底消除大批量读取时的假死感。
  Future<void> _runImportPipelineWithProgress({
    required String initialTitle,
    required String initialLabel,
    required int initialTotal,
    required String emptyMessage,
    required String reportTitle,
    required Future<List<PickedFilePayload>> Function(
      void Function(int done, int total, String label) onReadProgress,
    )
    loadFiles,
  }) async {
    final res = await runWithTaskProgress<
        ({List<PickedFilePayload> files, List<ImportOutcome> outcomes})>(
      context: context,
      initialTitle: initialTitle,
      initialLabel: initialLabel,
      initialTotal: initialTotal,
      icon: Icons.file_upload_outlined,
      hint: '请稍候，导入完成前请勿关闭应用',
      task: (update) async {
        final loaded = await loadFiles((done, total, label) {
          update(title: initialTitle, done: done, total: total, label: label);
        });
        if (loaded.isEmpty) {
          return (files: loaded, outcomes: const <ImportOutcome>[]);
        }
        update(
          title: '正在智能导入档案...',
          done: 0,
          total: loaded.length,
          label: '共读取 ${loaded.length} 个文档，正在智能识别入库...',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final imported = await widget.controller.importSmartFiles(
          loaded,
          onProgress: (done, total, label) {
            update(
              title: '正在智能导入档案...',
              done: done,
              total: total,
              label: label,
            );
          },
        );
        return (files: loaded, outcomes: imported);
      },
    );

    if (!mounted) return;
    if (res.files.isEmpty) {
      widget.onFeedback(emptyMessage);
      return;
    }
    await _showReport(reportTitle, res.outcomes);
  }

  /// 统一智能导入（选文件）：选完后立即弹出锁屏进度条读取文档并自动识别入库。
  Future<void> _handleSmartImport() async {
    final handles = await pickLocalFileHandles(
      allowedExtensions: const ['xlsx', 'zip'],
      dialogTitle: '智能导入档案（自动识别人员列表、个人详表、档案包与机构包，可多选）',
    );
    if (handles.isEmpty || !mounted) return;
    await _runImportPipelineWithProgress(
      initialTitle: '正在读取所选文档...',
      initialLabel: '准备读取 ${handles.length} 个文档...',
      initialTotal: handles.length,
      emptyMessage: '未读取到有效档案文档',
      reportTitle: '智能导入与建档结果',
      loadFiles: (onReadProgress) =>
          readPickedFileHandles(handles, onProgress: onReadProgress),
    );
  }

  /// 统一智能导入（选文件夹）：选完目录后立即弹出锁屏进度条，覆盖扫描子目录、读取文档与入库全过程。
  Future<void> _handleImportFolder() async {
    try {
      final dirPath = await pickLocalDirectoryPath(
        dialogTitle: '选择单位上报文件夹（自动递归识别导入列表、详表、档案包与机构包）',
      );
      if (dirPath == null || !mounted) return;
      await _runImportPipelineWithProgress(
        initialTitle: '正在扫描并读取文件夹...',
        initialLabel: '正在扫描目录及子文件夹中的档案文档...',
        initialTotal: 0,
        emptyMessage: '所选文件夹中未找到 .xlsx 或 .zip 档案文件',
        reportTitle: '文件夹智能导入结果',
        loadFiles: (onReadProgress) =>
            scanDirectoryArchiveFiles(dirPath, onProgress: onReadProgress),
      );
    } on UnsupportedError catch (err) {
      widget.onFeedback(err.message ?? '当前平台不支持直接选择文件夹');
    } catch (err) {
      widget.onFeedback('读取文件夹失败：$err');
    }
  }

  Future<void> _openOrgManageDialog() async {
    if (!kCanManageOrganization || !widget.controller.canManageOrganization) {
      return;
    }
    await showDialog<bool>(
      context: context,
      builder: (_) => OrgManageDialog(
        controller: widget.controller,
        onFeedback: widget.onFeedback,
      ),
    );
  }

  Future<void> _handleImportOrg() {
    return importOrgPackageWithModePrompt(
      context: context,
      controller: widget.controller,
      onFeedback: widget.onFeedback,
    );
  }

  Future<void> _handleExportCurrent(List<PersonRecord> visible) async {
    final p = _requireSingleSelected(visible);
    if (p == null) return;
    try {
      final bytes = await runWithTaskProgress(
        context: context,
        initialTitle: '正在导出个人档案包...',
        initialLabel: '正在打包 ${p.name} 的当前详表档案...',
        icon: Icons.file_download_outlined,
        hint: '请稍候，打包完成后将自动弹出保存窗口',
        task: (update) async {
          return widget.controller.exportCurrentPersonPackageBytes(p.number);
        },
      );
      final saved = await saveLocalFile(
        fileName: '${p.name}-当前档案.zip',
        bytes: bytes,
        allowedExtensions: const ['zip'],
        dialogTitle: '导出当前档案包',
      );
      if (saved != null) {
        widget.onFeedback('已导出 ${p.name} 的当前档案包');
      }
    } catch (err) {
      widget.onFeedback('导出失败：$err');
    }
  }

  Future<String?> _askPassword({
    required String title,
    required String hint,
    bool confirm = false,
  }) async {
    final pwd1 = TextEditingController();
    final pwd2 = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pwd1,
                obscureText: true,
                decoration: InputDecoration(labelText: hint),
              ),
              if (confirm) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: pwd2,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '再次输入备份密码'),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final p1 = pwd1.text;
              if (confirm && p1.length < 12) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('备份密码至少需要 12 个字符')),
                );
                return;
              }
              if (confirm && p1 != pwd2.text) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('两次输入的备份密码不一致')),
                );
                return;
              }
              Navigator.pop(ctx, p1);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    pwd1.dispose();
    pwd2.dispose();
    return result;
  }

  Future<void> _handleExportBackup() async {
    final password = await _askPassword(
      title: '导出加密整库备份（.lzdb）',
      hint: '设置备份密码（至少 12 个字符）',
      confirm: true,
    );
    if (password == null || !mounted) return;
    try {
      final bytes = await runWithTaskProgress(
        context: context,
        initialTitle: '正在导出加密整库备份...',
        initialLabel: '正在准备读取本地数据库快照...',
        initialTotal: 3,
        icon: Icons.lock_outline_rounded,
        hint: '请稍候，加密打包完成后将自动弹出保存窗口',
        task: (update) async {
          return widget.controller.exportEncryptedBackupBytes(
            password,
            onProgress: (done, total, label) =>
                update(done: done, total: total, label: label),
          );
        },
      );
      final saved = await saveLocalFile(
        fileName: '廉政档案整库备份.lzdb',
        bytes: bytes,
        allowedExtensions: const ['lzdb'],
        dialogTitle: '保存加密整库备份',
      );
      if (saved != null) {
        widget.onFeedback('加密整库备份（.lzdb）已保存');
      }
    } catch (err) {
      widget.onFeedback('导出备份失败：$err');
    }
  }

  Future<void> _handleImportBackup() async {
    final handle = await pickSingleLocalFileHandle(
      allowedExtensions: const ['lzdb'],
      dialogTitle: '选择加密整库备份（.lzdb）',
    );
    if (handle == null || !mounted) return;
    final password = await _askPassword(
      title: '导入加密整库备份（.lzdb）',
      hint: '请输入备份密码',
    );
    if (password == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认覆盖恢复数据库'),
        content: const Text(
          '将用所选加密备份覆盖当前全部人员档案、历史版本、组织机构和个人草稿。确定继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: NebulaColors.dangerRed,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认恢复'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await runWithTaskProgress<void>(
        context: context,
        initialTitle: '正在导入加密整库备份...',
        initialLabel: '正在读取备份文件：${handle.name}',
        initialTotal: 4,
        icon: Icons.restore_rounded,
        hint: '请稍候，整库解密与恢复完成前请勿关闭应用',
        task: (update) async {
          final bytes = await handle.readAsBytes();
          update(done: 1, total: 4, label: '已读取 ${handle.name}，准备解密...');
          await Future<void>.delayed(const Duration(milliseconds: 16));
          await widget.controller.importEncryptedBackupBytes(
            bytes,
            password,
            onProgress: (done, total, label) => update(
              done: done + 1,
              total: total + 1,
              label: label,
            ),
          );
          await widget.draftController.initialize();
        },
      );
      widget.onFeedback('整库备份已恢复并重建亲属关系索引');
    } catch (err) {
      widget.onFeedback('恢复备份失败：$err');
    }
  }

  Future<void> _handleMigrateLegacyDb() async {
    final handle = await pickSingleLocalFileHandle(
      allowedExtensions: const ['sqlite3', 'db', 'sqlite'],
      dialogTitle: '选择旧版复现版 archive.sqlite3',
    );
    if (handle == null) return;
    if (handle.path == null) {
      widget.onFeedback('当前平台无法直接读取 SQLite 文件路径，请改用 .lzdb 整库备份导入');
      return;
    }
    if (!mounted) return;
    try {
      final count = await runWithTaskProgress<int>(
        context: context,
        initialTitle: '正在迁移旧版数据库...',
        initialLabel: '准备读取 ${handle.name}...',
        initialTotal: 3,
        icon: Icons.drive_file_move_outlined,
        task: (update) async {
          final count = await widget.controller.migrateLegacySqliteFile(
            handle.path!,
            onProgress: (done, total, label) =>
                update(done: done, total: total, label: label),
          );
          await widget.draftController.initialize();
          return count;
        },
      );
      widget.onFeedback('已成功迁移旧版数据库，共导入 $count 名人员并重建索引');
    } catch (err) {
      widget.onFeedback('迁移失败：$err');
    }
  }

  Future<void> _handleOpenEventLogs() async {
    final logs = await widget.controller.listEventLogs();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => EventLogDialog(logs: logs),
    );
  }

  Future<void> _handleLoadDemoData() async {
    final hasExisting = widget.controller.stats.totalCount > 0;
    if (hasExisting) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('载入演示样本（纯虚构数据）'),
          content: Text(
            _canViewKinshipStar
                ? '载入 48 名虚构演示人员、38 个组织机构节点及多层跨据点亲属星图，将覆盖当前本地库内容。建议先导出 .lzdb 备份后再操作。确定继续？'
                : '载入 48 名虚构演示人员及 38 个组织机构节点，将覆盖当前本地库内容。建议先导出 .lzdb 备份后再操作。确定继续？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认载入演示样本'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    try {
      final count = await runWithTaskProgress<int>(
        context: context,
        initialTitle: '正在载入演示样本...',
        initialLabel: '正在生成虚构人员档案与亲属关系索引...',
        icon: Icons.hub_outlined,
        task: (update) async {
          final count = await widget.controller.loadDemoSampleData();
          update(label: '正在刷新个人填报草稿...');
          await widget.draftController.initialize();
          return count;
        },
      );
      widget.onFeedback(
        _canViewKinshipStar
            ? '已载入 $count 名纯虚构演示档案（点击任意人员「星图」即可体验亲属星图）'
            : '已载入 $count 名纯虚构演示档案',
      );
    } catch (err) {
      widget.onFeedback('载入演示样本失败：$err');
    }
  }

  Widget _buildEmptyState() {
    final isEmptyDb = widget.controller.stats.totalCount == 0;
    if (!isEmptyDb) {
      return const Center(
        child: Text(
          '当前筛选条件下暂无档案记录',
          style: TextStyle(color: NebulaColors.textMuted),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: NebulaColors.selectedTint,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.folder_open_rounded,
                size: 28,
                color: NebulaColors.cobalt,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '当前本地档案库为空',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _canViewKinshipStar
                  ? '支持一键智能导入人员列表、个人详表、1.1.0 档案包及组织机构包（可多选或整目录导入），也可载入虚构演示样本体验亲属星图'
                  : '支持一键智能导入人员列表、个人详表、1.1.0 档案包及组织机构包（可多选或整目录导入），也可载入虚构演示样本体验功能',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: NebulaColors.textMuted),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _buildSmartImportButton(label: '智能导入 ▾'),
                NebulaOutlineButton(
                  label: _canViewKinshipStar ? '载入演示样本（含亲属星图）' : '载入演示样本',
                  icon: Icons.dataset_outlined,
                  compact: true,
                  onPressed: _handleLoadDemoData,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final visible = ctrl.filteredPeople;
        final paged = ctrl.pagedPeople;
        final startIndex = ctrl.pageStartIndex;
        final stats = ctrl.stats;

        if (ctrl.loading) {
          return const Center(child: CircularProgressIndicator());
        }

        // 手机端：整体使用 CustomScrollView，汇总条与筛选栏随列表自然滚出，释放全屏阅读空间
        if (widget.tier == LayoutTier.mobile) {
          return _buildMobileScrollBody(visible, paged, startIndex, stats);
        }

        // 平板端（600–1279，含平板横屏）：单行紧凑统计条 + 单行工具筛选栏 + 2~3列网格卡片 + 底部分页条
        if (widget.tier == LayoutTier.tablet) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatCardsRow(
                stats: stats,
                activeFilter: ctrl.statusFilter,
                onSelectFilter: ctrl.setStatusFilter,
                strip: true,
              ),
              const SizedBox(height: 8),
              _buildTabletToolbarRow(visible),
              const SizedBox(height: 8),
              Expanded(child: _buildTabletGrid(paged, startIndex)),
              if (visible.isNotEmpty) ...[
                const SizedBox(height: 6),
                _buildPaginationBar(totalCount: visible.length, compact: true),
              ],
            ],
          );
        }

        // 宽屏桌面端（≥ 1280）：可折叠侧栏 + 紧致顶部指标 + 单行工具栏 + 防挤压最小宽表格
        final desktopMain = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: _sidebarCollapsed ? '展开组织机构' : '收起组织机构',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                  icon: Icon(
                    _sidebarCollapsed
                        ? Icons.menu_open_rounded
                        : Icons.view_sidebar_outlined,
                    size: 20,
                    color: NebulaColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 4),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '单位档案库',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: NebulaColors.textPrimary,
                      ),
                    ),
                    Text(
                      '规则 ${ctrl.rules.version} · ${ctrl.rules.totalRequiredCount} 项必填',
                      style: const TextStyle(
                        fontSize: 11,
                        color: NebulaColors.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: StatCardsRow(
                    stats: stats,
                    activeFilter: ctrl.statusFilter,
                    onSelectFilter: ctrl.setStatusFilter,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: NebulaCard(
                borderRadius: 16,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildDesktopToolbar(visible),
                    const SizedBox(height: 8),
                    _buildDesktopSearchRow(),
                    const SizedBox(height: 8),
                    Expanded(child: _buildDesktopTable(paged, startIndex)),
                    const SizedBox(height: 6),
                    if (visible.isNotEmpty) ...[
                      _buildPaginationBar(totalCount: visible.length),
                      const SizedBox(height: 4),
                    ],
                    _buildFooterStatus(visible),
                  ],
                ),
              ),
            ),
          ],
        );

        return LayoutBuilder(
          builder: (context, constraints) {
            final maxSidebarWidth = (constraints.maxWidth * 0.45).clamp(
              260.0,
              520.0,
            );
            final effectiveSidebarWidth = _sidebarWidth.clamp(
              190.0,
              maxSidebarWidth,
            );
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_sidebarCollapsed) ...[
                  SizedBox(
                    width: effectiveSidebarWidth,
                    child: OrgTreePanel(
                      controller: ctrl,
                      onImportOrg: _handleImportOrg,
                      onManageOrg: _openOrgManageDialog,
                    ),
                  ),
                  Tooltip(
                    message: '左右拖动调整组织机构宽度，双击恢复默认',
                    waitDuration: const Duration(milliseconds: 500),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                        key: const Key('org_sidebar_resize_handle'),
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragStart: (_) =>
                            setState(() => _resizingSidebar = true),
                        onHorizontalDragUpdate: (details) {
                          setState(() {
                            _sidebarWidth = (_sidebarWidth + details.delta.dx)
                                .clamp(190.0, maxSidebarWidth);
                          });
                        },
                        onHorizontalDragEnd: (_) =>
                            setState(() => _resizingSidebar = false),
                        onHorizontalDragCancel: () =>
                            setState(() => _resizingSidebar = false),
                        onDoubleTap: () =>
                            setState(() => _sidebarWidth = 232.0),
                        child: SizedBox(
                          width: 12,
                          child: Center(
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              width: _resizingSidebar ? 4 : 3,
                              height: _resizingSidebar ? 64 : 40,
                              decoration: BoxDecoration(
                                color: _resizingSidebar
                                    ? NebulaColors.cobalt
                                    : NebulaColors.subtleBorder,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                Expanded(child: desktopMain),
              ],
            );
          },
        );
      },
    );
  }

  /// 统一构建“导入 / 导出 / 规则 / 备份”操作菜单项，供三端复用。
  List<PopupMenuEntry<String>> _buildDataMenuEntries({
    bool includeDirectImports = false,
  }) {
    return [
      if (includeDirectImports) ...[
        const PopupMenuItem(
          value: 'smart_import',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.auto_awesome_outlined, size: 18),
            title: Text('智能导入（列表 / 详表 / 档案包 / 机构包）'),
          ),
        ),
        const PopupMenuItem(
          value: 'import_folder',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.folder_copy_outlined, size: 18),
            title: Text('导入文件夹（整批递归智能识别）'),
          ),
        ),
        if (widget.controller.unassignedCount > 0 &&
            widget.controller.orgRoot != null)
          PopupMenuItem(
            value: 'unassigned_resolve',
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.alt_route_rounded, size: 18),
              title: Text(
                '集中归属未关联人员 (${widget.controller.unassignedCount})',
              ),
            ),
          ),
        const PopupMenuDivider(),
      ],
      if (_canConfigRules)
        const PopupMenuItem(
          value: 'rules',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.checklist_rounded, size: 18),
            title: Text('必填项设置（进度口径）'),
          ),
        ),
      const PopupMenuItem(
        value: 'import_config',
        child: ListTile(
          dense: true,
          leading: Icon(Icons.sync_rounded, size: 18),
          title: Text('导入配置包（同步规则/机构）'),
        ),
      ),
      const PopupMenuDivider(),
      const PopupMenuItem(
        value: 'export_current',
        child: ListTile(
          dense: true,
          leading: Icon(Icons.file_download_outlined, size: 18),
          title: Text('导出当前档案（.zip）'),
        ),
      ),
      const PopupMenuItem(
        value: 'export_db',
        child: ListTile(
          dense: true,
          leading: Icon(Icons.lock_outline_rounded, size: 18),
          title: Text('导出加密整库备份（.lzdb）'),
        ),
      ),
      const PopupMenuItem(
        value: 'import_db',
        child: ListTile(
          dense: true,
          leading: Icon(Icons.restore_rounded, size: 18),
          title: Text('导入加密整库备份（.lzdb）'),
        ),
      ),
      if (isNativeSqlitePlatform)
        const PopupMenuItem(
          value: 'migrate_legacy',
          child: ListTile(
            dense: true,
            leading: Icon(Icons.drive_file_move_outlined, size: 18),
            title: Text('迁移旧版 SQLite（archive.sqlite3）'),
          ),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem(
        value: 'event_logs',
        child: ListTile(
          dense: true,
          leading: Icon(Icons.receipt_long_outlined, size: 18),
          title: Text('查看操作留痕日志'),
        ),
      ),
      PopupMenuItem(
        value: 'load_demo',
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.dataset_outlined, size: 18),
          title: Text(_canViewKinshipStar ? '载入演示样本（48人+亲属星图）' : '载入演示样本（48人）'),
        ),
      ),
    ];
  }

  void _handleDataMenuAction(String value, List<PersonRecord> visible) {
    switch (value) {
      case 'smart_import':
        _handleSmartImport();
      case 'import_folder':
        _handleImportFolder();
      case 'rules':
        _openRulesDialog();
      case 'import_config':
        _openImportConfigBundleDialog();
      case 'export_db':
        _handleExportBackup();
      case 'import_db':
        _handleImportBackup();
      case 'migrate_legacy':
        _handleMigrateLegacyDb();
      case 'event_logs':
        _handleOpenEventLogs();
      case 'load_demo':
        _handleLoadDemoData();
      case 'export_current':
        _handleExportCurrent(visible);
      case 'unassigned_resolve':
        _openGroupedUnassignedResolveDialog();
    }
  }

  /// 唯一智能导入入口：点击即可选择「文件（多选）」或「文件夹（整批递归）」，自动识别全部档案格式。
  Widget _buildSmartImportButton({String label = '智能导入 ▾'}) {
    return PopupMenuButton<String>(
      tooltip: '自动识别人员列表、个人详表（.xlsx）、1.1.0 档案包与机构包（.zip），支持选文件或选文件夹',
      onSelected: (mode) {
        if (mode == 'files') {
          _handleSmartImport();
        } else if (mode == 'folder') {
          _handleImportFolder();
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: 'files',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.insert_drive_file_outlined,
              size: 19,
              color: NebulaColors.cobalt,
            ),
            title: Text(
              '选择文件（支持多选）',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
            subtitle: Text(
              '人员列表、个人详表（.xlsx）、档案包或机构包（.zip）',
              style: TextStyle(fontSize: 11.5),
            ),
          ),
        ),
        PopupMenuItem(
          value: 'folder',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.folder_copy_outlined,
              size: 19,
              color: NebulaColors.cobalt,
            ),
            title: Text(
              '选择文件夹（递归导入）',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
            subtitle: Text(
              '自动扫描所选目录及子文件夹内全部 .xlsx / .zip',
              style: TextStyle(fontSize: 11.5),
            ),
          ),
        ),
      ],
      child: IgnorePointer(
        child: NebulaGradientButton(
          label: label,
          icon: Icons.add_rounded,
          compact: true,
          onPressed: () {},
        ),
      ),
    );
  }

  Widget _buildDesktopToolbar(List<PersonRecord> visible) {
    final ctrl = widget.controller;
    // 单行横向可滚容器：确保工具栏永不折成两行挤压下方列表
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildSmartImportButton(),
          const SizedBox(width: 7),
          PopupMenuButton<String>(
            tooltip: '导出、备份与规则管理',
            onSelected: (v) => _handleDataMenuAction(v, visible),
            itemBuilder: (_) => _buildDataMenuEntries(),
            child: IgnorePointer(
              child: NebulaOutlineButton(
                label: '导出与备份 ▾',
                compact: true,
                onPressed: () {},
              ),
            ),
          ),
          Container(
            width: 1,
            height: 22,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            color: NebulaColors.divider,
          ),
          NebulaOutlineButton(
            label: '历史',
            icon: Icons.history_rounded,
            compact: true,
            onPressed: () {
              final p = _requireSingleSelected(visible);
              if (p != null) _openHistory(p);
            },
          ),
          const SizedBox(width: 7),
          NebulaOutlineButton(
            label: '调整归属',
            icon: Icons.account_tree_outlined,
            compact: true,
            onPressed: _openAssignDialog,
          ),
          const SizedBox(width: 7),
          NebulaOutlineButton(
            label: ctrl.selectedNumbers.isEmpty
                ? '批量删除'
                : '删除 (${ctrl.selectedNumbers.length})',
            icon: Icons.delete_outline_rounded,
            danger: true,
            compact: true,
            onPressed: _confirmBatchDelete,
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopSearchRow() {
    final ctrl = widget.controller;
    final units = ctrl.availableUnits;
    final unassignedCount = ctrl.unassignedCount;
    return Row(
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 190, maxWidth: 270),
            child: NebulaGlowField(
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: '搜索姓名、身份证号或单位...',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: NebulaColors.textMuted,
                  ),
                  suffixIcon: ctrl.searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 16),
                          onPressed: () {
                            _searchCtrl.clear();
                            ctrl.setSearchQuery('');
                          },
                        )
                      : null,
                ),
                onChanged: ctrl.setSearchQuery,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 158,
          child: DropdownButtonFormField<String>(
            initialValue: units.contains(ctrl.unitFilter) ? ctrl.unitFilter : '',
            isExpanded: true,
            decoration: const InputDecoration(isDense: true),
            items: [
              const DropdownMenuItem(value: '', child: Text('全部单位')),
              for (final u in units)
                DropdownMenuItem(
                  value: u,
                  child: Text(u, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => ctrl.setUnitFilter(v ?? ''),
          ),
        ),
        const SizedBox(width: 8),
        FilterChip(
          label: const Text('本年度未更新'),
          selected: ctrl.statusFilter == ArchiveFilterFlag.notUpdatedThisYear,
          onSelected: (selected) => ctrl.setStatusFilter(
            selected
                ? ArchiveFilterFlag.notUpdatedThisYear
                : ArchiveFilterFlag.all,
          ),
        ),
        const SizedBox(width: 6),
        FilterChip(
          label: const Text('名单未登记'),
          selected: ctrl.statusFilter == ArchiveFilterFlag.unregisteredRoster,
          onSelected: (selected) => ctrl.setStatusFilter(
            selected
                ? ArchiveFilterFlag.unregisteredRoster
                : ArchiveFilterFlag.all,
          ),
        ),
        const SizedBox(width: 6),
        FilterChip(
          label: Text(unassignedCount > 0 ? '未归属 ($unassignedCount)' : '未归属'),
          selected: ctrl.statusFilter == ArchiveFilterFlag.unassigned,
          onSelected: (selected) => ctrl.setStatusFilter(
            selected ? ArchiveFilterFlag.unassigned : ArchiveFilterFlag.all,
          ),
        ),
        if (unassignedCount > 0 && ctrl.orgRoot != null) ...[
          const SizedBox(width: 6),
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: _openGroupedUnassignedResolveDialog,
            icon: const Icon(Icons.alt_route_rounded, size: 15),
            label: const Text('集中归属', style: TextStyle(fontSize: 12.5)),
          ),
        ],
        const Spacer(),
        if (ctrl.selectedNumbers.isNotEmpty)
          TextButton(
            onPressed: ctrl.clearSelection,
            child: Text('清除已选 (${ctrl.selectedNumbers.length})'),
          ),
      ],
    );
  }

  Widget _buildDesktopTable(List<PersonRecord> paged, int startIndex) {
    final ctrl = widget.controller;
    final allSelected =
        paged.isNotEmpty && paged.every((p) => ctrl.selectedNumbers.contains(p.number));
    final actionWidth = _canEdit ? 148.0 : 92.0;
    // 最小安全总宽：包含 44px 序号列，保证 1280px 桌面端无需横向滚动即可一屏完整展示操作列
    final minTableWidth = 34 + 44 + 106 + 186 + 180 + 74 + 100 + 102 + actionWidth + 20;

    return LayoutBuilder(
      builder: (context, constraints) {
        final tableWidth = constraints.maxWidth > minTableWidth
            ? constraints.maxWidth
            : minTableWidth;

        return Scrollbar(
          controller: _tableHorizontalCtrl,
          thumbVisibility: tableWidth > constraints.maxWidth,
          child: SingleChildScrollView(
            controller: _tableHorizontalCtrl,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              height: constraints.maxHeight,
              child: Column(
                children: [
                  // 表头
                  Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: NebulaColors.panelTint,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: NebulaColors.divider),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 34,
                          child: Checkbox(
                            value: allSelected,
                            onChanged: (_) => ctrl.selectAllOnCurrentPage(),
                          ),
                        ),
                        const SizedBox(width: 44, child: _TableHead('序号')),
                        const SizedBox(width: 106, child: _TableHead('姓名')),
                        const SizedBox(width: 186, child: _TableHead('身份证号码')),
                        const Expanded(child: _TableHead('单位 / 部门 · 职务')),
                        const SizedBox(width: 74, child: _TableHead('职级')),
                        const SizedBox(width: 100, child: _TableHead('填报进度')),
                        const SizedBox(width: 102, child: _TableHead('最近提交')),
                        SizedBox(
                          width: actionWidth,
                          child: const _TableHead('操作'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 5),
                  Expanded(
                    child: paged.isEmpty
                        ? _buildEmptyState()
                        : ListView.builder(
                            itemCount: paged.length,
                            // 定高虚拟滚动：流畅 60fps
                            itemExtent: 56,
                            itemBuilder: (context, index) {
                              final person = paged[index];
                              final rowNo = startIndex + index + 1;
                              final selected = ctrl.selectedNumbers.contains(person.number);
                              final updatedThisYear = ctrl.isUpdatedThisYear(person.number);
                              final orgLine = [person.unit, person.department]
                                  .where((s) => s.trim().isNotEmpty)
                                  .join(' · ');
                              return Container(
                                margin: const EdgeInsets.only(bottom: 2),
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? NebulaColors.selectedTint.withValues(alpha: 0.65)
                                      : (index.isOdd
                                            ? const Color(0xFFFAFBFD)
                                            : Colors.white),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border(
                                    bottom: BorderSide(
                                      color: NebulaColors.divider.withValues(alpha: 0.7),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 34,
                                      child: Checkbox(
                                        value: selected,
                                        onChanged: (_) =>
                                            ctrl.toggleSelection(person.number),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 44,
                                      child: Text(
                                        '$rowNo',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: NebulaColors.textMuted,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 106,
                                      child: Row(
                                        children: [
                                          SurnameAvatar(name: person.name, size: 30),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              person.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(
                                      width: 186,
                                      child: Padding(
                                        padding: const EdgeInsets.only(right: 6),
                                        child: MaskedValueText(
                                          rawValue: person.number,
                                          maskedValue: maskIdCard(person.number),
                                          iconSize: 15,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontFeatures: [FontFeature.tabularFigures()],
                                            color: NebulaColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.only(right: 10),
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              orgLine.isEmpty ? '—' : orgLine,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w500,
                                                color: NebulaColors.textPrimary,
                                              ),
                                            ),
                                            if (person.job.trim().isNotEmpty)
                                              Text(
                                                person.job,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: NebulaColors.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 74,
                                      child: Text(
                                        person.rank,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: NebulaColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 100,
                                      child: ArchiveProgressBar(
                                        percentage: person.progress,
                                        isArchived: person.isArchived,
                                      ),
                                    ),
                                    SizedBox(
                                      width: 102,
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            formatLocalDate(
                                              person.lastSubmissionUtcMs ??
                                                  person.lastUpdatedUtcMs,
                                            ),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: NebulaColors.textSecondary,
                                            ),
                                          ),
                                          if (!updatedThisYear)
                                            const Text(
                                              '本年度未更新',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color: NebulaColors.warningAmber,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(
                                      width: actionWidth,
                                      child: Row(
                                        children: [
                                          _MiniActionButton(
                                            label: '查看',
                                            onTap: () => _openDetail(person),
                                          ),
                                          if (_canEdit) ...[
                                            const SizedBox(width: 6),
                                            _MiniActionButton(
                                              label: '编辑',
                                              accent: true,
                                              onTap: () =>
                                                  _openDetail(person, edit: true),
                                            ),
                                          ],
                                          if (_canViewKinshipStar) ...[
                                            const SizedBox(width: 4),
                                            IconButton(
                                              tooltip: '追查亲属星图',
                                              iconSize: 17,
                                              visualDensity: VisualDensity.compact,
                                              color: NebulaColors.cobalt,
                                              onPressed: () => _openKinship(person),
                                              icon: const Icon(Icons.hub_outlined),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 统一紧凑分页条：支持切换每页条数与首页/上页/下页/末页翻页，自适应桌面/平板/手机端。
  Widget _buildPaginationBar({
    required int totalCount,
    bool compact = false,
  }) {
    final ctrl = widget.controller;
    final page = ctrl.currentPage;
    final totalPages = ctrl.totalPages;
    final sizeOptions = kArchivePageSizeOptions.contains(ctrl.pageSize)
        ? kArchivePageSizeOptions
        : ([...kArchivePageSizeOptions, ctrl.pageSize]..sort());

    final perPageSelector = Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: NebulaColors.subtleBorder),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: ctrl.pageSize,
          isDense: true,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: NebulaColors.textPrimary,
          ),
          items: [
            for (final s in sizeOptions)
              DropdownMenuItem(value: s, child: Text('$s 条/页')),
          ],
          onChanged: (v) {
            if (v != null) ctrl.setPageSize(v);
          },
        ),
      ),
    );

    final navControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact)
          IconButton(
            tooltip: '首页',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: page > 1 ? () => ctrl.setPage(1) : null,
            icon: const Icon(Icons.first_page_rounded),
          ),
        IconButton(
          tooltip: '上一页',
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          onPressed: page > 1 ? () => ctrl.setPage(page - 1) : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: NebulaColors.panelTint,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            '$page / $totalPages',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: NebulaColors.textPrimary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          tooltip: '下一页',
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          onPressed: page < totalPages ? () => ctrl.setPage(page + 1) : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        if (!compact)
          IconButton(
            tooltip: '末页',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: page < totalPages ? () => ctrl.setPage(totalPages) : null,
            icon: const Icon(Icons.last_page_rounded),
          ),
      ],
    );

    return Row(
      children: [
        Expanded(
          child: Text(
            compact ? '共 $totalCount 条' : '共 $totalCount 条 · 当前第 $page / $totalPages 页',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: NebulaColors.textSecondary),
          ),
        ),
        perPageSelector,
        const SizedBox(width: 4),
        navControls,
      ],
    );
  }

  Widget _buildFooterStatus(List<PersonRecord> visible) {
    final ctrl = widget.controller;
    return Row(
      children: [
        Expanded(
          child: Text(
            '当前显示 ${visible.length} 人 · 已勾选 ${ctrl.selectedNumbers.length} 人 · 统计基准：${ctrl.currentYear} 自然年（1月1日–12月31日）',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: NebulaColors.textMuted),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          _canEdit ? '管理模式：支持单位端详表编辑与规则配置' : '用户只读模式：单位档案库仅开放查看',
          style: const TextStyle(fontSize: 12, color: NebulaColors.textSecondary),
        ),
      ],
    );
  }

  /// 平板端单行工具筛选条：搜索 + 单位下拉 + 未更新/未归属筛选 + 全功能导入/规则菜单，绝不折两行挤压列表。
  Widget _buildTabletToolbarRow(List<PersonRecord> visible) {
    final ctrl = widget.controller;
    final units = ctrl.availableUnits;
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: NebulaGlowField(
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: '搜索姓名、证件号或单位...',
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                suffixIcon: ctrl.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          ctrl.setSearchQuery('');
                        },
                      )
                    : null,
              ),
              onChanged: ctrl.setSearchQuery,
            ),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 116,
          child: DropdownButtonFormField<String>(
            initialValue: units.contains(ctrl.unitFilter) ? ctrl.unitFilter : '',
            isExpanded: true,
            decoration: const InputDecoration(isDense: true),
            items: [
              const DropdownMenuItem(value: '', child: Text('全部单位')),
              for (final u in units)
                DropdownMenuItem(
                  value: u,
                  child: Text(u, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => ctrl.setUnitFilter(v ?? ''),
          ),
        ),
        const SizedBox(width: 6),
        FilterChip(
          visualDensity: VisualDensity.compact,
          label: const Text('本年度未更新', style: TextStyle(fontSize: 12)),
          selected: ctrl.statusFilter == ArchiveFilterFlag.notUpdatedThisYear,
          onSelected: (selected) => ctrl.setStatusFilter(
            selected
                ? ArchiveFilterFlag.notUpdatedThisYear
                : ArchiveFilterFlag.all,
          ),
        ),
        const SizedBox(width: 6),
        FilterChip(
          visualDensity: VisualDensity.compact,
          label: Text(
            ctrl.unassignedCount > 0 ? '未归属 (${ctrl.unassignedCount})' : '未归属',
            style: const TextStyle(fontSize: 12),
          ),
          selected: ctrl.statusFilter == ArchiveFilterFlag.unassigned,
          onSelected: (selected) => ctrl.setStatusFilter(
            selected ? ArchiveFilterFlag.unassigned : ArchiveFilterFlag.all,
          ),
        ),
        if (ctrl.unassignedCount > 0 && ctrl.orgRoot != null) ...[
          const SizedBox(width: 4),
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            onPressed: _openGroupedUnassignedResolveDialog,
            icon: const Icon(Icons.alt_route_rounded, size: 15),
            label: const Text('集中归属', style: TextStyle(fontSize: 12)),
          ),
        ],
        const SizedBox(width: 6),
        PopupMenuButton<String>(
          tooltip: '导入、导出与备份管理',
          onSelected: (v) => _handleDataMenuAction(v, visible),
          itemBuilder: (_) => _buildDataMenuEntries(includeDirectImports: true),
          child: IgnorePointer(
            child: NebulaGradientButton(
              label: '导入/更多 ▾',
              icon: Icons.add_rounded,
              compact: true,
              onPressed: () {},
            ),
          ),
        ),
      ],
    );
  }

  /// 平板端（600–1279，含横竖屏）：触控友好的 2–3 列高信息密度卡片网格
  Widget _buildTabletGrid(List<PersonRecord> paged, int startIndex) {
    final ctrl = widget.controller;
    if (paged.isEmpty) {
      return _buildEmptyState();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 860 ? 3 : 2;
        return GridView.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 146,
          ),
          itemCount: paged.length,
          itemBuilder: (_, index) {
            final person = paged[index];
            final rowNo = startIndex + index + 1;
            final updated = ctrl.isUpdatedThisYear(person.number);
            final orgJob = [person.unit, person.department, person.job]
                .where((s) => s.trim().isNotEmpty)
                .join(' · ');
            return NebulaCard(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 9),
              onTap: () => _openDetail(person),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SurnameAvatar(name: person.name, size: 34),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(right: 5),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: NebulaColors.panelTint,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    '#$rowNo',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: NebulaColors.textMuted,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    person.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14.5,
                                    ),
                                  ),
                                ),
                                if (person.rank.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    person.rank,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: NebulaColors.cobalt,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            Text(
                              orgJob.isEmpty ? '未关联机构' : orgJob,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: NebulaColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Tooltip(
                        message: updated ? '${ctrl.currentYear}年度已更新' : '本年度未更新',
                        child: Icon(
                          updated
                              ? Icons.check_circle_outline_rounded
                              : Icons.schedule_rounded,
                          size: 16,
                          color: updated
                              ? NebulaColors.successTeal
                              : NebulaColors.warningAmber,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  ArchiveProgressBar(
                    percentage: person.progress,
                    isArchived: person.isArchived,
                    compact: true,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _MiniActionButton(
                        label: '查看',
                        onTap: () => _openDetail(person),
                      ),
                      if (_canEdit) ...[
                        const SizedBox(width: 5),
                        _MiniActionButton(
                          label: '编辑',
                          accent: true,
                          onTap: () => _openDetail(person, edit: true),
                        ),
                      ],
                      const Spacer(),
                      IconButton(
                        tooltip: '历史版本',
                        onPressed: () => _openHistory(person),
                        icon: const Icon(Icons.history_rounded, size: 16),
                        visualDensity: VisualDensity.compact,
                        color: NebulaColors.textSecondary,
                      ),
                      if (_canViewKinshipStar)
                        TextButton.icon(
                          onPressed: () => _openKinship(person),
                          icon: const Icon(Icons.hub_outlined, size: 15),
                          label: const Text('星图', style: TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// 手机端：CustomScrollView 联动滚动（单行 4 格统计条 + 搜索/单位筛选随上滑自然收起，全屏浏览档案卡片）
  Widget _buildMobileScrollBody(
    List<PersonRecord> visible,
    List<PersonRecord> paged,
    int startIndex,
    ArchiveStats stats,
  ) {
    final ctrl = widget.controller;
    final units = ctrl.availableUnits;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatCardsRow(
                stats: stats,
                activeFilter: ctrl.statusFilter,
                onSelectFilter: ctrl.setStatusFilter,
                strip: true,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: NebulaGlowField(
                      child: TextField(
                        controller: _searchCtrl,
                        decoration: InputDecoration(
                          hintText: '搜索姓名、证件号或单位',
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          suffixIcon: ctrl.searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 16),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    ctrl.setSearchQuery('');
                                  },
                                )
                              : null,
                        ),
                        onChanged: ctrl.setSearchQuery,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    tooltip: '导入、导出与更多操作',
                    onSelected: (v) => _handleDataMenuAction(v, visible),
                    itemBuilder: (_) =>
                        _buildDataMenuEntries(includeDirectImports: true),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: NebulaColors.subtleBorder),
                      ),
                      child: const Icon(
                        Icons.more_horiz_rounded,
                        color: NebulaColors.textPrimary,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          ctrl.unassignedCount > 0
                              ? '未归属 (${ctrl.unassignedCount})'
                              : '未归属',
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: ctrl.statusFilter == ArchiveFilterFlag.unassigned,
                        onSelected: (selected) => ctrl.setStatusFilter(
                          selected
                              ? ArchiveFilterFlag.unassigned
                              : ArchiveFilterFlag.all,
                        ),
                      ),
                    ),
                    if (ctrl.unassignedCount > 0 && ctrl.orgRoot != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(
                            Icons.alt_route_rounded,
                            size: 14,
                            color: NebulaColors.cobalt,
                          ),
                          label: const Text(
                            '集中归属',
                            style: TextStyle(
                              fontSize: 12,
                              color: NebulaColors.cobalt,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: _openGroupedUnassignedResolveDialog,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('全部单位', style: TextStyle(fontSize: 12)),
                        selected: ctrl.unitFilter.isEmpty,
                        onSelected: (_) => ctrl.setUnitFilter(''),
                      ),
                    ),
                    for (final unit in units)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(unit, style: const TextStyle(fontSize: 12)),
                          selected: ctrl.unitFilter == unit,
                          onSelected: (_) => ctrl.setUnitFilter(
                            ctrl.unitFilter == unit ? '' : unit,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        if (paged.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _buildEmptyState(),
          )
        else
          SliverList.separated(
            itemCount: paged.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final person = paged[index];
              final rowNo = startIndex + index + 1;
              final updated = ctrl.isUpdatedThisYear(person.number);
              return NebulaCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                onTap: () => _openDetail(person),
                child: Row(
                  children: [
                    SurnameAvatar(name: person.name, size: 40),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '$rowNo.',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: NebulaColors.textMuted,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                person.name,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                person.rank,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: NebulaColors.cobalt,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${person.unit} · ${person.department} · ${person.job}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: NebulaColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Text(
                                updated ? '${ctrl.currentYear}年度已更新' : '本年度未更新',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: updated
                                      ? NebulaColors.successTeal
                                      : NebulaColors.warningAmber,
                                ),
                              ),
                              if (_canViewKinshipStar) ...[
                                const SizedBox(width: 10),
                                GestureDetector(
                                  onTap: () => _openKinship(person),
                                  child: const Text(
                                    '亲属星图 ›',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: NebulaColors.cobalt,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                              if (_canEdit) ...[
                                const SizedBox(width: 10),
                                GestureDetector(
                                  onTap: () => _openDetail(person, edit: true),
                                  child: const Text(
                                    '编辑 ›',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: NebulaColors.cobalt,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ProgressRing(
                      percentage: person.isArchived ? person.progress : 0,
                      size: 44,
                      strokeWidth: 4.2,
                    ),
                  ],
                ),
              );
            },
          ),
        if (visible.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: _buildPaginationBar(totalCount: visible.length, compact: true),
            ),
          ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 6)),
      ],
    );
  }
}

class _TableHead extends StatelessWidget {
  const _TableHead(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: NebulaColors.textSecondary,
      ),
    );
  }
}

class _MiniActionButton extends StatelessWidget {
  const _MiniActionButton({
    required this.label,
    required this.onTap,
    this.accent = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: accent ? NebulaColors.selectedTint : const Color(0xFFF3F6FB),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(7),
        side: BorderSide(
          color: accent
              ? NebulaColors.cobalt.withValues(alpha: 0.35)
              : NebulaColors.subtleBorder,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: accent ? NebulaColors.cobalt : NebulaColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
