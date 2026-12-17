/// 必填项规则模型与默认配置。
///
/// 支持规则版本号与年度标识，管理版修改后可导出配置包（组织机构 + 必填规则）
/// 分发给离线用户版，确保各端进度计算口径完全一致。
class RequiredRules {
  const RequiredRules({
    required this.version,
    required this.year,
    required this.personInfoFields,
    required this.requiredSections,
  });

  final String version;
  final int year;

  /// 基本情况（PersonInfo）中要求必填的字段 key 列表
  final List<String> personInfoFields;

  /// 其余 31 个章节中要求必填（有记录或勾选“无此情况”）的章节 key 列表
  final List<String> requiredSections;

  int get totalRequiredCount =>
      personInfoFields.length + requiredSections.length;

  /// 默认内置必填规则（对齐实施方案 3.2）
  static RequiredRules defaults({int? year}) {
    final targetYear = year ?? DateTime.now().year;
    return RequiredRules(
      version: 'v$targetYear.1',
      year: targetYear,
      personInfoFields: const [
        'name',
        'idCardType',
        'idCard',
        'sex',
        'birth',
        'nation',
        'origin',
        'politicalVisage',
        'parentBranchName',
        'lzBranchName',
        'job',
        'rank',
        'mobilePhone',
      ],
      requiredSections: const [
        'ResumeInfo',
        'FamilyInfo',
        'MarriageInfo',
        'YearCheckInfo',
        'PayInfo',
        'FamilyHouse',
        'FamilyCar',
        'LeaderReportOnWorkAndMorality',
      ],
    );
  }

  RequiredRules copyWith({
    String? version,
    int? year,
    List<String>? personInfoFields,
    List<String>? requiredSections,
  }) {
    return RequiredRules(
      version: version ?? this.version,
      year: year ?? this.year,
      personInfoFields: personInfoFields ?? List.of(this.personInfoFields),
      requiredSections: requiredSections ?? List.of(this.requiredSections),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'year': year,
    'personInfoFields': personInfoFields,
    'requiredSections': requiredSections,
  };

  factory RequiredRules.fromJson(Map<String, dynamic> json) {
    return RequiredRules(
      version: (json['version'] ?? 'v1').toString(),
      year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
      personInfoFields: ((json['personInfoFields'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      requiredSections: ((json['requiredSections'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}
