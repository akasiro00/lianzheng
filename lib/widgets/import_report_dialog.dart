import 'package:flutter/material.dart';

import '../domain/archive_dates.dart';
import '../domain/models.dart';
import '../theme/nebula_theme.dart';
import 'glass_panel.dart';

/// 批量导入结果明细弹窗。
class ImportReportDialog extends StatelessWidget {
  const ImportReportDialog({
    super.key,
    required this.title,
    required this.outcomes,
  });

  final String title;
  final List<ImportOutcome> outcomes;

  @override
  Widget build(BuildContext context) {
    final ok = outcomes.where((o) => o.success).length;
    final failed = outcomes.length - ok;

    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 540),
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
                        Text(title, style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 3),
                        Text(
                          '共处理 ${outcomes.length} 条 · 成功 $ok 条 · 失败 $failed 条',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: failed > 0
                                ? NebulaColors.warningAmber
                                : NebulaColors.successTeal,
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
                child: NebulaCard(
                  padding: const EdgeInsets.all(10),
                  child: ListView.separated(
                    itemCount: outcomes.length,
                    separatorBuilder: (_, __) => const Divider(height: 10),
                    itemBuilder: (_, idx) {
                      final item = outcomes[idx];
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            item.success
                                ? Icons.check_circle_outline_rounded
                                : Icons.error_outline_rounded,
                            size: 18,
                            color: item.success
                                ? NebulaColors.successTeal
                                : NebulaColors.dangerRed,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              item.message,
                              style: TextStyle(
                                fontSize: 13,
                                color: item.success
                                    ? NebulaColors.textPrimary
                                    : NebulaColors.dangerRed,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: NebulaGradientButton(
                  label: '我知道了',
                  compact: true,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 脱敏操作留痕日志查看弹窗。
class EventLogDialog extends StatelessWidget {
  const EventLogDialog({super.key, required this.logs});

  final List<EventLogEntry> logs;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: NebulaColors.canvas,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 540),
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
                          '本机操作留痕日志（已脱敏）',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          '仅记录时间、动作类型与处理摘要，不记录身份证号、手机号或住址原文',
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
                child: logs.isEmpty
                    ? const Center(
                        child: Text(
                          '暂无操作记录',
                          style: TextStyle(color: NebulaColors.textMuted),
                        ),
                      )
                    : NebulaCard(
                        padding: const EdgeInsets.all(10),
                        child: ListView.separated(
                          itemCount: logs.length,
                          separatorBuilder: (_, __) => const Divider(height: 12),
                          itemBuilder: (_, idx) {
                            final e = logs[idx];
                            return Row(
                              children: [
                                SizedBox(
                                  width: 132,
                                  child: Text(
                                    formatLocalDateTime(e.timeUtcMs),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: NebulaColors.textMuted,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: NebulaColors.selectedTint,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    e.action,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: NebulaColors.cobalt,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    e.summary,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ),
                              ],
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
  }
}
