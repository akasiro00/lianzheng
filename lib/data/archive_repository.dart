import '../codec/excel_codec.dart';
import '../config/required_rules.dart';
import '../domain/models.dart';

/// 档案数据异步仓储接口。
///
/// 阶段二由 [SqliteArchiveRepository]（Windows / Android 原生落盘）实现，
/// Web 预览与单元测试也可注入 [DemoArchiveRepository]。
abstract class ArchiveRepository {
  Future<OrgNode?> loadOrganization();
  Future<void> saveOrganization(
    OrgNode? root, {
    Set<String> deletedCodes = const {},
  });

  /// 组织机构人工映射记忆（填写名称 -> 组织节点编码）。
  Future<List<OrgNameMapping>> loadOrgMappings();
  Future<void> saveOrgMappings(Map<String, String> rawNameToOrgCode);
  Future<void> deleteOrgMapping(String normalizedKey);

  Future<RequiredRules> loadRequiredRules();
  Future<void> saveRequiredRules(RequiredRules rules);

  /// 自定义统计年度（返回 null 表示跟随系统当前自然年）。
  Future<int?> loadStatYear();
  Future<void> saveStatYear(int? year);

  /// 档案列表分页每页显示数量（默认 20）。
  Future<int> loadPageSize();
  Future<void> savePageSize(int pageSize);

  Future<List<PersonRecord>> listPeople();
  Future<List<SubmissionRecord>> listSubmissions();
  Future<List<VersionRecord>> listVersions(String number);
  Future<VersionRecord?> getCurrentVersion(String number);
  Future<Map<String, VersionRecord>> getAllCurrentVersions();

  /// 批量导入人员名单解析结果（同号不同名拦截、保留手动归属）。
  Future<List<ImportOutcome>> importRosterEntries(
    List<ParsedRosterEntry> entries,
    String sourceLabel,
  );

  /// 批量导入 1.1.0 档案包或 Excel 个人详表记录（SHA-256 去重 + 写入 submission 与亲属索引）。
  Future<List<ImportOutcome>> importRecords(
    List<Map<String, dynamic>> records,
    String sourceLabel, {
    bool createMissing = true,
    DateTime? timestampUtc,
  });

  /// 保存单位端编辑后的新详表版本，同时记入提交记录、更新亲属索引与进度。
  Future<PersonRecord> saveArchiveVersion({
    required String number,
    required Map<String, dynamic> body,
    required String source,
    DateTime? timestampUtc,
  });

  /// 恢复历史版本为当前生效版本（重建亲属索引，不新增本年度提交记录）。
  Future<PersonRecord> restoreVersion(String number, int versionId);

  /// 批量调整人员组织归属（不新增本年度提交记录）。
  Future<void> assignOrganization({
    required List<String> numbers,
    required String orgCode,
    required String unit,
    required String department,
  });

  /// 批量删除档案及关联历史版本与亲属索引。
  Future<void> deleteArchives(List<String> numbers);

  /// 规则变更后全量重算并持久化所有人的填报进度。
  Future<void> recalculateAllProgress(RequiredRules rules);

  /// 构建以 [rootNumber] 为中心的亲属双向追查网络（SQLite 版直接走 relation 索引表）。
  Future<KinshipGraph> buildKinshipGraph(String rootNumber, {int? edgeLimit});

  /// 个人填报草稿读写。
  Future<Map<String, dynamic>> loadDraft();
  Future<void> saveDraft(Map<String, dynamic> draft);

  /// 导出配置包（组织机构 + 必填规则 JSON）。
  Future<Map<String, dynamic>> exportConfigBundle();

  /// 导入配置包（更新组织机构与必填规则并重算全部进度）。
  Future<void> importConfigBundle(Map<String, dynamic> bundle);

  /// 导出整库快照（供 .lzdb 加密保存，兼容旧版与新版）。
  Future<Map<String, dynamic>> createBackupSnapshot();

  /// 从解密后的整库快照恢复（自动兼容旧版 Python 3 表快照与新版 6 表快照）。
  Future<void> restoreBackupSnapshot(Map<String, dynamic> snapshot);

  /// 从旧版复现版 `archive.sqlite3` 迁移数据，返回迁移人员数。
  Future<int> migrateLegacySqliteFile(String legacyDbPath);

  /// 脱敏操作留痕查询。
  Future<List<EventLogEntry>> listEventLogs({int limit = 200});

  /// 释放底层连接资源。
  Future<void> close();
}
