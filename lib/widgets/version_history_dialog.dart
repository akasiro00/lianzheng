import 'package:flutter/material.dart';

import '../domain/archive_dates.dart';
import '../domain/models.dart';
import '../state/archive_controller.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';

/// 历史详表版本查看与恢复弹窗。
class VersionHistoryDialog extends StatefulWidget {
  const VersionHistoryDialog({
    super.key,
    required this.person,
    required this.controller,
    required this.onInspectVersion,
  });

  final PersonRecord person;
  final ArchiveController controller;
  final void Function(VersionRecord version) onInspectVersion;

  @override
  State<VersionHistoryDialog> createState() => _VersionHistoryDialogState();
}

class _VersionHistoryDialogState extends State<VersionHistoryDialog> {
  List<VersionRecord> _versions = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.controller.getVersions(widget.person.number);
    if (!mounted) return;
    setState(() {
      _versions = list;
      _loading = false;
    });
  }

  Future<void> _restore(VersionRecord version) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢复历史版本'),
        content: Text(
          '确认将「版本 ${version.id}（${version.source}）」设为 ${widget.person.name} 的当前生效版本？\n\n注意：恢复历史版本不会计入本年度新增提交。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('设为当前'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.controller.restoreVersion(widget.person.number, version.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将版本 ${version.id} 设为当前生效版本')),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 520),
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
                          '${widget.person.name} · 详表历史版本',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '共 ${_versions.length} 个归档快照 · 历史版本永久保留可回退',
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
              const SizedBox(height: 14),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _versions.isEmpty
                    ? const Center(
                        child: Text(
                          '该人员目前仅有名单记录，尚未归档个人详表。',
                          style: TextStyle(color: NebulaColors.textMuted),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _versions.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final v = _versions[index];
                          final isCurrent = v.id == widget.person.currentVersionId;
                          return NebulaCard(
                            selected: isCurrent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: isCurrent
                                        ? NebulaColors.brandGradient
                                        : null,
                                    color: isCurrent
                                        ? null
                                        : const Color(0xFFEAF1FB),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    isCurrent ? '当前 · V${v.id}' : '历史 · V${v.id}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: isCurrent
                                          ? Colors.white
                                          : NebulaColors.textSecondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        v.source,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '归档时间：${formatLocalDateTime(v.receivedAtUtcMs)}  ·  摘要 ${v.digest}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: NebulaColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                NebulaOutlineButton(
                                  label: '查看',
                                  compact: true,
                                  onPressed: () {
                                    Navigator.pop(context);
                                    widget.onInspectVersion(v);
                                  },
                                ),
                                if (!isCurrent) ...[
                                  const SizedBox(width: 6),
                                  NebulaGradientButton(
                                    label: '设为当前',
                                    compact: true,
                                    onPressed: () => _restore(v),
                                  ),
                                ],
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
  }
}
