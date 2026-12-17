import '../config/required_rules.dart';
import '../config/sections.dart';
import 'identity.dart';
import 'kinship.dart';

/// 将人员主档核心信息与扩展详表字段合并到详表记录中（仅补齐 `PersonInfo` 中空缺字段），
/// 确保档案列表缓存的 `person.progress` 与详表弹窗展示的完成度采用完全相同的计算口径。
Map<String, dynamic> mergeArchiveRecordWithPerson({
  required Map<String, dynamic> body,
  required String number,
  required String name,
  required String unit,
  required String department,
  required String job,
  required String rank,
  Map<String, dynamic> rosterDetails = const {},
}) {
  final mergedBody = Map<String, dynamic>.from(body);
  final rawInfo = mergedBody['PersonInfo'];
  final info = rawInfo is Map
      ? Map<String, dynamic>.from(rawInfo)
      : <String, dynamic>{};

  void fillIfEmpty(String key, String value) {
    final trimmedVal = value.trim();
    if (trimmedVal.isEmpty || trimmedVal == '—') return;
    final cur = (info[key] ?? '').toString().trim();
    if (cur.isEmpty || cur == '—') {
      info[key] = trimmedVal;
    }
  }

  fillIfEmpty('name', name);
  fillIfEmpty('idCard', number);
  fillIfEmpty('parentBranchName', unit);
  fillIfEmpty('lzBranchName', department);
  fillIfEmpty('job', job);
  fillIfEmpty('rank', rank);
  fillIfEmpty('sex', extractSexFromIdCard(number));
  fillIfEmpty('birth', extractBirthFromIdCard(number));
  for (final kv in rosterDetails.entries) {
    fillIfEmpty(kv.key, (kv.value ?? '').toString());
  }
  for (final key in info.keys.toList()) {
    if (isPhoneFieldKeyOrLabel(key) && info[key] != null) {
      final cleaned = normalizePhoneNumber(info[key]);
      if (cleaned.isNotEmpty) info[key] = cleaned;
    }
  }

  mergedBody['PersonInfo'] = info;
  return mergedBody;
}

/// 章节“无此情况”兼容存储常量（保持 1.1.0 列表结构，与演示数据一致）。
const String kNoSituationText = '无此情况';

/// 章节导航树三态显示：
/// - [completed]：已填完/已完善（绿色点）
/// - [incompleteRequired]：必填未完善或存在业务联动缺失（红色点）
/// - [optionalEmpty]：选填且未填（浅灰点，保持原样）
enum SectionFillStatus {
  completed,
  incompleteRequired,
  optionalEmpty,
}

class ProgressBreakdown {
  const ProgressBreakdown({
    required this.percentage,
    required this.satisfiedCount,
    required this.totalRequiredCount,
    required this.missingPersonFields,
    required this.missingSections,
    required this.sectionCompleted,
    required this.sectionStatuses,
    required this.sectionIssues,
    required this.logicIssues,
  });

  final int percentage;
  final int satisfiedCount;
  final int totalRequiredCount;
  final List<String> missingPersonFields;
  final List<String> missingSections;

  /// 兼容旧调用：各章节是否已完善（等价于 `sectionStatuses[k] == SectionFillStatus.completed`）
  final Map<String, bool> sectionCompleted;

  /// 各章节三态展示（绿=已完善 / 红=必填或逻辑待完善 / 灰=选填未填）
  final Map<String, SectionFillStatus> sectionStatuses;

  /// 按章节归类的具体缺失说明（含必填缺字段、必填空章节、业务联动缺失）
  final Map<String, List<String>> sectionIssues;

  /// 全表所有业务联动约束缺失摘要（用于导入报告与总览提醒）
  final List<String> logicIssues;

  int get totalIssueSectionCount =>
      sectionStatuses.values.where((s) => s == SectionFillStatus.incompleteRequired).length;
}

/// 判断非基本情况章节是否已声明“无此情况”。
bool isSectionMarkedNone(dynamic sectionData) {
  if (sectionData is! List || sectionData.length != 1) return false;
  final first = sectionData.first;
  if (first is! Map) return false;
  final remark = (first['remark'] ?? first['content'] ?? '').toString().trim();
  return remark == kNoSituationText;
}

/// 判断单条章节记录是否包含实质内容（忽略 `_source` 元数据）。
bool _isNonEmptyRow(dynamic item) {
  if (item == null) return false;
  if (item is Map) {
    for (final entry in item.entries) {
      if (entry.key == '_source') continue;
      if (entry.value != null && entry.value.toString().trim().isNotEmpty) {
        return true;
      }
    }
    return false;
  }
  return item.toString().trim().isNotEmpty;
}

/// 判断任意章节是否已有有效内容（记录或“无此情况”）。
bool isSectionFilled(String sectionKey, Map<String, dynamic> record) {
  if (sectionKey == 'PersonInfo') {
    final info = record['PersonInfo'];
    if (info is! Map) return false;
    return info.values.any((v) => v != null && v.toString().trim().isNotEmpty);
  }
  final rows = record[sectionKey];
  if (rows is List) {
    return rows.any(_isNonEmptyRow);
  }
  return _isNonEmptyRow(rows);
}

bool _isSpouseRelation(String rel) {
  final r = normalizeRelation(rel);
  return r == '配偶' || r.contains('配偶') && !r.contains('子女') || r == '妻子' || r == '丈夫' || r == '妻' || r == '夫';
}

bool _isInLawRelation(String rel) {
  final r = normalizeRelation(rel);
  return r == '岳父母（公婆）' ||
      r.contains('岳父') ||
      r.contains('岳母') ||
      r.contains('公婆') ||
      r == '公公' ||
      r == '婆婆';
}

/// 评估跨章节业务联动约束（不阻断导入，但明确标记缺失项）。
Map<String, List<String>> _evaluateLogicConstraints(
  Map<String, dynamic> record,
  Map<String, dynamic> info,
) {
  final issues = <String, List<String>>{};
  void addIssue(String sectionKey, String message) {
    issues.putIfAbsent(sectionKey, () => []).add(message);
  }

  // 1. 政治面貌 ↔ 入党时间联动
  final politics = (info['politicalVisage'] ?? info['politics'] ?? '').toString().trim();
  final joinParty = (info['joinPartyTime'] ?? '').toString().trim();
  if ((politics == '中共党员' || politics == '中共预备党员') &&
      (joinParty.isEmpty || joinParty == '无')) {
    addIssue('PersonInfo', '政治面貌为「$politics」，请完善「入党时间」');
  }

  // 2. 婚姻状况 ↔ 家庭成员（配偶、岳父母/公婆）及本年度婚姻变化联动
  final rawMarriage = record['MarriageInfo'];
  var isMarried = false;
  var hasMarriageChangeMissing = false;
  if (rawMarriage is List && !isSectionMarkedNone(rawMarriage)) {
    String latestStatus = '';
    for (final row in rawMarriage.whereType<Map>()) {
      final status = (row['marriage'] ??
              row['oldMarriage'] ??
              row['当前婚姻状况'] ??
              '')
          .toString()
          .trim();
      final changeFlag =
          (row['changeFlag'] ?? row['本年度婚姻变化'] ?? '').toString().trim();
      final changeStatus =
          (row['changeStatus'] ?? row['变化状态'] ?? '').toString().trim();
      final changeTime =
          (row['changeTime'] ?? row['变化时间'] ?? '').toString().trim();

      if (status.isNotEmpty) latestStatus = status;
      if (changeStatus == '结婚' || changeStatus == '再婚') {
        latestStatus = '已婚';
      } else if (changeStatus == '离婚' || changeStatus == '丧偶') {
        latestStatus = changeStatus;
      }

      if (changeFlag == '有变化' &&
          (changeStatus.isEmpty || changeStatus == '无' || changeTime.isEmpty)) {
        hasMarriageChangeMissing = true;
      }
    }
    if (latestStatus == '已婚' || latestStatus == '再婚') {
      isMarried = true;
    }
  }

  if (hasMarriageChangeMissing) {
    addIssue('MarriageInfo', '本年度婚姻填报为「有变化」，请完善「变化状态」与「变化时间」');
  }

  if (isMarried) {
    final rawFamily = record['FamilyInfo'];
    var hasSpouse = false;
    var hasInLaws = false;
    if (rawFamily is List && !isSectionMarkedNone(rawFamily)) {
      for (final row in rawFamily.whereType<Map>()) {
        final rel = (row['relation'] ?? row['与本人关系'] ?? '').toString().trim();
        final name = (row['name'] ?? row['姓名'] ?? '').toString().trim();
        if (name.isEmpty || name == '无') continue;
        if (_isSpouseRelation(rel)) hasSpouse = true;
        if (_isInLawRelation(rel)) hasInLaws = true;
      }
    }
    if (!hasSpouse) {
      addIssue('FamilyInfo', '婚姻状况为「已婚」，须在家庭成员中完善「配偶」信息');
    }
    if (!hasInLaws) {
      addIssue('FamilyInfo', '婚姻状况为「已婚」，须在家庭成员中完善「岳父母（公婆）」信息');
    }
  }

  return issues;
}

/// 根据必填规则与业务联动约束计算档案详表的填报进度百分比、三态章节状态与缺失明细。
///
/// 当 [record] 为 null（待补详表）时，返回 0%。
ProgressBreakdown calculateProgress(
  Map<String, dynamic>? record,
  RequiredRules rules, {
  Iterable<String> allSectionKeys = const [],
}) {
  final keysToEvaluate = allSectionKeys.isNotEmpty
      ? allSectionKeys.toList()
      : kArchiveSections.map((s) => s.key).toList();
  final requiredSet = rules.requiredSections.toSet();
  final total = rules.totalRequiredCount;

  if (record == null) {
    final statuses = <String, SectionFillStatus>{};
    final issues = <String, List<String>>{};
    for (final k in keysToEvaluate) {
      final isReq = k == 'PersonInfo' || requiredSet.contains(k);
      statuses[k] = isReq
          ? SectionFillStatus.incompleteRequired
          : SectionFillStatus.optionalEmpty;
      if (isReq) {
        issues[k] = [k == 'PersonInfo' ? '尚未填报基本情况' : '必填章节尚未填报'];
      }
    }
    return ProgressBreakdown(
      percentage: 0,
      satisfiedCount: 0,
      totalRequiredCount: total,
      missingPersonFields: List.of(rules.personInfoFields),
      missingSections: List.of(rules.requiredSections),
      sectionCompleted: {for (final k in keysToEvaluate) k: false},
      sectionStatuses: statuses,
      sectionIssues: issues,
      logicIssues: const [],
    );
  }

  final rawInfo = record['PersonInfo'];
  final info = rawInfo is Map
      ? Map<String, dynamic>.from(rawInfo)
      : const <String, dynamic>{};

  // 先执行跨章节业务联动校验
  final logicBySection = _evaluateLogicConstraints(record, info);
  final allLogicIssues = [
    for (final list in logicBySection.values) ...list,
  ];

  var satisfied = 0;
  final missingFields = <String>[];
  for (final field in rules.personInfoFields) {
    final value = info[field];
    if (value != null && value.toString().trim().isNotEmpty) {
      satisfied++;
    } else {
      missingFields.add(field);
    }
  }

  final missingSections = <String>[];
  for (final sectionKey in rules.requiredSections) {
    final filled = isSectionFilled(sectionKey, record);
    final hasLogicGap = (logicBySection[sectionKey]?.isNotEmpty ?? false);
    if (filled && !hasLogicGap) {
      satisfied++;
    } else {
      missingSections.add(sectionKey);
    }
  }

  final sectionStatuses = <String, SectionFillStatus>{};
  final sectionCompleted = <String, bool>{};
  final sectionIssues = <String, List<String>>{};

  for (final key in keysToEvaluate) {
    final list = <String>[...(logicBySection[key] ?? const [])];
    if (key == 'PersonInfo') {
      if (missingFields.isNotEmpty) {
        final labels = missingFields
            .map((f) => kPersonInfoLabels[f] ?? f)
            .join('、');
        list.insert(0, '尚缺基本情况必填项：$labels');
      }
      if (list.isEmpty) {
        sectionStatuses[key] = SectionFillStatus.completed;
        sectionCompleted[key] = true;
      } else {
        sectionStatuses[key] = SectionFillStatus.incompleteRequired;
        sectionCompleted[key] = false;
        sectionIssues[key] = list;
      }
    } else {
      final filled = isSectionFilled(key, record);
      final isReq = requiredSet.contains(key);
      if (isReq && !filled) {
        list.insert(0, '必填章节尚未填报（如无相关情况可标记“无此情况”）');
      }
      if (list.isNotEmpty) {
        sectionStatuses[key] = SectionFillStatus.incompleteRequired;
        sectionCompleted[key] = false;
        sectionIssues[key] = list;
      } else if (filled) {
        sectionStatuses[key] = SectionFillStatus.completed;
        sectionCompleted[key] = true;
      } else {
        sectionStatuses[key] = SectionFillStatus.optionalEmpty;
        sectionCompleted[key] = false;
      }
    }
  }

  final pct = total == 0 ? 100 : ((satisfied / total) * 100).round().clamp(0, 100);
  return ProgressBreakdown(
    percentage: pct,
    satisfiedCount: satisfied,
    totalRequiredCount: total,
    missingPersonFields: missingFields,
    missingSections: missingSections,
    sectionCompleted: sectionCompleted,
    sectionStatuses: sectionStatuses,
    sectionIssues: sectionIssues,
    logicIssues: allLogicIssues,
  );
}
