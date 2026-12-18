import 'dart:convert';

import 'package:flutter/material.dart';

import '../config/edition.dart';
import '../config/sections.dart';
import '../domain/archive_dates.dart';
import '../domain/identity.dart';
import '../domain/models.dart';
import '../domain/progress.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';
import 'masked_value_text.dart';
import 'section_status_widgets.dart';

/// 人员详表查看（以及仅管理版开放的编辑）弹窗。
class ArchiveDetailDialog extends StatefulWidget {
  const ArchiveDetailDialog({
    super.key,
    required this.person,
    required this.version,
    required this.controller,
    this.initialEditing = false,
  });

  final PersonRecord person;
  final VersionRecord? version;
  final ArchiveController controller;
  final bool initialEditing;

  @override
  State<ArchiveDetailDialog> createState() => _ArchiveDetailDialogState();
}

class _ArchiveDetailDialogState extends State<ArchiveDetailDialog> {
  final ScrollController _tableHScroll = ScrollController();
  late bool _editing;
  late Map<String, dynamic> _workingBody;
  int _activeIndex = 0;
  bool _saving = false;

  @override
  void dispose() {
    _tableHScroll.dispose();
    super.dispose();
  }

  bool get _canEdit =>
      kCanEditUnitArchive && widget.controller.canEditUnitArchive;

  @override
  void initState() {
    super.initState();
    _editing = _canEdit && widget.initialEditing;
    if (widget.version != null) {
      final rawCopy = jsonDecode(jsonEncode(widget.version!.body))
          as Map<String, dynamic>;
      _workingBody = mergeArchiveRecordWithPerson(
        body: rawCopy,
        number: widget.person.number,
        name: widget.person.name,
        unit: widget.person.unit,
        department: widget.person.department,
        job: widget.person.job,
        rank: widget.person.rank,
        rosterDetails: widget.person.rosterDetails,
      );
    } else {
      _workingBody = {
        'PersonInfo': <String, dynamic>{
          ...widget.person.rosterDetails,
          'name': widget.person.name,
          'idCard': widget.person.number,
          'idCardType': '身份证',
          'sex': extractSexFromIdCard(widget.person.number),
          'birth': extractBirthFromIdCard(widget.person.number),
          'parentBranchName': widget.person.unit,
          'lzBranchName': widget.person.department,
          'job': widget.person.job,
          'rank': widget.person.rank,
        },
      };
    }
  }

  Map<String, dynamic> get _personInfo {
    final raw = _workingBody['PersonInfo'];
    if (raw is Map<String, dynamic>) return raw;
    final fresh = <String, dynamic>{};
    _workingBody['PersonInfo'] = fresh;
    return fresh;
  }

  List<Map<String, dynamic>> _rowsOf(String sectionKey) {
    final raw = _workingBody[sectionKey];
    if (raw is! List) return [];
    return raw
        .map(
          (e) => e is Map
              ? Map<String, dynamic>.from(e)
              : <String, dynamic>{'remark': e.toString()},
        )
        .toList();
  }

  Future<void> _saveEdits() async {
    if (!_canEdit) return;
    setState(() => _saving = true);
    try {
      await widget.controller.saveEditedArchive(
        number: widget.person.number,
        body: _workingBody,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${widget.person.name} 的详表已保存为新版本')),
      );
      Navigator.pop(context);
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：$err')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editOrAddRow(String sectionKey, [int? rowIndex]) async {
    if (!_editing) return;
    final rows = _rowsOf(sectionKey);
    final original = rowIndex != null ? rows[rowIndex] : <String, dynamic>{};
    final fields = resolveSectionFields(sectionKey, rows);
    final controllers = {
      for (final key in fields.keys)
        key: TextEditingController(
          text: (isPhoneFieldKeyOrLabel(key) ||
                  isPhoneFieldKeyOrLabel(fields[key] ?? ''))
              ? normalizePhoneNumber(original[key])
              : displayArchiveDate(fields[key] ?? key, original[key]),
        ),
    };
    final dropdownValues = <String, String?>{
      for (final entry in fields.entries)
        if (optionsForField(entry.key, entry.value) != null)
          entry.key: (original[entry.key] ?? '').toString().trim().isEmpty
              ? null
              : (original[entry.key] ?? '').toString().trim(),
    };

    final saved = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text(rowIndex == null ? '新增章节记录' : '编辑章节记录'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in fields.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _buildDialogFieldInput(
                        fieldKey: entry.key,
                        label: entry.value,
                        controller: controllers[entry.key]!,
                        currentDropdownValue: dropdownValues[entry.key],
                        onDropdownChanged: (val) {
                          setModalState(() {
                            dropdownValues[entry.key] = val;
                            controllers[entry.key]!.text = val ?? '';
                          });
                        },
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
                for (final entry in controllers.entries) {
                  final label = fields[entry.key] ?? entry.key;
                  next[entry.key] = (isPhoneFieldKeyOrLabel(entry.key) ||
                          isPhoneFieldKeyOrLabel(label))
                      ? normalizePhoneNumber(entry.value.text)
                      : entry.value.text.trim();
                }
                Navigator.pop(ctx, next);
              },
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    for (final c in controllers.values) {
      c.dispose();
    }
    if (saved == null) return;
    setState(() {
      if (rowIndex == null) {
        if (isSectionMarkedNone(rows)) rows.clear();
        rows.add(saved);
      } else {
        rows[rowIndex] = saved;
      }
      _workingBody[sectionKey] = rows;
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 720;
    final section = kArchiveSections[_activeIndex];
    final effectiveBody = (widget.version == null && !_editing) ? null : _workingBody;
    final progress = calculateProgress(
      effectiveBody,
      widget.controller.rules,
      allSectionKeys: kArchiveSections.map((s) => s.key),
    );

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      insetPadding: EdgeInsets.all(isMobile ? 10 : 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 740),
        child: Padding(
          padding: EdgeInsets.all(isMobile ? 14 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(isMobile, progress),
              const SizedBox(height: 12),
              if (isMobile)
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: kArchiveSections.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final sec = kArchiveSections[idx];
                      final selected = idx == _activeIndex;
                      final status = progress.sectionStatuses[sec.key] ??
                          SectionFillStatus.optionalEmpty;
                      return ChoiceChip(
                        avatar: SectionStatusDot(status: status, size: 7),
                        label: Text(sec.title),
                        selected: selected,
                        onSelected: (_) => setState(() => _activeIndex = idx),
                      );
                    },
                  ),
                ),
              if (isMobile) const SizedBox(height: 10),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isMobile) ...[
                      SizedBox(
                        width: 228,
                        child: NebulaCard(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            children: [
                              const SectionStatusLegend(),
                              const Divider(height: 12),
                              Expanded(
                                child: ListView.builder(
                                  itemCount: kArchiveSections.length,
                                  itemBuilder: (_, idx) {
                                    final sec = kArchiveSections[idx];
                                    final selected = idx == _activeIndex;
                                    final status =
                                        progress.sectionStatuses[sec.key] ??
                                            SectionFillStatus.optionalEmpty;
                                    final isMissing = status ==
                                        SectionFillStatus.incompleteRequired;
                                    return InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () =>
                                          setState(() => _activeIndex = idx),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? NebulaColors.selectedTint
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Row(
                                          children: [
                                            SectionStatusDot(
                                              status: status,
                                              size: 7.5,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                sec.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: selected
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                  color: selected
                                                      ? NebulaColors.cobalt
                                                      : isMissing
                                                      ? const Color(0xFFB91C1C)
                                                      : NebulaColors.textPrimary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: NebulaCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SectionIssueBanner(
                              issues: progress.sectionIssues[section.key] ??
                                  const [],
                            ),
                            Expanded(child: _buildSectionBody(section, isMobile)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isMobile, ProgressBreakdown progress) {
    final progressPct = progress.percentage;
    final issueCount = progress.totalIssueSectionCount;
    final versionLabel = widget.version != null
        ? '版本 V${widget.version!.id} · 来源 ${widget.version!.source}'
        : '待补详表 · 当前仅含名单基础信息';

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${widget.person.name} · 人员详表',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: _editing
                          ? NebulaColors.warningSoft
                          : NebulaColors.selectedTint,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _editing ? '编辑模式' : '只读查看 · 完成度 $progressPct%',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _editing
                            ? NebulaColors.warningAmber
                            : NebulaColors.cobalt,
                      ),
                    ),
                  ),
                  if (issueCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: NebulaColors.dangerSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: NebulaColors.dangerBorder),
                      ),
                      child: Text(
                        '待完善 $issueCount 项',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: NebulaColors.dangerRed,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                versionLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        if (_canEdit && !_editing) ...[
          NebulaOutlineButton(
            label: '进入编辑',
            icon: Icons.edit_outlined,
            compact: true,
            onPressed: () => setState(() => _editing = true),
          ),
          const SizedBox(width: 8),
        ],
        if (_canEdit && _editing) ...[
          NebulaOutlineButton(
            label: '取消编辑',
            compact: true,
            onPressed: () => setState(() => _editing = false),
          ),
          const SizedBox(width: 8),
          NebulaGradientButton(
            label: _saving ? '保存中...' : '保存为新版本',
            icon: Icons.save_outlined,
            compact: true,
            onPressed: _saving ? null : _saveEdits,
          ),
          const SizedBox(width: 6),
        ],
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }

  Widget _buildSectionBody(ArchiveSectionDef section, bool isMobile) {
    if (section.isBasic) {
      final info = _personInfo;
      return ListView(
        children: [
          for (final group in kPersonInfoGroups) ...[
            Text(
              group.title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = isMobile ? 1 : (constraints.maxWidth > 620 ? 3 : 2);
                final itemWidth =
                    (constraints.maxWidth - (cols - 1) * 12) / cols;
                return Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    for (final fieldKey in group.fields)
                      SizedBox(
                        width: itemWidth,
                        child: _buildBasicField(fieldKey, info),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 18),
          ],
        ],
      );
    }

    final rows = _rowsOf(section.key);
    final fields = resolveSectionFields(section.key, rows);
    final isNone = isSectionMarkedNone(rows);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                section.title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: NebulaColors.textPrimary,
                ),
              ),
            ),
            if (_editing) ...[
              NebulaOutlineButton(
                label: isNone ? '取消“无此情况”' : '标记“无此情况”',
                compact: true,
                onPressed: () {
                  setState(() {
                    _workingBody[section.key] = isNone
                        ? <Map<String, dynamic>>[]
                        : [
                            {'remark': kNoSituationText},
                          ];
                  });
                },
              ),
              if (!section.isNarrative) ...[
                const SizedBox(width: 8),
                NebulaGradientButton(
                  label: '新增记录',
                  icon: Icons.add_rounded,
                  compact: true,
                  onPressed: () => _editOrAddRow(section.key),
                ),
              ],
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (isNone)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Chip(
                    avatar: Icon(Icons.check_circle_outline, size: 16),
                    label: Text('已声明：本项无此情况'),
                  ),
                  if (_editing) ...[
                    const SizedBox(height: 10),
                    NebulaOutlineButton(
                      label: '取消“无此情况”并填写',
                      compact: true,
                      onPressed: () {
                        setState(() {
                          _workingBody[section.key] = <Map<String, dynamic>>[];
                        });
                      },
                    ),
                  ],
                ],
              ),
            ),
          )
        else if (section.isNarrative)
          Expanded(
            child: _buildNarrative(section.key, rows, isNone),
          )
        else if (rows.isEmpty)
          const Expanded(
            child: Center(
              child: Text(
                '本章节暂无记录',
                style: TextStyle(color: NebulaColors.textMuted),
              ),
            ),
          )
        else
          Expanded(
            child: _buildSectionDataTable(section, rows, fields),
          ),
      ],
    );
  }

  Widget _buildDialogFieldInput({
    required String fieldKey,
    required String label,
    required TextEditingController controller,
    required String? currentDropdownValue,
    required ValueChanged<String?> onDropdownChanged,
  }) {
    final opts = optionsForField(fieldKey, label);
    if (opts != null) {
      final merged = <String>[
        if (currentDropdownValue != null &&
            currentDropdownValue.isNotEmpty &&
            !opts.contains(currentDropdownValue))
          currentDropdownValue,
        ...opts,
      ];
      return DropdownButtonFormField<String>(
        initialValue: (currentDropdownValue != null &&
                currentDropdownValue.isNotEmpty)
            ? currentDropdownValue
            : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          const DropdownMenuItem<String>(
            value: '',
            child: Text('— 未选择 —', style: TextStyle(color: NebulaColors.textMuted)),
          ),
          for (final opt in merged)
            DropdownMenuItem<String>(
              value: opt,
              child: Text(opt, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => onDropdownChanged(v == '' ? null : v),
      );
    }
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        hintText: (label.contains('时间') || label.contains('日期'))
            ? 'YYYY-MM-DD'
            : null,
      ),
    );
  }

  double _columnWidthFor(String fieldKey, String label) {
    if (fieldKey == 'idCard' ||
        label.contains('证件号码') ||
        label.contains('身份证')) {
      return 202;
    }
    if (label.contains('电话') || label.contains('手机')) {
      return 152;
    }
    if (label.contains('时间') || label.contains('日期') || label.contains('年月')) {
      return 118;
    }
    if (label.contains('地址') ||
        label.contains('单位') ||
        label.contains('院校') ||
        label.contains('名称') ||
        label.contains('情况') ||
        label.contains('原因') ||
        label.contains('备注') ||
        label.contains('范围')) {
      return 184;
    }
    if (label.length <= 3) return 102;
    if (label.length <= 6) return 130;
    return 156;
  }

  Widget _buildSectionDataTable(
    ArchiveSectionDef section,
    List<Map<String, dynamic>> rows,
    Map<String, String> fields,
  ) {
    final entries = fields.entries.toList();
    final colWidths = [
      for (final e in entries) _columnWidthFor(e.key, e.value),
    ];
    final actionWidth = _editing ? 104.0 : 0.0;
    // 包含左右 padding(20) + 左右 border(2) + 安全余量(4)
    final totalMinWidth =
        46.0 + colWidths.fold<double>(0, (s, w) => s + w) + actionWidth + 26;

    return LayoutBuilder(
      builder: (context, constraints) {
        final tableWidth = constraints.maxWidth > totalMinWidth
            ? constraints.maxWidth
            : totalMinWidth;
        final extraPerCol = tableWidth > totalMinWidth && entries.isNotEmpty
            ? (tableWidth - totalMinWidth) / entries.length
            : 0.0;

        return Scrollbar(
          controller: _tableHScroll,
          thumbVisibility: tableWidth > constraints.maxWidth,
          child: SingleChildScrollView(
            controller: _tableHScroll,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              height: constraints.maxHeight,
              child: Column(
                children: [
                  // 表格固定表头
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: NebulaColors.panelTint,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(11),
                      ),
                      border: Border.all(color: NebulaColors.subtleBorder),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 46,
                          child: Text(
                            '序号',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: NebulaColors.textSecondary,
                            ),
                          ),
                        ),
                        if (_editing)
                          SizedBox(
                            width: actionWidth,
                            child: const Text(
                              '操作',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: NebulaColors.textSecondary,
                              ),
                            ),
                          ),
                        for (var i = 0; i < entries.length; i++)
                          SizedBox(
                            width: colWidths[i] + extraPerCol,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: Text(
                                entries[i].value,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: NebulaColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // 表格内容行
                  Expanded(
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          left: BorderSide(color: NebulaColors.subtleBorder),
                          right: BorderSide(color: NebulaColors.subtleBorder),
                          bottom: BorderSide(color: NebulaColors.subtleBorder),
                        ),
                        borderRadius: BorderRadius.vertical(
                          bottom: Radius.circular(11),
                        ),
                      ),
                      child: ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final row = rows[idx];
                          return Material(
                            color: idx.isOdd
                                ? const Color(0xFFFAFBFD)
                                : Colors.white,
                            child: InkWell(
                              onTap: _editing
                                  ? () => _editOrAddRow(section.key, idx)
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    SizedBox(
                                      width: 46,
                                      child: Text(
                                        '${idx + 1}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: NebulaColors.textMuted,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (_editing)
                                      SizedBox(
                                        width: actionWidth,
                                        child: Row(
                                          children: [
                                            InkWell(
                                              onTap: () =>
                                                  _editOrAddRow(section.key, idx),
                                              child: const Padding(
                                                padding: EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 3,
                                                ),
                                                child: Text(
                                                  '编辑',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                    color: NebulaColors.cobalt,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            InkWell(
                                              onTap: () {
                                                setState(() {
                                                  rows.removeAt(idx);
                                                  _workingBody[section.key] = rows;
                                                });
                                              },
                                              child: const Padding(
                                                padding: EdgeInsets.symmetric(
                                                  horizontal: 6,
                                                  vertical: 3,
                                                ),
                                                child: Text(
                                                  '删除',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                    color: NebulaColors.dangerRed,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    for (var i = 0; i < entries.length; i++)
                                      SizedBox(
                                        width: colWidths[i] + extraPerCol,
                                        child: Padding(
                                          padding: const EdgeInsets.only(right: 10),
                                          child: _buildTableCell(
                                            entries[i].key,
                                            entries[i].value,
                                            displayArchiveDate(
                                              entries[i].value,
                                              row[entries[i].key],
                                            ),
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
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTableCell(String fieldKey, String label, String value) {
    final trimmed = (isPhoneFieldKeyOrLabel(fieldKey) ||
            isPhoneFieldKeyOrLabel(label))
        ? normalizePhoneNumber(value)
        : value.trim();
    if (trimmed.isEmpty) {
      return const Text(
        '—',
        style: TextStyle(fontSize: 12.5, color: NebulaColors.textMuted),
      );
    }
    final masked = !_editing
        ? (maskSensitiveField(fieldKey, trimmed) ??
            maskSensitiveField(label, trimmed))
        : null;
    if (masked != null && masked != trimmed) {
      return MaskedValueText(
        rawValue: trimmed,
        maskedValue: masked,
        iconSize: 14.5,
        maxLines: 2,
        style: const TextStyle(
          fontSize: 12.5,
          color: NebulaColors.textPrimary,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      );
    }
    return Text(
      trimmed,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 12.5,
        color: NebulaColors.textPrimary,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _buildNarrative(
    String sectionKey,
    List<Map<String, dynamic>> rows,
    bool isNone,
  ) {
    final text = rows
        .map((r) => (r['content'] ?? r['内容'] ?? r['remark'] ?? '').toString())
        .where((s) => s.trim().isNotEmpty)
        .join('\n\n');
    if (!_editing) {
      return SingleChildScrollView(
        child: Text(
          text.isEmpty ? '本章节暂无内容。' : text,
          style: const TextStyle(height: 1.65, fontSize: 13.5),
        ),
      );
    }
    return TextFormField(
      key: ValueKey('narrative-$sectionKey-$_editing-$isNone'),
      initialValue: text,
      maxLines: null,
      expands: true,
      textAlignVertical: TextAlignVertical.top,
      decoration: const InputDecoration(hintText: '请输入本章节说明内容...'),
      onChanged: (v) {
        _workingBody[sectionKey] = v.trim().isEmpty
            ? <Map<String, dynamic>>[]
            : [
                {'content': v},
              ];
      },
    );
  }

  Widget _buildBasicField(String fieldKey, Map<String, dynamic> info) {
    final label = kPersonInfoLabels[fieldKey] ?? fieldKey;
    final raw = info[fieldKey];
    final displayValue = (isPhoneFieldKeyOrLabel(fieldKey) ||
            isPhoneFieldKeyOrLabel(label))
        ? normalizePhoneNumber(raw)
        : displayArchiveDate(label, raw);

    if (!_editing) {
      final masked = displayValue.isNotEmpty
          ? (maskSensitiveField(fieldKey, displayValue) ??
              maskSensitiveField(label, displayValue))
          : null;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: NebulaColors.panelTint,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: NebulaColors.subtleBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: NebulaColors.textMuted),
            ),
            const SizedBox(height: 3),
            if (masked != null && masked != displayValue)
              MaskedValueText(
                rawValue: displayValue,
                maskedValue: masked,
                iconSize: 16,
                maxLines: 2,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: NebulaColors.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              )
            else
              Text(
                displayValue.isEmpty ? '—' : displayValue,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: NebulaColors.textPrimary,
                ),
              ),
          ],
        ),
      );
    }

    // 身份证号为主键，编辑态只读防止破坏唯一身份键
    final isIdKey = fieldKey == 'idCard';
    final opts = optionsForField(fieldKey, label);
    if (!isIdKey && opts != null) {
      final cur = displayValue.trim();
      final merged = <String>[
        if (cur.isNotEmpty && !opts.contains(cur)) cur,
        ...opts,
      ];
      return DropdownButtonFormField<String>(
        key: ValueKey('detail-dd-$fieldKey-$cur'),
        initialValue: cur.isEmpty ? '' : cur,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          const DropdownMenuItem<String>(
            value: '',
            child: Text('— 请选择 —', style: TextStyle(color: NebulaColors.textMuted)),
          ),
          for (final opt in merged)
            DropdownMenuItem<String>(
              value: opt,
              child: Text(opt, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) {
          setState(() => info[fieldKey] = (v ?? '').trim());
        },
      );
    }

    return TextFormField(
      key: ValueKey('detail-edit-$fieldKey'),
      initialValue: displayValue,
      readOnly: isIdKey,
      decoration: InputDecoration(
        labelText: label,
        helperText: isIdKey ? '身份唯一键不可修改' : null,
        hintText: (label.contains('时间') || label.contains('日期') || label.contains('年月'))
            ? 'YYYY-MM-DD'
            : null,
      ),
      onChanged: isIdKey
          ? null
          : (v) => info[fieldKey] = isPhoneFieldKeyOrLabel(fieldKey)
              ? normalizePhoneNumber(v)
              : v.trim(),
    );
  }
}
