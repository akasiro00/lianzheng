import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/edition.dart';
import '../domain/models.dart';
import '../state/archive_controller.dart';
import '../state/draft_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';
import 'import_report_dialog.dart';
import 'required_rules_dialog.dart';
import 'task_progress_dialog.dart';

/// 应用顶部全局「设置」弹窗：
/// - 统计年度（本年度设定，自动跟随自然年或手工指定复核年度）；
/// - 必填项与进度口径（管理版可编辑、用户版只读并支持导入配置包同步）；
/// - 操作留痕与本机版本说明。
class GlobalSettingsDialog extends StatefulWidget {
  const GlobalSettingsDialog({
    super.key,
    required this.archiveController,
    required this.draftController,
    required this.onFeedback,
  });

  final ArchiveController archiveController;
  final DraftController draftController;
  final ValueChanged<String> onFeedback;

  @override
  State<GlobalSettingsDialog> createState() => _GlobalSettingsDialogState();
}

class _GlobalSettingsDialogState extends State<GlobalSettingsDialog> {
  late bool _autoYear;
  late int _selectedYear;
  late final TextEditingController _yearCtrl;
  String? _yearError;

  bool get _canConfigRules =>
      kCanConfigureRequiredRules &&
      widget.archiveController.canConfigureRequiredRules;

  @override
  void initState() {
    super.initState();
    final override = widget.archiveController.statYearOverride;
    _autoYear = override == null;
    _selectedYear = override ?? DateTime.now().year;
    _yearCtrl = TextEditingController(text: '$_selectedYear');
  }

  @override
  void dispose() {
    _yearCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveYearSetting({required bool auto, required int year}) async {
    await widget.archiveController.setStatYear(auto ? null : year);
    if (!mounted) return;
    setState(() {
      _autoYear = auto;
      _selectedYear = year;
      _yearError = null;
      _yearCtrl.text = '$year';
    });
    widget.onFeedback(
      auto
          ? '统计年度已恢复为自动跟随当前自然年（${DateTime.now().year}）'
          : '已将本年度统计基准设定为 $year 自然年（1月1日–12月31日）',
    );
  }

  Future<void> _submitCustomYear() async {
    final raw = _yearCtrl.text.trim();
    final parsed = int.tryParse(raw);
    if (raw.length != 4 || parsed == null || parsed < 1900 || parsed > 2100) {
      setState(() {
        _yearError = '请输入 4 位有效年份数字（1900–2100），如 ${DateTime.now().year}';
      });
      return;
    }
    await _saveYearSetting(auto: false, year: parsed);
  }

  Future<void> _openRulesDialog() async {
    if (!_canConfigRules) return;
    await showDialog<void>(
      context: context,
      builder: (_) => RequiredRulesDialog(
        controller: widget.archiveController,
        onRulesSaved: (rules) => widget.draftController.syncRules(rules),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openImportConfigBundle() async {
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
          await widget.archiveController.importConfigBundle(
            parsed,
            onProgress: (done, total, label) =>
                update(done: done, total: total, label: label),
          );
          widget.draftController.syncRules(widget.archiveController.rules);
        },
      );
      widget.onFeedback(
        '配置包已导入，当前规则版本 ${widget.archiveController.rules.version}',
      );
      if (mounted) setState(() {});
    } catch (e) {
      widget.onFeedback('配置包格式错误：$e');
    }
  }

  Future<void> _openEventLogs() async {
    final logs = await widget.archiveController.listEventLogs();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => EventLogDialog(logs: logs),
    );
  }

  Future<void> _deleteMapping(OrgNameMapping mapping) async {
    await widget.archiveController.deleteOrgMapping(mapping.normalizedKey);
    if (!mounted) return;
    setState(() {});
    widget.onFeedback('已删除单位映射记忆：「${mapping.rawName}」');
  }

  @override
  Widget build(BuildContext context) {
    final nowYear = DateTime.now().year;
    final rules = widget.archiveController.rules;
    final mappings = widget.archiveController.orgMappings;
    final orgPaths = widget.archiveController.orgIndex.paths;

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: NebulaColors.selectedTint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.settings_outlined,
                      size: 19,
                      color: NebulaColors.cobalt,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '全局设置',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                        Text(
                          '统计年度、必填项口径、配置同步与系统留痕',
                          style: TextStyle(
                            fontSize: 12,
                            color: NebulaColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭设置',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. 本年度统计设定
                      NebulaCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(
                                  Icons.calendar_month_outlined,
                                  size: 18,
                                  color: NebulaColors.cobalt,
                                ),
                                SizedBox(width: 7),
                                Text(
                                  '本年度统计设定（自然年口径）',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: NebulaColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '决定顶部「本年度更新」统计卡与「本年度未更新」筛选的统计基准（当地自然年 1月1日–12月31日）。',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '自动跟随当前自然年（$nowYear）',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: NebulaColors.textPrimary,
                                    ),
                                  ),
                                ),
                                Switch(
                                  value: _autoYear,
                                  onChanged: (v) => _saveYearSetting(
                                    auto: v,
                                    year: v ? nowYear : _selectedYear,
                                  ),
                                ),
                              ],
                            ),
                            if (!_autoYear) ...[
                              const SizedBox(height: 8),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  const Text(
                                    '指定统计年度：',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: NebulaColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 120,
                                    child: TextField(
                                      controller: _yearCtrl,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [
                                        FilteringTextInputFormatter.digitsOnly,
                                        LengthLimitingTextInputFormatter(4),
                                      ],
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: '$nowYear',
                                        suffixText: '年',
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 9,
                                            ),
                                      ),
                                      onChanged: (_) {
                                        if (_yearError != null) {
                                          setState(() => _yearError = null);
                                        }
                                      },
                                      onSubmitted: (_) => _submitCustomYear(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  NebulaGradientButton(
                                    label: '应用',
                                    compact: true,
                                    onPressed: _submitCustomYear,
                                  ),
                                ],
                              ),
                              if (_yearError != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _yearError!,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: NebulaColors.dangerRed,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // 2. 必填项与进度口径
                      NebulaCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.checklist_rounded,
                                  size: 18,
                                  color: NebulaColors.cobalt,
                                ),
                                const SizedBox(width: 7),
                                const Expanded(
                                  child: Text(
                                    '必填项与进度口径',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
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
                                    border: Border.all(
                                      color: NebulaColors.subtleBorder,
                                    ),
                                  ),
                                  child: Text(
                                    '${rules.version} · 共 ${rules.totalRequiredCount} 项',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: NebulaColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '基本情况 ${rules.personInfoFields.length} 个必填字段 + 其余 ${rules.requiredSections.length} 个必填章节（联动已婚亲属/党员入党时间自动核验）。',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (_canConfigRules)
                                  NebulaGradientButton(
                                    label: '配置必填项与导出配置包',
                                    icon: Icons.tune_rounded,
                                    compact: true,
                                    onPressed: _openRulesDialog,
                                  ),
                                NebulaOutlineButton(
                                  label: '导入配置包（同步规则/机构）',
                                  icon: Icons.sync_rounded,
                                  compact: true,
                                  onPressed: _openImportConfigBundle,
                                ),
                              ],
                            ),
                            if (!_canConfigRules) ...[
                              const SizedBox(height: 8),
                              const Text(
                                '当前为用户只读版，不可直接修改必填项规则；可通过“导入配置包”与管理版保持一致。',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: NebulaColors.textMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // 3. 组织机构人工映射记忆
                      NebulaCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.alt_route_rounded,
                                  size: 18,
                                  color: NebulaColors.cobalt,
                                ),
                                const SizedBox(width: 7),
                                const Expanded(
                                  child: Text(
                                    '组织机构人工映射记忆',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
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
                                    border: Border.all(
                                      color: NebulaColors.subtleBorder,
                                    ),
                                  ),
                                  child: Text(
                                    '共 ${mappings.length} 条',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: NebulaColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '导入时人工指定的「填写单位名 → 组织节点」映射会在下次导入同写法时自动命中。可在此查看或删除。',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 10),
                            if (mappings.isEmpty)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: NebulaColors.divider,
                                  ),
                                ),
                                child: const Text(
                                  '暂无已保存的人工单位映射规则',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: NebulaColors.textMuted,
                                  ),
                                ),
                              )
                            else
                              Container(
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: NebulaColors.divider,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    for (var i = 0; i < mappings.length; i++) ...[
                                      if (i > 0)
                                        const Divider(height: 1),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    mappings[i].rawName,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: NebulaColors
                                                          .textPrimary,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    orgPaths[mappings[i]
                                                            .orgCode] ??
                                                        '原节点已失效（${mappings[i].orgCode}）',
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: orgPaths
                                                              .containsKey(
                                                                mappings[i]
                                                                    .orgCode,
                                                              )
                                                          ? NebulaColors.cobalt
                                                          : NebulaColors
                                                                .warningAmber,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            IconButton(
                                              tooltip: '删除映射规则',
                                              visualDensity:
                                                  VisualDensity.compact,
                                              iconSize: 17,
                                              color: NebulaColors.dangerRed,
                                              onPressed: () =>
                                                  _deleteMapping(mappings[i]),
                                              icon: const Icon(
                                                Icons.delete_outline_rounded,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // 4. 系统安全与操作留痕
                      NebulaCard(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              size: 20,
                              color: NebulaColors.successTeal,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '当前版本：$kEditionLabel · 纯单机离线运行',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: NebulaColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    '所有档案与操作日志均存于本机 SQLite 数据库，敏感字段默认脱敏展示。',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: NebulaColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            NebulaOutlineButton(
                              label: '操作留痕',
                              icon: Icons.receipt_long_outlined,
                              compact: true,
                              onPressed: _openEventLogs,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
