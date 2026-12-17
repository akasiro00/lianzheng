import 'package:flutter/material.dart';

import '../config/edition.dart';
import '../data/local_file_io.dart';
import '../state/archive_controller.dart';
import '../state/draft_controller.dart';
import '../theme/nebula_theme.dart';
import '../widgets/app_header.dart';
import '../widgets/glass_panel.dart';
import '../widgets/org_manage_dialog.dart';
import '../widgets/org_tree_panel.dart';
import '../widgets/settings_dialog.dart';
import '../widgets/task_progress_dialog.dart';
import 'person_form_view.dart';
import 'unit_archive_view.dart';

/// 三端自适应主框架：
/// - 宽屏桌面端（≥ 1280）：悬浮毛玻璃顶栏 + 可折叠常驻侧栏
/// - 平板端（600–1279，含平板横竖屏）：精简顶栏 + 左侧抽屉，释放全宽展示空间
/// - 手机端（< 600）：精简顶栏 + 底部悬浮毛玻璃三 Tab（个人填报 / 单位汇聚 / 组织架构）
class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({
    super.key,
    required this.archiveController,
    required this.draftController,
    this.initialTab = WorkspaceTab.unit,
  });

  final ArchiveController archiveController;
  final DraftController draftController;
  final WorkspaceTab initialTab;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late WorkspaceTab _activeTab;
  int _mobileNavIndex = 1; // 0: 个人填报, 1: 单位汇聚, 2: 组织架构

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _mobileNavIndex = widget.initialTab == WorkspaceTab.person ? 0 : 1;
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handlePersonExport() async {
    try {
      final result = await runWithTaskProgress(
        context: context,
        initialTitle: '正在导出个人档案提交包...',
        initialLabel: '正在校验必填项并加密打包个人档案...',
        icon: Icons.file_download_outlined,
        hint: '请稍候，加密打包完成后将自动弹出保存窗口',
        task: (update) async {
          update(label: '正在校验并加密个人档案提交包...');
          return widget.draftController.exportDraftPackageBytes();
        },
      );
      final saved = await saveLocalFile(
        fileName: result.suggestedFileName,
        bytes: result.bytes,
        allowedExtensions: const ['zip'],
        dialogTitle: '导出个人档案提交包',
      );
      if (saved != null) {
        _showSnack(
          '提交包已加密导出（${result.suggestedFileName} · 完成度 ${widget.draftController.progress.percentage}%）',
        );
      }
    } on FormatException catch (err) {
      _showSnack('无法导出：${err.message}');
    } catch (err) {
      _showSnack('导出失败：$err');
    }
  }

  Future<void> _handlePersonSyncToUnit() async {
    try {
      final outcome = await runWithTaskProgress(
        context: context,
        initialTitle: '正在同步至单位汇聚端...',
        initialLabel: '正在核验个人档案并写入单位档案库...',
        icon: Icons.sync_rounded,
        task: (update) async {
          update(label: '正在核验身份信息与必填项...');
          final built = await widget.draftController.buildValidatedDraftRecord();
          update(label: '正在将「${built.name}」的档案同步至单位汇聚端...');
          return widget.archiveController.syncPersonDraftRecord(built.record);
        },
      );
      if (outcome.success) {
        _showSnack(
          '已同步至单位汇聚端（${outcome.message} · 完成度 ${widget.draftController.progress.percentage}%）',
        );
      } else {
        _showSnack('同步未完成：${outcome.message}');
      }
    } on FormatException catch (err) {
      _showSnack('无法同步：${err.message}');
    } catch (err) {
      _showSnack('同步失败：$err');
    }
  }

  Future<void> _openOrgManageDialog() async {
    if (!kCanManageOrganization || !widget.archiveController.canManageOrganization) {
      return;
    }
    await showDialog<bool>(
      context: context,
      builder: (_) => OrgManageDialog(
        controller: widget.archiveController,
        onFeedback: _showSnack,
      ),
    );
  }

  Future<void> _handleImportOrg() {
    return importOrgPackageWithModePrompt(
      context: context,
      controller: widget.archiveController,
      onFeedback: _showSnack,
    );
  }

  Future<void> _handleOpenSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => GlobalSettingsDialog(
        archiveController: widget.archiveController,
        draftController: widget.draftController,
        onFeedback: _showSnack,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final tier = width >= 1280
        ? LayoutTier.desktop
        : width >= 600
        ? LayoutTier.tablet
        : LayoutTier.mobile;

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.archiveController,
        widget.draftController,
      ]),
      builder: (context, _) {
        final headerStatus = _activeTab == WorkspaceTab.person
            ? widget.draftController.saveHint
            : '本地离线 · 安全加密';

        return Scaffold(
          key: _scaffoldKey,
          drawer: tier == LayoutTier.tablet
              ? Drawer(
                  width: 280,
                  backgroundColor: NebulaColors.canvas,
                  child: SafeArea(
                    child: _activeTab == WorkspaceTab.unit
                        ? OrgTreePanel(
                            controller: widget.archiveController,
                            useGlass: false,
                            onImportOrg: _handleImportOrg,
                            onManageOrg: _openOrgManageDialog,
                            onSelectedCallback: () => Navigator.pop(context),
                          )
                        : PersonSectionSidebar(
                            controller: widget.draftController,
                            breakdown: widget.draftController.progress,
                            useGlass: false,
                            onSelectedCallback: () => Navigator.pop(context),
                          ),
                  ),
                )
              : null,
          body: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: NebulaColors.subtleAuraGradient,
            ),
            child: SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  tier == LayoutTier.mobile ? 10 : (tier == LayoutTier.tablet ? 12 : 14),
                  tier == LayoutTier.mobile ? 6 : 10,
                  tier == LayoutTier.mobile ? 10 : (tier == LayoutTier.tablet ? 12 : 14),
                  tier == LayoutTier.mobile ? 6 : 10,
                ),
                child: Column(
                  children: [
                    AppHeader(
                      activeTab: _activeTab,
                      onTabChanged: (tab) => setState(() {
                        _activeTab = tab;
                        _mobileNavIndex = tab == WorkspaceTab.person ? 0 : 1;
                      }),
                      statusText: headerStatus,
                      isCompact: tier == LayoutTier.mobile,
                      onOpenDrawer: tier == LayoutTier.tablet
                          ? () => _scaffoldKey.currentState?.openDrawer()
                          : null,
                      onSyncToUnitAction: _handlePersonSyncToUnit,
                      onExportAction: _handlePersonExport,
                      onOpenSettings: _handleOpenSettings,
                    ),
                    SizedBox(height: tier == LayoutTier.mobile ? 8 : 10),
                    Expanded(child: _buildBody(tier)),
                    if (tier == LayoutTier.mobile) ...[
                      const SizedBox(height: 8),
                      _buildMobileBottomNav(),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(LayoutTier tier) {
    if (tier == LayoutTier.mobile && _mobileNavIndex == 2) {
      return OrgTreePanel(
        controller: widget.archiveController,
        onImportOrg: _handleImportOrg,
        onManageOrg: _openOrgManageDialog,
        onSelectedCallback: () => setState(() {
          _mobileNavIndex = 1;
          _activeTab = WorkspaceTab.unit;
        }),
      );
    }
    if (_activeTab == WorkspaceTab.person) {
      return PersonFormView(
        controller: widget.draftController,
        tier: tier,
        onFeedback: _showSnack,
        onSyncToUnit: _handlePersonSyncToUnit,
      );
    }
    return UnitArchiveView(
      controller: widget.archiveController,
      draftController: widget.draftController,
      tier: tier,
      onFeedback: _showSnack,
    );
  }

  Widget _buildMobileBottomNav() {
    return NebulaGlassPanel(
      borderRadius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _MobileNavItem(
            icon: Icons.edit_note_rounded,
            label: '个人填报',
            selected: _mobileNavIndex == 0,
            onTap: () => setState(() {
              _mobileNavIndex = 0;
              _activeTab = WorkspaceTab.person;
            }),
          ),
          _MobileNavItem(
            icon: Icons.folder_shared_outlined,
            label: '单位汇聚',
            selected: _mobileNavIndex == 1,
            onTap: () => setState(() {
              _mobileNavIndex = 1;
              _activeTab = WorkspaceTab.unit;
            }),
          ),
          _MobileNavItem(
            icon: Icons.account_tree_outlined,
            label: '组织架构',
            selected: _mobileNavIndex == 2,
            onTap: () => setState(() {
              _mobileNavIndex = 2;
            }),
          ),
        ],
      ),
    );
  }
}

class _MobileNavItem extends StatelessWidget {
  const _MobileNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: selected ? NebulaColors.cobalt : NebulaColors.textMuted,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? NebulaColors.cobalt : NebulaColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
