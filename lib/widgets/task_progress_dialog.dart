import 'package:flutter/material.dart';

import '../theme/nebula_theme.dart';

/// 耗时任务模态进度条状态（用于加密打包、解密恢复、导入扫描等）。
class TaskProgressState {
  const TaskProgressState({
    required this.title,
    required this.label,
    this.done = 0,
    this.total = 0,
    this.hint = '请稍候，操作完成前请勿关闭应用',
    this.icon = Icons.sync_rounded,
  });

  final String title;
  final String label;
  final int done;
  final int total;
  final String hint;
  final IconData icon;

  TaskProgressState copyWith({
    String? title,
    String? label,
    int? done,
    int? total,
    String? hint,
    IconData? icon,
  }) {
    return TaskProgressState(
      title: title ?? this.title,
      label: label ?? this.label,
      done: done ?? this.done,
      total: total ?? this.total,
      hint: hint ?? this.hint,
      icon: icon ?? this.icon,
    );
  }
}

/// 不可打断的实时任务进度弹窗：防止大文件读写、加解密或批量扫描时用户误以为卡死。
class TaskProgressModal extends StatelessWidget {
  const TaskProgressModal({super.key, required this.notifier});

  final ValueNotifier<TaskProgressState> notifier;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: ValueListenableBuilder<TaskProgressState>(
            valueListenable: notifier,
            builder: (context, state, _) {
              final ratio = state.total > 0
                  ? (state.done / state.total).clamp(0.0, 1.0)
                  : null;
              final pct = ratio != null ? (ratio * 100).round() : 0;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                        child: Icon(
                          state.icon,
                          size: 19,
                          color: NebulaColors.cobalt,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          state.title,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        state.total > 0 ? '$pct%' : '处理中',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: NebulaColors.cobalt,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 8,
                      backgroundColor: const Color(0xFFE5EEF9),
                      color: NebulaColors.cobalt,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: NebulaColors.textSecondary,
                          ),
                        ),
                      ),
                      if (state.total > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${state.done} / ${state.total}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: NebulaColors.textMuted,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    state.hint,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: NebulaColors.textMuted,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 弹出不可关闭的模态进度条执行异步耗时任务，结束后自动关闭弹窗。
Future<T> runWithTaskProgress<T>({
  required BuildContext context,
  required String initialTitle,
  required String initialLabel,
  int initialTotal = 0,
  String hint = '请稍候，操作完成前请勿关闭应用',
  IconData icon = Icons.sync_rounded,
  required Future<T> Function(
    void Function({
      String? title,
      int? done,
      int? total,
      String? label,
      String? hint,
    }) update,
  )
  task,
}) async {
  final notifier = ValueNotifier<TaskProgressState>(
    TaskProgressState(
      title: initialTitle,
      label: initialLabel,
      total: initialTotal,
      hint: hint,
      icon: icon,
    ),
  );
  final navigator = Navigator.of(context, rootNavigator: false);
  final dialogFuture = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: TaskProgressModal(notifier: notifier),
    ),
  );

  void update({
    String? title,
    int? done,
    int? total,
    String? label,
    String? hint,
  }) {
    notifier.value = notifier.value.copyWith(
      title: title,
      done: done,
      total: total,
      label: label,
      hint: hint,
    );
  }

  try {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return await task(update);
  } finally {
    if (navigator.mounted && navigator.canPop()) {
      navigator.pop();
    }
    await dialogFuture;
    notifier.dispose();
  }
}
