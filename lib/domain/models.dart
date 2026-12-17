// 领域核心数据结构（纯 Dart，不依赖 Flutter）。
// 数据字段名与 1.1.0 数据包（PersonInfo / FamilyInfo 等）保持兼容，
// 阶段二替换为 SQLite / SQLCipher 时模型无需变更。

class OrgNode {
  const OrgNode({
    required this.code,
    required this.name,
    required this.type,
    this.children = const [],
  });

  final String code;
  final String name;

  /// 'group' | 'unit' | 'dept'
  final String type;
  final List<OrgNode> children;

  Map<String, dynamic> toJson() => {
    'innerCode': code,
    'branchName': name,
    'branchType': type,
    'children': children.map((c) => c.toJson()).toList(),
  };

  factory OrgNode.fromJson(Map<String, dynamic> json) {
    final rawChildren = (json['children'] as List?) ?? const [];
    return OrgNode(
      code: (json['innerCode'] ?? json['id'] ?? '').toString(),
      name: (json['branchName'] ?? json['name'] ?? json['label'] ?? '组织机构')
          .toString(),
      type: (json['branchType'] ?? '').toString(),
      children: rawChildren
          .whereType<Map>()
          .map((e) => OrgNode.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class VersionRecord {
  const VersionRecord({
    required this.id,
    required this.number,
    required this.digest,
    required this.body,
    required this.source,
    required this.receivedAtUtcMs,
  });

  final int id;
  final String number;
  final String digest;
  final Map<String, dynamic> body;
  final String source;

  /// UTC 毫秒时间戳，展示与自然年统计时统一转为本地时间。
  final int receivedAtUtcMs;
}

/// 每次成功导入详表或档案包生成一条提交事件（即使与当前版本内容一致去重，也会记录）。
/// 作为自然年「本年度更新」的唯一统计依据。
class SubmissionRecord {
  const SubmissionRecord({
    required this.id,
    required this.number,
    required this.versionId,
    required this.source,
    required this.receivedAtUtcMs,
  });

  final int id;
  final String number;
  final int versionId;
  final String source;

  /// UTC 毫秒时间戳
  final int receivedAtUtcMs;
}

/// 人物主档（名单 + 当前状态 + 预计算进度）
class PersonRecord {
  const PersonRecord({
    required this.number,
    required this.name,
    required this.unit,
    required this.department,
    required this.job,
    required this.rank,
    this.currentVersionId,
    this.orgCode,
    this.assignedOrgCode,
    this.rosterDetails = const {},
    this.rosterRegistered = true,
    this.progress = 0,
    this.rulesVersion = '',
    this.lastUpdatedUtcMs,
    this.lastSubmissionUtcMs,
  });

  final String number;
  final String name;
  final String unit;
  final String department;
  final String job;
  final String rank;
  final int? currentVersionId;
  final String? orgCode;
  final String? assignedOrgCode;
  final Map<String, dynamic> rosterDetails;

  /// 是否已在人员名单中登记（false 表示仅通过详表自动建档，供人工核对）
  final bool rosterRegistered;

  /// 预计算的必填项填报进度（0–100）；待补详表时为 0
  final int progress;

  /// 计算当前进度所用的规则版本号
  final String rulesVersion;

  /// 最近一次档案/名单变更时间（UTC 毫秒）
  final int? lastUpdatedUtcMs;

  /// 最近一次有效提交详表时间（UTC 毫秒）
  final int? lastSubmissionUtcMs;

  bool get isArchived => currentVersionId != null;

  PersonRecord copyWith({
    String? name,
    String? unit,
    String? department,
    String? job,
    String? rank,
    int? currentVersionId,
    bool clearCurrentVersion = false,
    String? orgCode,
    bool clearOrgCode = false,
    String? assignedOrgCode,
    bool clearAssignedOrgCode = false,
    Map<String, dynamic>? rosterDetails,
    bool? rosterRegistered,
    int? progress,
    String? rulesVersion,
    int? lastUpdatedUtcMs,
    int? lastSubmissionUtcMs,
  }) {
    return PersonRecord(
      number: number,
      name: name ?? this.name,
      unit: unit ?? this.unit,
      department: department ?? this.department,
      job: job ?? this.job,
      rank: rank ?? this.rank,
      currentVersionId: clearCurrentVersion
          ? null
          : (currentVersionId ?? this.currentVersionId),
      orgCode: clearOrgCode ? null : (orgCode ?? this.orgCode),
      assignedOrgCode: clearAssignedOrgCode
          ? null
          : (assignedOrgCode ?? this.assignedOrgCode),
      rosterDetails: rosterDetails ?? this.rosterDetails,
      rosterRegistered: rosterRegistered ?? this.rosterRegistered,
      progress: progress ?? this.progress,
      rulesVersion: rulesVersion ?? this.rulesVersion,
      lastUpdatedUtcMs: lastUpdatedUtcMs ?? this.lastUpdatedUtcMs,
      lastSubmissionUtcMs: lastSubmissionUtcMs ?? this.lastSubmissionUtcMs,
    );
  }
}

/// 顶部 4 张统计卡片汇总结果
class ArchiveStats {
  const ArchiveStats({
    required this.totalCount,
    required this.archivedCount,
    required this.pendingCount,
    required this.updatedThisYearCount,
    required this.calendarYear,
  });

  final int totalCount;
  final int archivedCount;
  final int pendingCount;
  final int updatedThisYearCount;
  final int calendarYear;

  /// 全年更新率（本年度已更新档案数 / 总档案数，总数为 0 时为 0）。
  double get annualUpdateRate =>
      totalCount <= 0 ? 0.0 : updatedThisYearCount / totalCount;

  /// 全年更新率百分比文本（保留 1 位小数，如 `75.0%`）。
  String get annualUpdateRateText =>
      '${(annualUpdateRate * 100).toStringAsFixed(1)}%';
}

/// 亲属关系网络节点
class KinshipNode {
  const KinshipNode({
    required this.key,
    required this.name,
    required this.depth,
    required this.hasProfile,
    this.highlightRank,
    this.person,
    this.declarations = const [],
  });

  /// 有效身份证号，或无有效身份证时的合成标识 `unverified:<owner>:<idx>`
  final String key;
  final String name;
  final int depth;
  final bool hasProfile;
  final String? highlightRank;
  final PersonRecord? person;
  final List<KinshipDeclaration> declarations;

  bool get isVerifiedId => !key.startsWith('unverified:');
}

class KinshipDeclaration {
  const KinshipDeclaration({
    required this.ownerName,
    required this.source,
    required this.entry,
  });

  final String ownerName;
  final String source;
  final Map<String, dynamic> entry;
}

/// 亲属关系网络有向边
class KinshipEdge {
  const KinshipEdge({
    required this.ownerKey,
    required this.relativeKey,
    required this.relation,
    required this.reportedName,
    required this.reportedJob,
    required this.reportedRank,
    required this.source,
    required this.direction,
    required this.rosterName,
    required this.rosterJob,
    required this.rosterRank,
  });

  final String ownerKey;
  final String relativeKey;
  final String relation;
  final String reportedName;
  final String reportedJob;
  final String reportedRank;
  final String source;

  /// '顺查' | '反查'
  final String direction;
  final String rosterName;
  final String rosterJob;
  final String rosterRank;
}

class KinshipGraph {
  const KinshipGraph({
    required this.rootKey,
    required this.nodes,
    required this.edges,
    required this.complete,
  });

  final String rootKey;
  final Map<String, KinshipNode> nodes;
  final List<KinshipEdge> edges;
  final bool complete;
}

/// 导入逐条结果（成功 / 失败与详细说明）
class ImportOutcome {
  const ImportOutcome({required this.success, required this.message});

  final bool success;
  final String message;
}

/// 脱敏操作留痕日志（严禁包含身份证号、手机号、住址等敏感原文）
class EventLogEntry {
  const EventLogEntry({
    required this.id,
    required this.timeUtcMs,
    required this.action,
    required this.summary,
    required this.result,
  });

  final int id;
  final int timeUtcMs;
  final String action;
  final String summary;
  final String result;
}

/// 人工指定的「填写单位/机构名 → 组织树目标节点」持久化映射记忆。
class OrgNameMapping {
  const OrgNameMapping({
    required this.rawName,
    required this.normalizedKey,
    required this.orgCode,
    required this.updatedAtUtcMs,
  });

  final String rawName;
  final String normalizedKey;
  final String orgCode;
  final int updatedAtUtcMs;

  Map<String, dynamic> toJson() => {
    'rawName': rawName,
    'normalizedKey': normalizedKey,
    'orgCode': orgCode,
    'updatedAtUtcMs': updatedAtUtcMs,
  };

  factory OrgNameMapping.fromJson(Map<String, dynamic> json) {
    return OrgNameMapping(
      rawName: (json['rawName'] ?? '').toString(),
      normalizedKey: (json['normalizedKey'] ?? '').toString(),
      orgCode: (json['orgCode'] ?? '').toString(),
      updatedAtUtcMs: (json['updatedAtUtcMs'] as num?)?.toInt() ?? 0,
    );
  }
}
