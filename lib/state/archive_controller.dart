import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../codec/backup_codec.dart';
import '../codec/excel_codec.dart';
import '../codec/legacy_package_codec.dart';
import '../config/edition.dart';
import '../config/required_rules.dart';
import '../data/archive_repository.dart';
import '../data/demo_archive_repository.dart';
import '../data/local_file_io.dart';
import '../domain/models.dart';
import '../domain/organization.dart';
import '../domain/stats.dart';

/// 档案列表分页每页可选显示数量。
const List<int> kArchivePageSizeOptions = [10, 20, 50, 100, 200];

enum ArchiveFilterFlag {
  all,
  archived,
  pending,
  updatedThisYear,
  notUpdatedThisYear,
  unregisteredRoster,
  unassigned,
}

/// 同名村委会/机构歧义记录（供批后集中弹窗由用户勾选确认归属）。
class AmbiguousOrgMatch {
  const AmbiguousOrgMatch({
    required this.person,
    required this.candidateCodes,
  });

  final PersonRecord person;
  final List<String> candidateCodes;
}

/// 未归属/歧义人员及其同名候选节点。
class UnassignedOrgMember {
  const UnassignedOrgMember({
    required this.person,
    this.candidateCodes = const [],
  });

  final PersonRecord person;
  final List<String> candidateCodes;
}

/// 按填写单位名称聚合的未归属人员分组。
class UnassignedOrgGroup {
  const UnassignedOrgGroup({
    required this.rawUnitName,
    required this.normalizedKey,
    required this.members,
    this.sharedCandidates = const [],
  });

  final String rawUnitName;
  final String normalizedKey;
  final List<UnassignedOrgMember> members;
  final List<String> sharedCandidates;

  bool get hasCandidates => sharedCandidates.isNotEmpty;
}

Uint8List _encodeBackupIsolate((Map<String, dynamic>, String) args) {
  return encodeEncryptedBackup(args.$1, args.$2);
}

Map<String, dynamic> _decodeBackupIsolate((Uint8List, String) args) {
  return decodeEncryptedBackup(args.$1, args.$2);
}

/// 单位汇聚工作区状态控制器。
///
/// 内置编译期 + 运行时双重权限守卫：用户版禁止编辑单位档案内容与修改必填规则。
class ArchiveController extends ChangeNotifier {
  ArchiveController(
    this._repository, {
    bool? allowEditOverride,
    bool? allowRuleConfigOverride,
    bool? allowManageOrgOverride,
    bool? allowKinshipStarOverride,
  }) : canEditUnitArchive = allowEditOverride ?? kCanEditUnitArchive,
       canConfigureRequiredRules =
           allowRuleConfigOverride ?? kCanConfigureRequiredRules,
       canManageOrganization =
           allowManageOrgOverride ??
           allowRuleConfigOverride ??
           kCanManageOrganization,
       canViewKinshipStar =
           allowKinshipStarOverride ??
           allowEditOverride ??
           kCanViewKinshipStar;

  final ArchiveRepository _repository;
  final bool canEditUnitArchive;
  final bool canConfigureRequiredRules;
  final bool canManageOrganization;
  final bool canViewKinshipStar;

  bool _loading = true;
  bool get loading => _loading;

  OrgNode? _orgRoot;
  OrgNode? get orgRoot => _orgRoot;

  OrganizationIndex _orgIndex = OrganizationIndex(null);
  OrganizationIndex get orgIndex => _orgIndex;

  RequiredRules _rules = RequiredRules.defaults();
  RequiredRules get rules => _rules;

  List<PersonRecord> _allPeople = const [];
  List<SubmissionRecord> _submissions = const [];
  List<OrgNameMapping> _orgMappings = const [];
  Set<String> _updatedThisYearNumbers = const {};

  List<OrgNameMapping> get orgMappings => List.unmodifiable(_orgMappings);
  Map<String, String> get orgMappingMap => {
    for (final m in _orgMappings) m.normalizedKey: m.orgCode,
  };
  int get unassignedCount => _allPeople.where((p) => p.orgCode == null).length;

  String _selectedOrgKey = 'all';
  String get selectedOrgKey => _selectedOrgKey;

  String _unitFilter = '';
  String get unitFilter => _unitFilter;

  String _searchQuery = '';
  String get searchQuery => _searchQuery;

  ArchiveFilterFlag _statusFilter = ArchiveFilterFlag.all;
  ArchiveFilterFlag get statusFilter => _statusFilter;

  final Set<String> _selectedNumbers = {};
  Set<String> get selectedNumbers => Set.unmodifiable(_selectedNumbers);

  int? _statYearOverride;
  int? get statYearOverride => _statYearOverride;
  int get currentYear => _statYearOverride ?? DateTime.now().year;

  int _pageSize = 20;
  int get pageSize => _pageSize;

  int _currentPage = 1;
  int get currentPage {
    final total = totalPages;
    if (_currentPage < 1) return 1;
    if (_currentPage > total) return total;
    return _currentPage;
  }

  int get totalFilteredCount => filteredPeople.length;
  int get totalPages {
    final count = totalFilteredCount;
    if (count == 0) return 1;
    return (count + _pageSize - 1) ~/ _pageSize;
  }

  int get pageStartIndex => (currentPage - 1) * _pageSize;

  List<PersonRecord> get pagedPeople {
    final all = filteredPeople;
    if (all.isEmpty) return const [];
    final start = pageStartIndex;
    if (start >= all.length) return const [];
    final end = (start + _pageSize) > all.length ? all.length : (start + _pageSize);
    return all.sublist(start, end);
  }

  List<String> get availableUnits {
    final units = _allPeople
        .map((p) => p.unit.trim())
        .where((u) => u.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return units;
  }

  List<PersonRecord> get filteredPeople {
    final q = _searchQuery.trim().toUpperCase();
    final subtree = (_selectedOrgKey != 'all' && _selectedOrgKey != 'unassigned')
        ? _orgIndex.subtree(_selectedOrgKey)
        : const <String>{};

    return _allPeople.where((person) {
      if (_selectedOrgKey == 'unassigned') {
        if (person.orgCode != null) return false;
      } else if (_selectedOrgKey != 'all') {
        if (person.orgCode == null || !subtree.contains(person.orgCode)) {
          return false;
        }
      }

      if (_unitFilter.isNotEmpty && person.unit != _unitFilter) {
        return false;
      }

      if (q.isNotEmpty) {
        final hit =
            person.name.toUpperCase().contains(q) ||
            person.number.toUpperCase().contains(q) ||
            person.unit.toUpperCase().contains(q) ||
            person.department.toUpperCase().contains(q);
        if (!hit) return false;
      }

      switch (_statusFilter) {
        case ArchiveFilterFlag.all:
          return true;
        case ArchiveFilterFlag.archived:
          return person.isArchived;
        case ArchiveFilterFlag.pending:
          return !person.isArchived;
        case ArchiveFilterFlag.updatedThisYear:
          return _updatedThisYearNumbers.contains(person.number);
        case ArchiveFilterFlag.notUpdatedThisYear:
          return !_updatedThisYearNumbers.contains(person.number);
        case ArchiveFilterFlag.unregisteredRoster:
          return !person.rosterRegistered;
        case ArchiveFilterFlag.unassigned:
          return person.orgCode == null;
      }
    }).toList();
  }

  ArchiveStats get stats {
    final scoped = _allPeople.where((person) {
      if (_selectedOrgKey == 'unassigned') return person.orgCode == null;
      if (_selectedOrgKey != 'all') {
        final subtree = _orgIndex.subtree(_selectedOrgKey);
        return person.orgCode != null && subtree.contains(person.orgCode);
      }
      return true;
    });
    return computeArchiveStats(
      people: scoped,
      submissions: _submissions,
      nowLocal: DateTime(currentYear, 6, 1),
    );
  }

  bool isUpdatedThisYear(String number) => _updatedThisYearNumbers.contains(number);

  Future<void> setStatYear(int? year) async {
    await _repository.saveStatYear(year);
    _statYearOverride = year;
    _updatedThisYearNumbers = findUpdatedPeopleInYear(_submissions, currentYear);
    notifyListeners();
  }

  Future<void> initialize() async {
    _loading = true;
    notifyListeners();
    try {
      await _reloadAll();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> _reloadAll() async {
    _orgRoot = await _repository.loadOrganization();
    _orgIndex = OrganizationIndex(_orgRoot);
    _orgMappings = await _repository.loadOrgMappings();
    _rules = await _repository.loadRequiredRules();
    _statYearOverride = await _repository.loadStatYear();
    _pageSize = await _repository.loadPageSize();
    _allPeople = await _repository.listPeople();
    _submissions = await _repository.listSubmissions();
    _updatedThisYearNumbers = findUpdatedPeopleInYear(_submissions, currentYear);
    final validNumbers = _allPeople.map((p) => p.number).toSet();
    _selectedNumbers.removeWhere((n) => !validNumbers.contains(n));
    _currentPage = currentPage;
  }

  Future<void> setPageSize(int size) async {
    final clamped = size.clamp(1, 500);
    await _repository.savePageSize(clamped);
    _pageSize = clamped;
    _currentPage = 1;
    notifyListeners();
  }

  void setPage(int page) {
    final target = page.clamp(1, totalPages);
    if (_currentPage == target) return;
    _currentPage = target;
    notifyListeners();
  }

  void selectOrg(String key) {
    if (_selectedOrgKey == key) return;
    _selectedOrgKey = key;
    _currentPage = 1;
    notifyListeners();
  }

  void setUnitFilter(String unit) {
    if (_unitFilter == unit) return;
    _unitFilter = unit;
    _currentPage = 1;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _currentPage = 1;
    notifyListeners();
  }

  void setStatusFilter(ArchiveFilterFlag flag) {
    if (_statusFilter == flag) return;
    _statusFilter = flag;
    _currentPage = 1;
    notifyListeners();
  }

  void toggleSelection(String number) {
    if (!_selectedNumbers.remove(number)) {
      _selectedNumbers.add(number);
    }
    notifyListeners();
  }

  void selectAllOnCurrentPage() {
    final pageNumbers = pagedPeople.map((p) => p.number).toSet();
    final allSelected =
        pageNumbers.isNotEmpty && pageNumbers.every(_selectedNumbers.contains);
    if (allSelected) {
      _selectedNumbers.removeAll(pageNumbers);
    } else {
      _selectedNumbers.addAll(pageNumbers);
    }
    notifyListeners();
  }

  void selectAllVisible() {
    final visible = filteredPeople.map((p) => p.number).toSet();
    final allSelected =
        visible.isNotEmpty && visible.every(_selectedNumbers.contains);
    if (allSelected) {
      _selectedNumbers.removeAll(visible);
    } else {
      _selectedNumbers.addAll(visible);
    }
    notifyListeners();
  }

  void clearSelection() {
    if (_selectedNumbers.isEmpty) return;
    _selectedNumbers.clear();
    notifyListeners();
  }

  Future<VersionRecord?> getCurrentVersion(String number) {
    return _repository.getCurrentVersion(number);
  }

  Future<List<VersionRecord>> getVersions(String number) {
    return _repository.listVersions(number);
  }

  /// 批量导入 Excel 人员名单（人员列表.xlsx）。
  Future<List<ImportOutcome>> importRosterFiles(
    List<PickedFilePayload> files,
  ) async {
    final outcomes = <ImportOutcome>[];
    for (final file in files) {
      try {
        final entries = parseRosterWorkbook(file.bytes);
        final res = await _repository.importRosterEntries(entries, file.name);
        outcomes.addAll(
          res.map(
            (o) => ImportOutcome(
              success: o.success,
              message: '${file.name} · ${o.message}',
            ),
          ),
        );
      } on FormatException catch (err) {
        outcomes.add(
          ImportOutcome(success: false, message: '${file.name} · ${err.message}'),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(success: false, message: '${file.name} · 导入异常：$err'),
        );
      }
    }
    await _reloadAll();
    notifyListeners();
    return outcomes;
  }

  /// 批量导入 Excel 个人详表（.xlsx）。
  Future<List<ImportOutcome>> importDetailFiles(
    List<PickedFilePayload> files,
  ) async {
    final outcomes = <ImportOutcome>[];
    for (final file in files) {
      try {
        final record = parseDetailWorkbook(file.bytes);
        final res = await _repository.importRecords(
          [record],
          file.name,
          createMissing: true,
        );
        outcomes.addAll(
          res.map(
            (o) => ImportOutcome(
              success: o.success,
              message: '${file.name} · ${o.message}',
            ),
          ),
        );
      } on FormatException catch (err) {
        outcomes.add(
          ImportOutcome(success: false, message: '${file.name} · ${err.message}'),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(success: false, message: '${file.name} · 导入异常：$err'),
        );
      }
    }
    await _reloadAll();
    notifyListeners();
    return outcomes;
  }

  /// 批量导入 1.1.0 档案包（.zip）。
  Future<List<ImportOutcome>> importLegacyPackageFiles(
    List<PickedFilePayload> files,
  ) async {
    final outcomes = <ImportOutcome>[];
    for (final file in files) {
      try {
        final decoded = decodeLegacyPackage(file.bytes);
        final records = extractLegacyPackageRecords(decoded);
        final res = await _repository.importRecords(
          records,
          file.name,
          createMissing: true,
        );
        outcomes.addAll(
          res.map(
            (o) => ImportOutcome(
              success: o.success,
              message: '${file.name} · ${o.message}',
            ),
          ),
        );
      } on FormatException catch (err) {
        outcomes.add(
          ImportOutcome(success: false, message: '${file.name} · ${err.message}'),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(success: false, message: '${file.name} · 导入异常：$err'),
        );
      }
    }
    await _reloadAll();
    notifyListeners();
    return outcomes;
  }

  /// 将个人填报草稿直接同步到单位汇聚端（自动完成组织匹配、版本归档与本年度更新记账）。
  Future<ImportOutcome> syncPersonDraftRecord(
    Map<String, dynamic> record, {
    String source = '个人填报直接同步',
  }) async {
    final res = await _repository.importRecords(
      [record],
      source,
      createMissing: true,
    );
    await _reloadAll();
    notifyListeners();
    if (res.isEmpty) {
      return const ImportOutcome(success: false, message: '未生成可同步的档案记录');
    }
    return res.first;
  }

  /// 统一智能导入：自动识别并按最优顺序分流处理（组织机构包 → 人员名单 → 个人详表 → 1.1.0 档案包）。
  ///
  /// 支持 [onProgress] 实时回报进度，每处理 1 份文件让出 UI 帧防界面假死。
  Future<List<ImportOutcome>> importSmartFiles(
    List<PickedFilePayload> files, {
    void Function(int completed, int total, String currentFile)? onProgress,
  }) async {
    final total = files.length;
    var processed = 0;
    Future<void> emitProgress(String label) async {
      onProgress?.call(processed, total, label);
      await Future<void>.delayed(Duration.zero);
    }

    final outcomes = <ImportOutcome>[];
    final orgZipFiles = <PickedFilePayload>[];
    final archiveZipFiles = <PickedFilePayload>[];
    final rosterXlsxFiles = <PickedFilePayload>[];
    final detailXlsxFiles = <PickedFilePayload>[];
    final unknownFiles = <PickedFilePayload>[];

    await emitProgress('正在识别 ${files.length} 个文件类型...');
    for (final file in files) {
      final lower = file.name.toLowerCase();
      if (lower.endsWith('.zip')) {
        try {
          decodeOrganizationPackage(file.bytes);
          orgZipFiles.add(file);
        } catch (_) {
          archiveZipFiles.add(file);
        }
      } else if (lower.endsWith('.xlsx')) {
        final kind = detectWorkbookKind(file.bytes);
        if (kind == 'roster') {
          rosterXlsxFiles.add(file);
        } else if (kind == 'detail') {
          detailXlsxFiles.add(file);
        } else {
          unknownFiles.add(file);
        }
      } else {
        unknownFiles.add(file);
      }
    }

    // 1. 若含组织机构包，优先更新机构树，确保后续建档自动归属到位
    for (final file in orgZipFiles) {
      await emitProgress('组织机构包：${file.name}');
      try {
        final root = decodeOrganizationPackage(file.bytes);
        await _repository.saveOrganization(root);
        final nodeCount = OrganizationIndex(root).nodeCount;
        outcomes.add(
          ImportOutcome(
            success: true,
            message: '[组织机构包] ${file.name} · 机构树已更新（$nodeCount 个节点）',
          ),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[组织机构包] ${file.name} · 导入失败：$err',
          ),
        );
      }
      processed++;
      await emitProgress(file.name);
    }

    // 2. 若含人员名单，先按名单建档
    for (final file in rosterXlsxFiles) {
      await emitProgress('人员列表：${file.name}');
      try {
        final entries = parseRosterWorkbook(file.bytes);
        final res = await _repository.importRosterEntries(entries, file.name);
        outcomes.addAll(
          res.map(
            (o) => ImportOutcome(
              success: o.success,
              message: '[人员列表] ${file.name} · ${o.message}',
            ),
          ),
        );
      } on FormatException catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[人员列表] ${file.name} · ${err.message}',
          ),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[人员列表] ${file.name} · 导入异常：$err',
          ),
        );
      }
      processed++;
      await emitProgress(file.name);
    }

    // 3. 个人详表直接建档并归档
    for (final file in detailXlsxFiles) {
      await emitProgress('个人详表：${file.name}');
      try {
        final record = parseDetailWorkbook(file.bytes);
        final res = await _repository.importRecords(
          [record],
          file.name,
          createMissing: true,
        );
        outcomes.addAll(
          res.map(
            (o) => ImportOutcome(
              success: o.success,
              message: '[个人详表] ${file.name} · ${o.message}',
            ),
          ),
        );
      } on FormatException catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[个人详表] ${file.name} · ${err.message}',
          ),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[个人详表] ${file.name} · 导入异常：$err',
          ),
        );
      }
      processed++;
      await emitProgress(file.name);
    }

    // 4. 1.1.0 档案包直接建档并归档
    for (final file in archiveZipFiles) {
      await emitProgress('档案包：${file.name}');
      try {
        final decoded = decodeLegacyPackage(file.bytes);
        final records = extractLegacyPackageRecords(decoded);
        final res = await _repository.importRecords(
          records,
          file.name,
          createMissing: true,
        );
        outcomes.addAll(
          res.map(
            (o) => ImportOutcome(
              success: o.success,
              message: '[档案包] ${file.name} · ${o.message}',
            ),
          ),
        );
      } on FormatException catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[档案包] ${file.name} · ${err.message}',
          ),
        );
      } catch (err) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '[档案包] ${file.name} · 导入异常：$err',
          ),
        );
      }
      processed++;
      await emitProgress(file.name);
    }

    for (final file in unknownFiles) {
      outcomes.add(
        ImportOutcome(
          success: false,
          message: '${file.name} · 未识别为人员列表、个人详表、1.1.0 档案包或组织机构包',
        ),
      );
      processed++;
      await emitProgress(file.name);
    }

    await _reloadAll();
    notifyListeners();
    return outcomes;
  }

  /// 按填写单位名称聚合当前所有未归属人员（含同名歧义与未自动匹配两类）。
  List<UnassignedOrgGroup> findUnassignedOrgGroups() {
    if (_orgRoot == null || _orgIndex.targets.isEmpty) return const [];
    final mapping = orgMappingMap;
    final grouped = <String, ({String displayName, List<UnassignedOrgMember> members})>{};

    for (final p in _allPeople) {
      if (p.orgCode != null) continue;
      final rawUnit = p.unit.trim().isNotEmpty
          ? p.unit.trim()
          : (p.department.trim().isNotEmpty ? p.department.trim() : '（未填写单位）');
      final groupKey =
          rawUnit == '（未填写单位）' ? '__empty__' : normalizeOrgName(rawUnit);

      final hints = <String>[
        (p.rosterDetails['address'] ?? '').toString(),
        (p.rosterDetails['originAddress'] ?? '').toString(),
        (p.rosterDetails['origin'] ?? '').toString(),
        (p.rosterDetails['birthplace'] ?? '').toString(),
      ];
      final res = _orgIndex.matchDetailed(
        p.unit,
        p.department,
        contextHints: hints,
        customMappings: mapping,
      );

      final bucket = grouped.putIfAbsent(
        groupKey,
        () => (displayName: rawUnit, members: <UnassignedOrgMember>[]),
      );
      bucket.members.add(
        UnassignedOrgMember(
          person: p,
          candidateCodes: res.ambiguousCandidates,
        ),
      );
    }

    final result = grouped.entries.map((entry) {
      final candidateSet = <String>{};
      for (final m in entry.value.members) {
        candidateSet.addAll(m.candidateCodes);
      }
      final shared = candidateSet.toList()
        ..sort(
          (a, b) => (_orgIndex.paths[a] ?? a).compareTo(_orgIndex.paths[b] ?? b),
        );
      return UnassignedOrgGroup(
        rawUnitName: entry.value.displayName,
        normalizedKey: entry.key == '__empty__' ? '' : entry.key,
        members: entry.value.members,
        sharedCandidates: shared,
      );
    }).toList();

    result.sort((a, b) {
      final countCmp = b.members.length.compareTo(a.members.length);
      if (countCmp != 0) return countCmp;
      return a.rawUnitName.compareTo(b.rawUnitName);
    });
    return result;
  }

  /// 批量提交按单位分组的人工归属结果，并可选记忆「填写单位名 → 组织节点」映射。
  Future<({int assignedCount, int savedMappingCount})> applyGroupedOrgAssignments({
    required Map<String, String> personAssignments,
    Map<String, String> unitMappingsToSave = const {},
  }) async {
    final byCode = <String, List<String>>{};
    for (final entry in personAssignments.entries) {
      if (!_orgIndex.targets.containsKey(entry.value)) continue;
      byCode.putIfAbsent(entry.value, () => []).add(entry.key);
    }

    var assignedCount = 0;
    for (final entry in byCode.entries) {
      final target = _orgIndex.targets[entry.key]!;
      await _repository.assignOrganization(
        numbers: entry.value,
        orgCode: entry.key,
        unit: target.unit,
        department: target.department,
      );
      assignedCount += entry.value.length;
    }

    var savedMappingCount = 0;
    if (unitMappingsToSave.isNotEmpty) {
      final validToSave = <String, String>{};
      for (final e in unitMappingsToSave.entries) {
        final raw = e.key.trim();
        final code = e.value.trim();
        if (raw.isEmpty ||
            raw == '（未填写单位）' ||
            isGenericOrgNodeName(raw) ||
            !_orgIndex.targets.containsKey(code)) {
          continue;
        }
        validToSave[raw] = code;
      }
      if (validToSave.isNotEmpty) {
        await _repository.saveOrgMappings(validToSave);
        savedMappingCount = validToSave.length;
      }
    }

    if (assignedCount > 0 || savedMappingCount > 0) {
      await _reloadAll();
      notifyListeners();
    }
    return (
      assignedCount: assignedCount,
      savedMappingCount: savedMappingCount,
    );
  }

  /// 删除单条组织名称人工映射记忆。
  Future<void> deleteOrgMapping(String normalizedKey) async {
    await _repository.deleteOrgMapping(normalizedKey);
    await _reloadAll();
    notifyListeners();
  }

  /// 检测当前库中未关联机构、但命中多个同名村委会/直属机构的歧义人员，供集中弹窗选择归属。
  List<AmbiguousOrgMatch> findAmbiguousOrgMatches() {
    if (_orgRoot == null) return const [];
    final mapping = orgMappingMap;
    final list = <AmbiguousOrgMatch>[];
    for (final p in _allPeople) {
      if (p.orgCode != null) continue;
      if (p.unit.trim().isEmpty && p.department.trim().isEmpty) continue;
      final hints = <String>[
        (p.rosterDetails['address'] ?? '').toString(),
        (p.rosterDetails['originAddress'] ?? '').toString(),
        (p.rosterDetails['origin'] ?? '').toString(),
        (p.rosterDetails['birthplace'] ?? '').toString(),
      ];
      final res = _orgIndex.matchDetailed(
        p.unit,
        p.department,
        contextHints: hints,
        customMappings: mapping,
      );
      if (res.isAmbiguous) {
        list.add(
          AmbiguousOrgMatch(
            person: p,
            candidateCodes: res.ambiguousCandidates,
          ),
        );
      }
    }
    return list;
  }

  /// 批量按人员身份证号指定各自目标机构（用于同名村委会批后集中确认）。
  Future<int> assignOrganizationsBatch(Map<String, String> numberToOrgCode) async {
    var updated = 0;
    for (final entry in numberToOrgCode.entries) {
      final target = _orgIndex.targets[entry.value];
      if (target == null) continue;
      await _repository.assignOrganization(
        numbers: [entry.key],
        orgCode: entry.value,
        unit: target.unit,
        department: target.department,
      );
      updated++;
    }
    if (updated > 0) {
      await _reloadAll();
      notifyListeners();
    }
    return updated;
  }

  /// 一键导入整个文件夹内的档案文件（复用统一智能导入引擎）。
  Future<List<ImportOutcome>> importDirectoryFiles(
    List<PickedFilePayload> files,
  ) => importSmartFiles(files);

  /// 统计当前库中归属到 [code] 及其所有子孙节点下的人员总数。
  int countPeopleInOrgSubtree(String code) {
    if (_orgRoot == null) return 0;
    final sub = _orgIndex.subtree(code);
    return countPeopleInOrgCodes(sub);
  }

  /// 统计当前库中 `orgCode` 属于指定编码集合的人员总数。
  int countPeopleInOrgCodes(Set<String> codes) {
    if (codes.isEmpty) return 0;
    return _allPeople
        .where((p) => p.orgCode != null && codes.contains(p.orgCode))
        .length;
  }

  /// [仅管理版] 保存维护后的组织机构树（同步节点改名、删除节点转未归属、未归属重跑自动匹配）。
  Future<void> saveManagedOrganization(
    OrgNode? nextRoot, {
    Set<String> deletedCodes = const {},
    void Function(int done, int total, String label)? onProgress,
  }) async {
    if (!canManageOrganization) {
      throw StateError('当前为用户只读版，禁止修改组织机构树');
    }
    onProgress?.call(1, 3, '正在保存组织机构树并同步人员归属...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _repository.saveOrganization(nextRoot, deletedCodes: deletedCodes);
    onProgress?.call(2, 3, '正在重算进度与刷新档案视图...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _reloadAll();
    if (_selectedOrgKey != 'all' &&
        _selectedOrgKey != 'unassigned' &&
        !_orgIndex.labels.containsKey(_selectedOrgKey)) {
      _selectedOrgKey = 'all';
    }
    onProgress?.call(3, 3, '组织架构维护完成');
    notifyListeners();
  }

  /// [仅管理版] 导出当前或草稿组织机构树为 1.1.0 兼容 `.zip` 机构包字节流。
  Uint8List exportOrganizationPackageBytes({OrgNode? treeOverride}) {
    if (!canManageOrganization) {
      throw StateError('当前为用户只读版，禁止导出组织机构包');
    }
    final target = treeOverride ?? _orgRoot;
    if (target == null) {
      throw StateError('当前尚无组织机构树，请先创建顶级组织');
    }
    return encodeOrganizationPackage(target);
  }

  /// 导入组织机构包（《当前部门.zip》），支持「增量合并」或「完全覆盖」。
  Future<int> importOrganizationPackageBytes(
    Uint8List bytes, {
    OrgImportMode mode = OrgImportMode.replace,
    void Function(int done, int total, String label)? onProgress,
  }) async {
    onProgress?.call(1, 3, '正在解析组织机构包...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    final incoming = decodeOrganizationPackage(bytes);
    final finalRoot = (mode == OrgImportMode.merge && _orgRoot != null)
        ? mergeOrganizationTrees(_orgRoot!, incoming)
        : incoming;
    onProgress?.call(
      2,
      3,
      mode == OrgImportMode.merge && _orgRoot != null
          ? '正在增量合并机构树并重匹配全库人员归属...'
          : '正在更新机构树并重匹配全库人员归属...',
    );
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _repository.saveOrganization(finalRoot);
    onProgress?.call(3, 3, '正在刷新工作区视图...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _reloadAll();
    _selectedOrgKey = 'all';
    notifyListeners();
    return _orgIndex.nodeCount;
  }

  /// 导出所选人员当前生效详表为严格兼容内网 1.1.0 单机版的 `.zip` 档案包字节。
  Future<Uint8List> exportCurrentPersonPackageBytes(String number) async {
    final person = _allPeople.where((p) => p.number == number).firstOrNull;
    final current = await _repository.getCurrentVersion(number);
    if (person == null || current == null) {
      throw StateError('所选人员暂无已归档的个人详表');
    }
    final record = Map<String, dynamic>.from(current.body);
    final rawInfo = record['PersonInfo'] is Map
        ? Map<String, dynamic>.from(record['PersonInfo'] as Map)
        : <String, dynamic>{};
    record['PersonInfo'] = {
      ...person.rosterDetails,
      ...rawInfo,
      'name': person.name,
      'idCard': person.number,
      'parentBranchName': person.unit,
      'lzBranchName': person.department,
      'job': person.job,
      'rank': person.rank,
    };
    final normalized = normalizeRecordForIntranetExport(
      record,
      orgCode: person.orgCode,
      orgIndex: _orgIndex,
    );
    return encodeLegacyPackage([normalized]);
  }

  /// 导出加密整库备份（.lzdb），在后台 Isolate 中执行 Scrypt + AES-256-GCM 防止卡顿。
  Future<Uint8List> exportEncryptedBackupBytes(
    String password, {
    void Function(int done, int total, String label)? onProgress,
  }) async {
    if (password.length < 12) {
      throw const FormatException('备份密码至少需要 12 个字符');
    }
    onProgress?.call(0, 3, '正在读取本地数据库快照（人员、版本、亲属索引与设置）...');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final snapshot = await _repository.createBackupSnapshot();
    onProgress?.call(1, 3, '正在后台执行 Scrypt + AES-256-GCM 加密打包...');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final bytes = await compute(_encodeBackupIsolate, (snapshot, password));
    onProgress?.call(3, 3, '加密打包完成，准备打开保存窗口...');
    return bytes;
  }

  /// 导入加密整库备份（.lzdb），兼容旧版 Python 3 表备份与新版 6 表备份。
  Future<void> importEncryptedBackupBytes(
    Uint8List bytes,
    String password, {
    void Function(int done, int total, String label)? onProgress,
  }) async {
    onProgress?.call(1, 3, '正在后台解密并校验备份文件完整性...');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final snapshot = await compute(_decodeBackupIsolate, (bytes, password));
    onProgress?.call(2, 3, '正在覆盖恢复本地数据库并校验外键与进度口径...');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await _repository.restoreBackupSnapshot(snapshot);
    onProgress?.call(3, 3, '正在刷新档案列表与亲属索引...');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await _reloadAll();
    _selectedOrgKey = 'all';
    notifyListeners();
  }

  /// 迁移旧版复现版 `archive.sqlite3` 文件。
  Future<int> migrateLegacySqliteFile(
    String legacyPath, {
    void Function(int done, int total, String label)? onProgress,
  }) async {
    onProgress?.call(1, 3, '正在读取旧版 SQLite 数据库并迁移记录...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    final count = await _repository.migrateLegacySqliteFile(legacyPath);
    onProgress?.call(2, 3, '正在重建亲属索引与进度口径...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _reloadAll();
    onProgress?.call(3, 3, '正在刷新档案列表...');
    _selectedOrgKey = 'all';
    notifyListeners();
    return count;
  }

  /// 查询脱敏操作留痕日志。
  Future<List<EventLogEntry>> listEventLogs({int limit = 200}) {
    return _repository.listEventLogs(limit: limit);
  }

  /// [仅管理版] 保存单位端对详表的编辑并生成新历史版本。
  Future<PersonRecord> saveEditedArchive({
    required String number,
    required Map<String, dynamic> body,
    String source = '管理端在线编辑',
  }) async {
    if (!canEditUnitArchive) {
      throw StateError('当前为用户只读版，禁止在单位端编辑档案内容');
    }
    final updated = await _repository.saveArchiveVersion(
      number: number,
      body: body,
      source: source,
    );
    await _reloadAll();
    notifyListeners();
    return updated;
  }

  /// [仅管理版] 更新必填项规则并重算全库进度。
  Future<void> updateRequiredRules(RequiredRules nextRules) async {
    if (!canConfigureRequiredRules) {
      throw StateError('当前为用户只读版，禁止修改必填项规则');
    }
    await _repository.saveRequiredRules(nextRules);
    await _reloadAll();
    notifyListeners();
  }

  /// [仅管理版] 导出配置包（组织机构 + 必填规则）。
  Future<Map<String, dynamic>> exportConfigBundle() async {
    if (!canConfigureRequiredRules) {
      throw StateError('当前为用户只读版，禁止导出配置包');
    }
    return _repository.exportConfigBundle();
  }

  /// 用户版与管理版均可导入配置包以同步规则与组织架构。
  Future<void> importConfigBundle(
    Map<String, dynamic> bundle, {
    void Function(int done, int total, String label)? onProgress,
  }) async {
    onProgress?.call(1, 2, '正在同步组织机构、映射记忆与必填项规则...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _repository.importConfigBundle(bundle);
    onProgress?.call(2, 2, '正在重算全库进度并刷新视图...');
    await Future<void>.delayed(const Duration(milliseconds: 16));
    await _reloadAll();
    notifyListeners();
  }

  Future<void> restoreVersion(String number, int versionId) async {
    await _repository.restoreVersion(number, versionId);
    await _reloadAll();
    notifyListeners();
  }

  Future<void> assignSelectedOrganization(String targetCode) async {
    final target = _orgIndex.targets[targetCode];
    if (target == null) {
      throw StateError('目标机构不存在');
    }
    await _repository.assignOrganization(
      numbers: _selectedNumbers.toList(),
      orgCode: targetCode,
      unit: target.unit,
      department: target.department,
    );
    await _reloadAll();
    _selectedOrgKey = targetCode;
    _selectedNumbers.clear();
    notifyListeners();
  }

  Future<void> deleteSelectedArchives() async {
    if (_selectedNumbers.isEmpty) return;
    await _repository.deleteArchives(_selectedNumbers.toList());
    _selectedNumbers.clear();
    await _reloadAll();
    notifyListeners();
  }

  /// 亲属双向追查网络（SQLite 仓储自动走 relation 索引表）。
  Future<KinshipGraph> buildKinshipFor(String number, {int? edgeLimit}) {
    if (!canViewKinshipStar) {
      throw StateError('当前为用户版，不支持亲属星图功能');
    }
    return _repository.buildKinshipGraph(number, edgeLimit: edgeLimit);
  }

  /// 一键载入纯合成演示样本（48 人、组织机构树与多层跨据点亲属星图），便于在空库中体验全部功能。
  Future<int> loadDemoSampleData() async {
    final demo = DemoArchiveRepository();
    final snapshot = await demo.createBackupSnapshot();
    await _repository.restoreBackupSnapshot(snapshot);
    await _reloadAll();
    _selectedOrgKey = 'all';
    _unitFilter = '';
    _searchQuery = '';
    _statusFilter = ArchiveFilterFlag.all;
    _currentPage = 1;
    _selectedNumbers.clear();
    notifyListeners();
    return _allPeople.length;
  }
}
