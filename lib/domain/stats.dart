import 'models.dart';

/// 自然年「本年度更新」统计引擎。
///
/// 规则（对齐用户明确要求）：
/// - “本年度”指本地时区的自然年：当年 1 月 1 日 00:00:00 至 12 月 31 日 23:59:59.999；
/// - 绝非“上次更新时间加 365 天”的滚动窗口；
/// - 数据库存储 UTC 毫秒时间戳，统计前统一转换为本地时间，避免 1 月 1 日 00:00–08:00 误算入上一年；
/// - 依据为 `SubmissionRecord`（成功提交详表记录），导入名单/调整归属/恢复旧版本不触发本年度更新。

/// 判断给定的 UTC 毫秒时间戳，在本地时区下是否落在 [calendarYear] 自然年内。
bool isUtcTimestampInLocalCalendarYear(
  int utcMs,
  int calendarYear, {
  Duration? localOffsetOverride,
}) {
  final utc = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true);
  final local = localOffsetOverride != null
      ? utc.add(localOffsetOverride)
      : utc.toLocal();
  return local.year == calendarYear;
}

/// 筛选出在指定自然年内存在至少一条提交记录的人员身份证号集合。
Set<String> findUpdatedPeopleInYear(
  Iterable<SubmissionRecord> submissions,
  int calendarYear, {
  Duration? localOffsetOverride,
}) {
  final updated = <String>{};
  for (final sub in submissions) {
    if (isUtcTimestampInLocalCalendarYear(
      sub.receivedAtUtcMs,
      calendarYear,
      localOffsetOverride: localOffsetOverride,
    )) {
      updated.add(sub.number);
    }
  }
  return updated;
}

/// 计算顶部 4 张统计卡片数据：档案总数、已归档、待补详表、本年度更新。
ArchiveStats computeArchiveStats({
  required Iterable<PersonRecord> people,
  required Iterable<SubmissionRecord> submissions,
  DateTime? nowLocal,
  Duration? localOffsetOverride,
}) {
  final currentYear = (nowLocal ?? DateTime.now()).year;
  final updatedSet = findUpdatedPeopleInYear(
    submissions,
    currentYear,
    localOffsetOverride: localOffsetOverride,
  );

  var total = 0;
  var archived = 0;
  var pending = 0;
  var updatedThisYear = 0;

  for (final person in people) {
    total++;
    if (person.isArchived) {
      archived++;
    } else {
      pending++;
    }
    if (updatedSet.contains(person.number)) {
      updatedThisYear++;
    }
  }

  return ArchiveStats(
    totalCount: total,
    archivedCount: archived,
    pendingCount: pending,
    updatedThisYearCount: updatedThisYear,
    calendarYear: currentYear,
  );
}
