// 档案日期展示规范化：所有完整年月日统一按 YYYY-MM-DD 显示。

final RegExp _fullDatePattern = RegExp(
  r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[ T]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?$'
  r'|^(\d{4})年(\d{1,2})月(\d{1,2})日?$'
  r'|^(\d{4})(\d{2})(\d{2})$',
);

final RegExp _yearMonthCompactPattern = RegExp(r'^(\d{4})(\d{2})$');

/// 将档案字段中的日期统一规范为 `YYYY-MM-DD` 格式显示。
///
/// 支持 `20111101`、`2011-11-1`、`2011/11/01`、`2011.11.01`、`2011年11月1日`
/// 及 ISO 时间戳等常见格式；对于 `至今`、纯年份（如 `2022`）或 `YYYY-MM`（如 `1984-06`）则保持合理原样。
String displayArchiveDate(String label, dynamic value) {
  if (value == null) return '';
  final text = value.toString().trim();
  if (text.isEmpty) return '';
  if (!label.contains('时间') && !label.contains('日期') && !label.contains('年月')) {
    return text;
  }
  if (label.contains('更新时间') ||
      label.contains('创建时间') ||
      label.contains('导入时间') ||
      label.contains('操作时间')) {
    return text;
  }
  final match = _fullDatePattern.firstMatch(text);
  if (match != null) {
    final y = int.parse((match.group(1) ?? match.group(4) ?? match.group(7))!);
    final m = int.parse((match.group(2) ?? match.group(5) ?? match.group(8))!);
    final d = int.parse((match.group(3) ?? match.group(6) ?? match.group(9))!);
    final parsed = DateTime(y, m, d);
    if (parsed.year == y && parsed.month == m && parsed.day == d) {
      return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
    }
    return text;
  }
  final ymMatch = _yearMonthCompactPattern.firstMatch(text);
  if (ymMatch != null) {
    final y = int.parse(ymMatch.group(1)!);
    final m = int.parse(ymMatch.group(2)!);
    if (y >= 1900 && y <= 2100 && m >= 1 && m <= 12) {
      return '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}';
    }
  }
  return text;
}

/// 将 UTC 毫秒时间戳格式化为本地日期（YYYY-MM-DD）。
String formatLocalDate(int? utcMs) {
  if (utcMs == null) return '—';
  final local = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// 将 UTC 毫秒时间戳格式化为本地日期时间（YYYY-MM-DD HH:mm）。
String formatLocalDateTime(int? utcMs) {
  if (utcMs == null) return '—';
  final local = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true).toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}
