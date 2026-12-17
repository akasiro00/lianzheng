import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/required_rules.dart';
import '../config/sections.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';

/// [仅管理版] 必填项规则可视化配置与配置包导出弹窗。
class RequiredRulesDialog extends StatefulWidget {
  const RequiredRulesDialog({
    super.key,
    required this.controller,
    required this.onRulesSaved,
  });

  final ArchiveController controller;
  final ValueChanged<RequiredRules> onRulesSaved;

  @override
  State<RequiredRulesDialog> createState() => _RequiredRulesDialogState();
}

class _RequiredRulesDialogState extends State<RequiredRulesDialog> {
  late Set<String> _selectedFields;
  late Set<String> _selectedSections;
  late TextEditingController _versionCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final current = widget.controller.rules;
    _selectedFields = Set.of(current.personInfoFields);
    _selectedSections = Set.of(current.requiredSections);
    _versionCtrl = TextEditingController(text: current.version);
  }

  @override
  void dispose() {
    _versionCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_selectedFields.isEmpty && _selectedSections.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请至少保留一项必填字段或章节')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final orderedFields = kPersonInfoLabels.keys
          .where(_selectedFields.contains)
          .toList();
      final orderedSections = kArchiveSections
          .where((s) => !s.isBasic && _selectedSections.contains(s.key))
          .map((s) => s.key)
          .toList();
      final next = widget.controller.rules.copyWith(
        version: _versionCtrl.text.trim().isEmpty
            ? 'v${DateTime.now().year}.2'
            : _versionCtrl.text.trim(),
        personInfoFields: orderedFields,
        requiredSections: orderedSections,
      );
      await widget.controller.updateRequiredRules(next);
      widget.onRulesSaved(next);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '必填规则已更新为 ${next.version}（共 ${next.totalRequiredCount} 项），全库进度已重算',
          ),
        ),
      );
      Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copyConfigBundle() async {
    final bundle = await widget.controller.exportConfigBundle();
    final jsonText = const JsonEncoder.withIndent('  ').convert(bundle);
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('配置包（组织机构 + 必填规则 JSON）已复制到剪贴板，可供离线用户版同步')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _selectedFields.length + _selectedSections.length;

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(20),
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
                          '必填项规则配置（进度计算口径）',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '当前共选 $total 项必填（基本情况 ${_selectedFields.length} 字段 + ${_selectedSections.length} 章节）',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _versionCtrl,
                      decoration: const InputDecoration(
                        labelText: '规则版本号',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: DefaultTabController(
                  length: 2,
                  child: Column(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: NebulaColors.subtleBorder),
                        ),
                        child: const TabBar(
                          indicatorSize: TabBarIndicatorSize.tab,
                          dividerColor: Colors.transparent,
                          tabs: [
                            Tab(text: '基本情况 · 字段级必填'),
                            Tab(text: '其余 31 章节 · 章节级必填'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: TabBarView(
                          children: [
                            SingleChildScrollView(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final entry in kPersonInfoLabels.entries)
                                    FilterChip(
                                      label: Text(entry.value),
                                      selected: _selectedFields.contains(entry.key),
                                      onSelected: (checked) {
                                        setState(() {
                                          if (checked) {
                                            _selectedFields.add(entry.key);
                                          } else {
                                            _selectedFields.remove(entry.key);
                                          }
                                        });
                                      },
                                    ),
                                ],
                              ),
                            ),
                            SingleChildScrollView(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final sec in kArchiveSections.where((s) => !s.isBasic))
                                    FilterChip(
                                      label: Text(sec.title),
                                      selected: _selectedSections.contains(sec.key),
                                      onSelected: (checked) {
                                        setState(() {
                                          if (checked) {
                                            _selectedSections.add(sec.key);
                                          } else {
                                            _selectedSections.remove(sec.key);
                                          }
                                        });
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  NebulaOutlineButton(
                    label: '导出配置包',
                    icon: Icons.share_outlined,
                    onPressed: _copyConfigBundle,
                  ),
                  const Spacer(),
                  NebulaOutlineButton(
                    label: '取消',
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 8),
                  NebulaGradientButton(
                    label: _saving ? '重算中...' : '保存并全库重算',
                    icon: Icons.check_rounded,
                    onPressed: _saving ? null : _save,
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
