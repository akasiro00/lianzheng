import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/sections.dart';
import '../data/local_file_io.dart';
import '../domain/archive_dates.dart';
import '../domain/identity.dart';
import '../domain/progress.dart';
import '../state/draft_controller.dart';
import '../theme/nebula_theme.dart';
import '../widgets/glass_panel.dart';
import '../widgets/progress_ring.dart';
import '../widgets/section_status_widgets.dart';
import '../widgets/task_progress_dialog.dart';
import 'unit_archive_view.dart';

/// 个人填报（表单工作区）三端自适应界面。
class PersonFormView extends StatelessWidget {
  const PersonFormView({
    super.key,
    required this.controller,
    required this.tier,
    required this.onFeedback,
    this.onSyncToUnit,
  });

  final DraftController controller;
  final LayoutTier tier;
  final ValueChanged<String> onFeedback;
  final VoidCallback? onSyncToUnit;

  Future<void> _editOrAddRow(
    BuildContext context,
    String sectionKey, [
    int? index,
  ]) async {
    final rows = controller.rowsOf(sectionKey);
    final original = index != null ? rows[index] : <String, dynamic>{};
    final fields = resolveSectionFields(sectionKey, rows);
    final ctrls = {
      for (final key in fields.keys)
        key: TextEditingController(
          text: isPhoneFieldKeyOrLabel(fields[key] ?? key)
              ? normalizePhoneNumber(original[key])
              : (original[key] ?? '').toString(),
        ),
    };

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(index == null ? '新增章节记录' : '编辑章节记录'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in fields.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: optionsForField(entry.key, entry.value) != null
                        ? DropdownButtonFormField<String>(
                            initialValue:
                                optionsForField(entry.key, entry.value)!
                                        .contains(ctrls[entry.key]!.text)
                                    ? ctrls[entry.key]!.text
                                    : null,
                            isExpanded: true,
                            decoration: InputDecoration(labelText: entry.value),
                            items: [
                              for (final opt in optionsForField(
                                entry.key,
                                entry.value,
                              )!)
                                DropdownMenuItem(value: opt, child: Text(opt)),
                            ],
                            onChanged: (v) => ctrls[entry.key]!.text = v ?? '',
                          )
                        : TextField(
                            controller: ctrls[entry.key],
                            decoration: InputDecoration(labelText: entry.value),
                          ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final next = <String, dynamic>{...original};
              var anyNonEmpty = false;
              for (final e in ctrls.entries) {
                final v = e.value.text.trim();
                next[e.key] = v;
                if (v.isNotEmpty) anyNonEmpty = true;
              }
              if (!anyNonEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('请至少填写一个字段')),
                );
                return;
              }
              Navigator.pop(ctx, next);
            },
            child: const Text('保存记录'),
          ),
        ],
      ),
    );
    for (final c in ctrls.values) {
      c.dispose();
    }
    if (result == null) return;
    if (index == null) {
      controller.addRow(sectionKey, result);
    } else {
      controller.updateRow(sectionKey, index, result);
    }
  }

  Future<void> _importDraftFile(BuildContext context) async {
    final handle = await pickSingleLocalFileHandle(
      allowedExtensions: const ['xlsx', 'zip'],
      dialogTitle: '导入个人详表（.xlsx）或 1.1.0 单人档案包（.zip）',
    );
    if (handle == null) return;
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入个人草稿'),
        content: Text('确定使用「${handle.name}」替换当前个人草稿？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('替换草稿'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final kind = await runWithTaskProgress<String>(
        context: context,
        initialTitle: '正在导入个人档案草稿...',
        initialLabel: '正在读取文件：${handle.name}',
        initialTotal: 2,
        icon: Icons.file_upload_outlined,
        task: (update) async {
          final bytes = await handle.readAsBytes();
          update(done: 1, total: 2, label: '正在解析个人详表/档案包内容...');
          await Future<void>.delayed(const Duration(milliseconds: 16));
          final kind = await controller.loadDraftFromFileBytes(
            bytes,
            handle.name,
          );
          update(done: 2, total: 2, label: '草稿载入完成');
          return kind;
        },
      );
      onFeedback('已导入$kind：${handle.name}');
    } on FormatException catch (err) {
      onFeedback('无法导入：${err.message}');
    } catch (err) {
      onFeedback('导入失败：$err');
    }
  }

  Future<void> _validateAndExport(BuildContext context) async {
    try {
      final result = await runWithTaskProgress(
        context: context,
        initialTitle: '正在导出个人档案提交包...',
        initialLabel: '正在校验必填项并加密打包个人档案...',
        icon: Icons.file_download_outlined,
        hint: '请稍候，加密打包完成后将自动弹出保存窗口',
        task: (update) async {
          update(label: '正在校验并加密个人档案提交包...');
          return controller.exportDraftPackageBytes();
        },
      );
      final saved = await saveLocalFile(
        fileName: result.suggestedFileName,
        bytes: result.bytes,
        allowedExtensions: const ['zip'],
        dialogTitle: '导出个人档案提交包',
      );
      if (saved != null) {
        onFeedback(
          '提交包已加密导出（${result.suggestedFileName} · 完成度 ${controller.progress.percentage}%）',
        );
      }
    } on FormatException catch (err) {
      onFeedback('无法导出：${err.message}');
    } catch (err) {
      onFeedback('导出失败：$err');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final breakdown = controller.progress;
        final section = controller.activeSection;

        // 桌面端支持 Ctrl+↑ / Ctrl+↓ 快捷切换章节
        return Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowUp, control: true):
                _PrevSectionIntent(),
            SingleActivator(LogicalKeyboardKey.arrowDown, control: true):
                _NextSectionIntent(),
          },
          child: Actions(
            actions: {
              _PrevSectionIntent: CallbackAction<_PrevSectionIntent>(
                onInvoke: (_) {
                  controller.previousSection();
                  return null;
                },
              ),
              _NextSectionIntent: CallbackAction<_NextSectionIntent>(
                onInvoke: (_) {
                  controller.nextSection();
                  return null;
                },
              ),
            },
            child: tier == LayoutTier.desktop
                ? _buildDesktopLayout(context, breakdown, section)
                : tier == LayoutTier.tablet
                ? _buildTabletLayout(context, breakdown, section)
                : _buildMobileLayout(context, breakdown, section),
          ),
        );
      },
    );
  }

  Widget _buildDesktopLayout(
    BuildContext context,
    ProgressBreakdown breakdown,
    ArchiveSectionDef section,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 248,
          child: PersonSectionSidebar(
            controller: controller,
            breakdown: breakdown,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: NebulaCard(
            borderRadius: 18,
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildSectionHeader(context, section, breakdown),
                const SizedBox(height: 10),
                SectionIssueBanner(
                  issues: breakdown.sectionIssues[section.key] ?? const [],
                ),
                Expanded(
                  child: _buildSectionEditor(context, section, columns: 3),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTabletLayout(
    BuildContext context,
    ProgressBreakdown breakdown,
    ArchiveSectionDef section,
  ) {
    return NebulaCard(
      borderRadius: 18,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSectionHeader(context, section, breakdown, compact: true),
          const SizedBox(height: 8),
          SectionIssueBanner(
            issues: breakdown.sectionIssues[section.key] ?? const [],
          ),
          Expanded(
            child: _buildSectionEditor(context, section, columns: 2),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(
    BuildContext context,
    ProgressBreakdown breakdown,
    ArchiveSectionDef section,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部横向可滚动章节步骤条 + 右侧快捷导入按钮
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: kArchiveSections.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, idx) {
                    final sec = kArchiveSections[idx];
                    final selected = idx == controller.activeSectionIndex;
                    final status = breakdown.sectionStatuses[sec.key] ??
                        SectionFillStatus.optionalEmpty;
                    return ChoiceChip(
                      avatar: SectionStatusDot(status: status, size: 7),
                      label: Text(sec.title),
                      selected: selected,
                      onSelected: (_) => controller.selectSection(idx),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: '导入个人详表或档案包',
              visualDensity: VisualDensity.compact,
              onPressed: () => _importDraftFile(context),
              icon: const Icon(
                Icons.file_upload_outlined,
                size: 20,
                color: NebulaColors.cobalt,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // 顶部细渐变进度线
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            minHeight: 4,
            value: breakdown.percentage / 100,
            backgroundColor: const Color(0xFFE2ECF9),
            color: NebulaColors.cobalt,
          ),
        ),
        const SizedBox(height: 8),
        SectionIssueBanner(
          issues: breakdown.sectionIssues[section.key] ?? const [],
        ),
        Expanded(
          child: _buildSectionEditor(context, section, columns: 1),
        ),
        const SizedBox(height: 10),
        // 吸底操作栏：左侧草稿状态，右侧「同步至单位」+「下一步/保存并导出」
        NebulaCard(
          borderRadius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '完成度 ${breakdown.percentage}%',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: NebulaColors.cobalt,
                      ),
                    ),
                    Text(
                      controller.saveHint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: NebulaColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (onSyncToUnit != null) ...[
                NebulaOutlineButton(
                  label: '同步至单位',
                  icon: Icons.sync_rounded,
                  compact: true,
                  onPressed: onSyncToUnit,
                ),
                const SizedBox(width: 6),
              ],
              if (controller.activeSectionIndex < kArchiveSections.length - 1)
                NebulaGradientButton(
                  label: '下一步',
                  icon: Icons.arrow_forward_rounded,
                  compact: true,
                  onPressed: controller.nextSection,
                )
              else
                NebulaGradientButton(
                  label: '保存并导出',
                  icon: Icons.file_upload_outlined,
                  compact: true,
                  onPressed: () => _validateAndExport(context),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    ArchiveSectionDef section,
    ProgressBreakdown breakdown, {
    bool compact = false,
  }) {
    final isRequiredSection =
        section.isBasic ||
        controller.rules.requiredSections.contains(section.key);

    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: NebulaColors.selectedTint,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.assignment_outlined,
            size: 18,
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
                  Text(
                    section.title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                  if (isRequiredSection) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: NebulaColors.selectedTint,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        '必填章节',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: NebulaColors.cobalt,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              Text(
                '已满足 ${breakdown.satisfiedCount} / ${breakdown.totalRequiredCount} 项必填（规则 ${controller.rules.version}）',
                style: const TextStyle(
                  fontSize: 12,
                  color: NebulaColors.textMuted,
                ),
              ),
            ],
          ),
        ),
        NebulaOutlineButton(
          label: compact ? '导入详表' : '导入详表/档案包',
          icon: Icons.file_upload_outlined,
          compact: true,
          onPressed: () => _importDraftFile(context),
        ),
        if (!compact) ...[
          const SizedBox(width: 8),
          NebulaOutlineButton(
            label: '清空草稿',
            compact: true,
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('新建空白草稿'),
                  content: const Text('确定清空当前正在填报的个人草稿？'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('清空'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await controller.resetDraft();
                onFeedback('已重置为空白个人草稿');
              }
            },
          ),
        ],
      ],
    );
  }

  Widget _buildSectionEditor(
    BuildContext context,
    ArchiveSectionDef section, {
    required int columns,
  }) {
    if (section.isBasic) {
      return _buildBasicGroups(columns);
    }
    if (section.isNarrative) {
      return _buildNarrativeEditor(section);
    }
    return _buildTableSectionEditor(context, section);
  }

  Widget _buildBasicGroups(int columns) {
    final info = controller.personInfo;
    final requiredSet = controller.rules.personInfoFields.toSet();

    return ListView.separated(
      itemCount: kPersonInfoGroups.length,
      separatorBuilder: (_, __) => const SizedBox(height: 14),
      itemBuilder: (context, idx) {
        final group = kPersonInfoGroups[idx];
        return NebulaCard(
          color: NebulaColors.surface,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 4,
                    height: 15,
                    decoration: BoxDecoration(
                      gradient: NebulaColors.brandGradient,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    group.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    group.subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: NebulaColors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 14.0;
                  final cellWidth =
                      (constraints.maxWidth - (columns - 1) * spacing) / columns;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: 12,
                    children: [
                      for (final fieldKey in group.fields)
                        SizedBox(
                          width: cellWidth,
                          child: _buildFormField(
                            fieldKey: fieldKey,
                            label: kPersonInfoLabels[fieldKey] ?? fieldKey,
                            value: isPhoneFieldKeyOrLabel(fieldKey)
                                ? normalizePhoneNumber(info[fieldKey])
                                : (info[fieldKey] ?? '').toString(),
                            isRequired: requiredSet.contains(fieldKey),
                            minHeight: columns < 3 ? 48 : 42,
                            onChanged: (v) =>
                                controller.updatePersonField(fieldKey, v),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFormField({
    required String fieldKey,
    required String label,
    required String value,
    required bool isRequired,
    required double minHeight,
    required ValueChanged<String> onChanged,
  }) {
    final options = optionsForField(fieldKey, label);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: NebulaColors.textSecondary,
                ),
              ),
            ),
            if (isRequired)
              const Text(
                ' *',
                style: TextStyle(
                  color: NebulaColors.dangerRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        NebulaGlowField(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: options != null
                ? DropdownButtonFormField<String>(
                    key: ValueKey('drop-$fieldKey-$value'),
                    initialValue: options.contains(value) ? value : null,
                    isExpanded: true,
                    hint: Text('请选择$label'),
                    items: [
                      for (final opt in options)
                        DropdownMenuItem(
                          value: opt,
                          child: Text(opt, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => onChanged(v ?? ''),
                  )
                : TextFormField(
                    key: ValueKey('input-$fieldKey-${controller.activeSectionIndex}'),
                    initialValue: value,
                    decoration: InputDecoration(hintText: '请输入$label'),
                    onChanged: onChanged,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildNarrativeEditor(ArchiveSectionDef section) {
    final rows = controller.rowsOf(section.key);
    final isNone = isSectionMarkedNone(rows);
    final text = isNone
        ? ''
        : rows
              .map((r) => (r['content'] ?? r['内容'] ?? r['remark'] ?? '').toString())
              .where((s) => s.trim().isNotEmpty)
              .join('\n\n');

    return NebulaCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '请填写本年度详细说明；如无相关事项，可勾选右侧“无此情况”。',
                  style: TextStyle(fontSize: 12.5, color: NebulaColors.textSecondary),
                ),
              ),
              FilterChip(
                label: const Text('本项无此情况'),
                selected: isNone,
                onSelected: (_) => controller.toggleNoSituation(section.key),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: NebulaGlowField(
              child: TextFormField(
                key: ValueKey('nar-${section.key}-$isNone'),
                initialValue: text,
                enabled: !isNone,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: InputDecoration(
                  hintText: isNone ? '已声明本项无此情况' : '请输入${section.title}...',
                ),
                onChanged: (v) => controller.setNarrativeContent(section.key, v),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableSectionEditor(
    BuildContext context,
    ArchiveSectionDef section,
  ) {
    final rows = controller.rowsOf(section.key);
    final isNone = isSectionMarkedNone(rows);
    final fields = resolveSectionFields(section.key, rows);

    return NebulaCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              NebulaGradientButton(
                label: '添加记录',
                icon: Icons.add_rounded,
                compact: true,
                onPressed: () => _editOrAddRow(context, section.key),
              ),
              FilterChip(
                label: const Text('本项无此情况'),
                selected: isNone,
                onSelected: (_) => controller.toggleNoSituation(section.key),
              ),
              Text(
                isNone ? '已声明无此情况（计入必填完成）' : '当前已录 ${rows.length} 条记录',
                style: const TextStyle(
                  fontSize: 12,
                  color: NebulaColors.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: isNone
                ? const Center(
                    child: Chip(
                      avatar: Icon(Icons.check_circle_outline, size: 18),
                      label: Text('已声明：本章节无此情况'),
                    ),
                  )
                : rows.isEmpty
                ? const Center(
                    child: Text(
                      '暂无记录，点击「添加记录」录入，或勾选「本项无此情况」。',
                      style: TextStyle(color: NebulaColors.textMuted),
                    ),
                  )
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final row = rows[idx];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: NebulaColors.panelTint,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: NebulaColors.subtleBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '第 ${idx + 1} 条',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5,
                                    color: NebulaColors.cobalt,
                                  ),
                                ),
                                const Spacer(),
                                TextButton(
                                  onPressed: () =>
                                      _editOrAddRow(context, section.key, idx),
                                  child: const Text('编辑'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      controller.deleteRow(section.key, idx),
                                  style: TextButton.styleFrom(
                                    foregroundColor: NebulaColors.dangerRed,
                                  ),
                                  child: const Text('删除'),
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 16,
                              runSpacing: 6,
                              children: [
                                for (final entry in fields.entries)
                                  if ((row[entry.key] ?? '')
                                      .toString()
                                      .trim()
                                      .isNotEmpty)
                                    RichText(
                                      text: TextSpan(
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: NebulaColors.textPrimary,
                                        ),
                                        children: [
                                          TextSpan(
                                            text: '${entry.value}：',
                                            style: const TextStyle(
                                              color: NebulaColors.textMuted,
                                            ),
                                          ),
                                          TextSpan(
                                            text: displayArchiveDate(
                                              entry.value,
                                              row[entry.key],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 个人填报左侧常驻导航栏（环形完成度仪表盘 + 32 章节状态圆点，也复用于平板抽屉）。
class PersonSectionSidebar extends StatelessWidget {
  const PersonSectionSidebar({
    super.key,
    required this.controller,
    required this.breakdown,
    this.onSelectedCallback,
    this.useGlass = true,
  });

  final DraftController controller;
  final ProgressBreakdown breakdown;
  final VoidCallback? onSelectedCallback;
  final bool useGlass;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ProgressRing(percentage: breakdown.percentage, size: 58),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '填报完成度',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: NebulaColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${breakdown.percentage}%',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                  Text(
                    '必填 ${breakdown.satisfiedCount}/${breakdown.totalRequiredCount}'
                    '${breakdown.totalIssueSectionCount > 0 ? ' · 待完善 ${breakdown.totalIssueSectionCount}' : ''}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: NebulaColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const SectionStatusLegend(),
        const SizedBox(height: 6),
        const Divider(),
        const SizedBox(height: 6),
        Expanded(
          child: ListView.builder(
            itemCount: kArchiveSections.length,
            itemBuilder: (_, idx) {
              final sec = kArchiveSections[idx];
              final selected = idx == controller.activeSectionIndex;
              final status = breakdown.sectionStatuses[sec.key] ??
                  SectionFillStatus.optionalEmpty;
              final isMissing = status == SectionFillStatus.incompleteRequired;

              return Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Material(
                  color: selected ? NebulaColors.selectedTint : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      controller.selectSection(idx);
                      onSelectedCallback?.call();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          SectionStatusDot(status: status, size: 8),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              sec.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: selected
                                    ? NebulaColors.cobalt
                                    : isMissing
                                    ? const Color(0xFFB91C1C)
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
              );
            },
          ),
        ),
      ],
    );

    if (useGlass) {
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
}

class _PrevSectionIntent extends Intent {
  const _PrevSectionIntent();
}

class _NextSectionIntent extends Intent {
  const _NextSectionIntent();
}
