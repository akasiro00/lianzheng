// 正式 SQLite 离线持久化仓储。
// 实现实施方案 2.2 全部 6 张表（person / version / submission / relation / settings / event_log），
// 具备亲属关系索引查询、SHA-256 去重、自然年提交记录、脱敏留痕与旧版 archive.sqlite3 迁移。

import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import '../codec/excel_codec.dart';
import '../codec/legacy_package_codec.dart';
import '../config/required_rules.dart';
import '../domain/identity.dart';
import '../domain/kinship.dart';
import '../domain/models.dart';
import '../domain/organization.dart';
import '../domain/progress.dart';
import 'archive_repository.dart';

class SqliteArchiveRepository implements ArchiveRepository {
  static const String _kProgressCalcVersion = 'v2_merged_person';

  SqliteArchiveRepository._(this._db, this.dbPath) {
    _initSchema();
    _ensureProgressConsistency();
  }

  static bool _loaderConfigured = false;

  static void _ensureLinuxSqliteLoader() {
    if (_loaderConfigured) return;
    _loaderConfigured = true;
    if (!Platform.isLinux) return;
    open.overrideFor(OperatingSystem.linux, () {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = <String>[
        '$exeDir/lib/libsqlite3.so.0',
        '$exeDir/lib/libsqlite3.so',
        'libsqlite3.so.0',
        '/usr/lib/aarch64-linux-gnu/libsqlite3.so.0',
        '/lib/aarch64-linux-gnu/libsqlite3.so.0',
        '/usr/lib/x86_64-linux-gnu/libsqlite3.so.0',
        'libsqlite3.so',
      ];
      for (final candidate in candidates) {
        try {
          return DynamicLibrary.open(candidate);
        } catch (_) {
          continue;
        }
      }
      return DynamicLibrary.open('libsqlite3.so.0');
    });
  }

  /// 打开本地磁盘数据库文件。
  factory SqliteArchiveRepository.openFile(String path) {
    _ensureLinuxSqliteLoader();
    final db = sqlite3.open(path);
    return SqliteArchiveRepository._(db, path);
  }

  /// 打开内存数据库（用于单元测试与性能基准）。
  factory SqliteArchiveRepository.inMemory() {
    _ensureLinuxSqliteLoader();
    final db = sqlite3.openInMemory();
    return SqliteArchiveRepository._(db, ':memory:');
  }

  final Database _db;
  final String dbPath;

  void _initSchema() {
    _db.execute('PRAGMA foreign_keys = ON;');
    if (dbPath != ':memory:') {
      _db.execute('PRAGMA journal_mode = WAL;');
      _db.execute('PRAGMA synchronous = NORMAL;');
    }
    _db.execute('''
      CREATE TABLE IF NOT EXISTS person (
        number TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        unit TEXT NOT NULL DEFAULT '',
        department TEXT NOT NULL DEFAULT '',
        job TEXT NOT NULL DEFAULT '',
        rank TEXT NOT NULL DEFAULT '',
        roster_details TEXT NOT NULL DEFAULT '{}',
        current_version_id INTEGER,
        org_code TEXT,
        assigned_org_code TEXT,
        roster_registered INTEGER NOT NULL DEFAULT 1,
        progress INTEGER NOT NULL DEFAULT 0,
        rules_version TEXT NOT NULL DEFAULT '',
        last_updated_utc_ms INTEGER,
        last_submission_utc_ms INTEGER
      );

      CREATE TABLE IF NOT EXISTS version (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        number TEXT NOT NULL REFERENCES person(number) ON DELETE CASCADE,
        digest TEXT NOT NULL,
        body TEXT NOT NULL,
        source TEXT NOT NULL,
        received_at_utc_ms INTEGER NOT NULL,
        UNIQUE(number, digest)
      );

      CREATE TABLE IF NOT EXISTS submission (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        number TEXT NOT NULL REFERENCES person(number) ON DELETE CASCADE,
        version_id INTEGER NOT NULL REFERENCES version(id) ON DELETE CASCADE,
        source TEXT NOT NULL,
        received_at_utc_ms INTEGER NOT NULL
      );

      CREATE TABLE IF NOT EXISTS relation (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_number TEXT NOT NULL REFERENCES person(number) ON DELETE CASCADE,
        version_id INTEGER NOT NULL,
        idx INTEGER NOT NULL,
        relative_key TEXT NOT NULL,
        relative_name TEXT NOT NULL,
        relation TEXT NOT NULL,
        reported_job TEXT NOT NULL DEFAULT '',
        reported_rank TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL,
        raw_entry TEXT NOT NULL DEFAULT '{}'
      );

      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );

      CREATE TABLE IF NOT EXISTS event_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        time_utc_ms INTEGER NOT NULL,
        action TEXT NOT NULL,
        summary TEXT NOT NULL,
        result TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_version_number ON version(number);
      CREATE INDEX IF NOT EXISTS idx_submission_year ON submission(received_at_utc_ms, number);
      CREATE INDEX IF NOT EXISTS idx_relation_owner ON relation(owner_number);
      CREATE INDEX IF NOT EXISTS idx_relation_relative ON relation(relative_key);
      CREATE INDEX IF NOT EXISTS idx_person_org ON person(org_code);
    ''');
  }

  /// 旧库首次打开时按统一的合并口径自动校准 `person.progress`，消除列表与详表不一致。
  void _ensureProgressConsistency() {
    final current = _readSettingRaw('progress_calc_version');
    if (current != null) {
      try {
        if (jsonDecode(current) == _kProgressCalcVersion) return;
      } catch (_) {}
    }
    _transaction(() {
      _recalculateProgressInTx(_loadRulesSync());
      _writeSettingRaw('progress_calc_version', _kProgressCalcVersion);
    });
  }

  T _transaction<T>(T Function() action) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// 仅记录脱敏摘要，绝不写入身份证、手机号、住址等敏感原文。
  void _logEvent(String action, String summary, String result) {
    _db.execute(
      'INSERT INTO event_log(time_utc_ms, action, summary, result) VALUES (?, ?, ?, ?)',
      [DateTime.now().toUtc().millisecondsSinceEpoch, action, summary, result],
    );
  }

  String? _readSettingRaw(String key) {
    final rows = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String;
  }

  void _writeSettingRaw(String key, dynamic value) {
    _db.execute(
      'INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)',
      [key, jsonEncode(value)],
    );
  }

  RequiredRules _loadRulesSync() {
    final raw = _readSettingRaw('required_rules');
    if (raw == null) return RequiredRules.defaults();
    return RequiredRules.fromJson(
      Map<String, dynamic>.from(jsonDecode(raw) as Map),
    );
  }

  OrganizationIndex _loadOrgIndexSync() {
    final raw = _readSettingRaw('org');
    if (raw == null) return OrganizationIndex(null);
    return OrganizationIndex(
      OrgNode.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map)),
    );
  }

  List<OrgNameMapping> _loadOrgMappingsSync() {
    final raw = _readSettingRaw('org_name_mappings');
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final list = decoded
          .whereType<Map>()
          .map((e) => OrgNameMapping.fromJson(Map<String, dynamic>.from(e)))
          .where((m) => m.normalizedKey.isNotEmpty && m.orgCode.isNotEmpty)
          .toList()
        ..sort((a, b) => b.updatedAtUtcMs.compareTo(a.updatedAtUtcMs));
      return list;
    } catch (_) {
      return const [];
    }
  }

  Map<String, String> _loadOrgMappingMapSync() {
    return {
      for (final m in _loadOrgMappingsSync()) m.normalizedKey: m.orgCode,
    };
  }

  PersonRecord _rowToPerson(Row row) {
    final rawDetails = row['roster_details'] as String? ?? '{}';
    final details = jsonDecode(rawDetails) as Map<String, dynamic>;
    return PersonRecord(
      number: row['number'] as String,
      name: row['name'] as String,
      unit: row['unit'] as String? ?? '',
      department: row['department'] as String? ?? '',
      job: row['job'] as String? ?? '',
      rank: row['rank'] as String? ?? '',
      currentVersionId: row['current_version_id'] as int?,
      orgCode: row['org_code'] as String?,
      assignedOrgCode: row['assigned_org_code'] as String?,
      rosterDetails: details,
      rosterRegistered: (row['roster_registered'] as int? ?? 1) != 0,
      progress: row['progress'] as int? ?? 0,
      rulesVersion: row['rules_version'] as String? ?? '',
      lastUpdatedUtcMs: row['last_updated_utc_ms'] as int?,
      lastSubmissionUtcMs: row['last_submission_utc_ms'] as int?,
    );
  }

  VersionRecord _rowToVersion(Row row) {
    return VersionRecord(
      id: row['id'] as int,
      number: row['number'] as String,
      digest: row['digest'] as String,
      body: Map<String, dynamic>.from(
        jsonDecode(row['body'] as String) as Map,
      ),
      source: row['source'] as String,
      receivedAtUtcMs: row['received_at_utc_ms'] as int,
    );
  }

  /// 为指定人员重建当前生效详表的 `relation` 索引记录。
  void _rebuildRelationsForOwner({
    required String ownerNumber,
    required int versionId,
    required String source,
    required Map<String, dynamic> body,
  }) {
    _db.execute('DELETE FROM relation WHERE owner_number = ?', [ownerNumber]);
    final family = body['FamilyInfo'];
    if (family is! List || family.isEmpty) return;

    final stmt = _db.prepare('''
      INSERT INTO relation(
        owner_number, version_id, idx, relative_key, relative_name,
        relation, reported_job, reported_rank, source, raw_entry
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (var i = 0; i < family.length; i++) {
        final raw = family[i];
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final name = (item['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;

        final relation = normalizeRelation(item['relation']);
        String relativeKey;
        try {
          final parsed = validateIdentity(name, item['idCard']?.toString());
          relativeKey = parsed.number;
        } on FormatException {
          relativeKey = 'unverified:$ownerNumber:${i + 1}';
        }
        if (relativeKey == ownerNumber) continue;
        final location =
            (item['_source'] ?? 'FamilyInfo 第 ${i + 1} 条').toString();
        final rank = normalizeRankGroup(item['rank']);
        final entryWithNorm = {...item, 'relation': relation, 'rank': rank};

        stmt.execute([
          ownerNumber,
          versionId,
          i + 1,
          relativeKey,
          name,
          relation,
          (item['job'] ?? '').toString(),
          rank,
          '$source / 版本 $versionId / $location',
          jsonEncode(entryWithNorm),
        ]);
      }
    } finally {
      stmt.dispose();
    }
  }

  @override
  Future<OrgNode?> loadOrganization() async {
    final raw = _readSettingRaw('org');
    if (raw == null) return null;
    return OrgNode.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
  }

  @override
  Future<List<OrgNameMapping>> loadOrgMappings() async {
    return _loadOrgMappingsSync();
  }

  @override
  Future<void> saveOrgMappings(Map<String, String> rawNameToOrgCode) async {
    if (rawNameToOrgCode.isEmpty) return;
    final orgIndex = _loadOrgIndexSync();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    _transaction(() {
      final current = {
        for (final m in _loadOrgMappingsSync()) m.normalizedKey: m,
      };
      var savedCount = 0;
      for (final entry in rawNameToOrgCode.entries) {
        final rawName = entry.key.trim();
        final code = entry.value.trim();
        if (rawName.isEmpty ||
            rawName == '（未填写单位）' ||
            isGenericOrgNodeName(rawName) ||
            code.isEmpty) {
          continue;
        }
        if (orgIndex.root != null && !orgIndex.targets.containsKey(code)) {
          continue;
        }
        final normKey = normalizeOrgName(rawName);
        if (normKey.isEmpty) continue;
        current[normKey] = OrgNameMapping(
          rawName: rawName,
          normalizedKey: normKey,
          orgCode: code,
          updatedAtUtcMs: nowMs,
        );
        savedCount++;
      }
      if (savedCount == 0) return;
      final sorted = current.values.toList()
        ..sort((a, b) => b.updatedAtUtcMs.compareTo(a.updatedAtUtcMs));
      _writeSettingRaw(
        'org_name_mappings',
        sorted.map((e) => e.toJson()).toList(),
      );
      _logEvent('save_org_mapping', '保存 $savedCount 条单位名称映射记忆', 'success');
    });
  }

  @override
  Future<void> deleteOrgMapping(String normalizedKey) async {
    final key = normalizedKey.trim();
    if (key.isEmpty) return;
    _transaction(() {
      final next = _loadOrgMappingsSync()
          .where((m) => m.normalizedKey != key)
          .toList();
      _writeSettingRaw(
        'org_name_mappings',
        next.map((e) => e.toJson()).toList(),
      );
      _logEvent('delete_org_mapping', '删除 1 条单位名称映射记忆', 'success');
    });
  }

  @override
  Future<void> saveOrganization(
    OrgNode? root, {
    Set<String> deletedCodes = const {},
  }) async {
    if (root == null) {
      _transaction(() {
        _db.execute("DELETE FROM settings WHERE key = 'org'");
        _db.execute('UPDATE person SET org_code = NULL, assigned_org_code = NULL');
        _recalculateProgressInTx(_loadRulesSync());
        _logEvent('manage_org', '清空组织机构树，全库人员转为未归属', 'success');
      });
      return;
    }

    final index = OrganizationIndex(root);
    final customMappings = _loadOrgMappingMapSync();
    _transaction(() {
      _writeSettingRaw('org', root.toJson());
      final people = _db.select('SELECT * FROM person').map(_rowToPerson).toList();
      final stmt = _db.prepare(
        'UPDATE person SET unit = ?, department = ?, org_code = ?, assigned_org_code = ? WHERE number = ?',
      );
      try {
        for (final p in people) {
          final isDeletedAssigned =
              p.assignedOrgCode != null && deletedCodes.contains(p.assignedOrgCode);
          final isDeletedOrg =
              p.orgCode != null && deletedCodes.contains(p.orgCode);
          if (isDeletedAssigned || isDeletedOrg) {
            // 仅转为未归属，保留原填写单位/部门文字，绝不删除人员档案
            stmt.execute([p.unit, p.department, null, null, p.number]);
            continue;
          }

          if (p.assignedOrgCode != null) {
            final t = index.targets[p.assignedOrgCode!];
            if (t != null) {
              stmt.execute([
                t.unit,
                t.department.isNotEmpty ? t.department : p.department,
                p.assignedOrgCode,
                p.assignedOrgCode,
                p.number,
              ]);
            } else {
              stmt.execute([p.unit, p.department, null, null, p.number]);
            }
            continue;
          }

          if (p.orgCode != null && index.targets.containsKey(p.orgCode)) {
            final t = index.targets[p.orgCode!]!;
            stmt.execute([
              t.unit,
              t.department.isNotEmpty ? t.department : p.department,
              p.orgCode,
              null,
              p.number,
            ]);
            continue;
          }

          final matched = index.matchTarget(
            p.unit,
            p.department,
            contextHints: [
              (p.rosterDetails['address'] ?? '').toString(),
              (p.rosterDetails['originAddress'] ?? '').toString(),
              (p.rosterDetails['origin'] ?? '').toString(),
              (p.rosterDetails['birthplace'] ?? '').toString(),
            ],
            customMappings: customMappings,
          );
          if (matched != null) {
            stmt.execute([
              matched.unit,
              matched.department.isNotEmpty ? matched.department : p.department,
              matched.code,
              null,
              p.number,
            ]);
          } else {
            stmt.execute([p.unit, p.department, null, null, p.number]);
          }
        }
      } finally {
        stmt.dispose();
      }
      _recalculateProgressInTx(_loadRulesSync());
      _logEvent('import_org', '更新组织机构树（${index.nodeCount} 个节点）', 'success');
    });
  }

  @override
  Future<RequiredRules> loadRequiredRules() async => _loadRulesSync();

  @override
  Future<int?> loadStatYear() async {
    final raw = _readSettingRaw('stat_year');
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is int && decoded >= 2000 && decoded <= 2100) return decoded;
      return int.tryParse(decoded.toString());
    } catch (_) {
      return int.tryParse(raw.trim());
    }
  }

  @override
  Future<void> saveStatYear(int? year) async {
    _transaction(() {
      if (year == null) {
        _db.execute("DELETE FROM settings WHERE key = 'stat_year'");
        _logEvent('update_settings', '统计年度恢复为自动跟随当前自然年', 'success');
      } else {
        _writeSettingRaw('stat_year', year);
        _logEvent('update_settings', '设置统计年度为 $year 自然年', 'success');
      }
    });
  }

  @override
  Future<int> loadPageSize() async {
    final raw = _readSettingRaw('list_page_size');
    if (raw == null || raw.trim().isEmpty) return 20;
    try {
      final decoded = jsonDecode(raw);
      final val = decoded is int ? decoded : int.tryParse(decoded.toString());
      if (val != null && val >= 1 && val <= 500) return val;
    } catch (_) {}
    return 20;
  }

  @override
  Future<void> savePageSize(int pageSize) async {
    final clamped = pageSize.clamp(1, 500);
    _writeSettingRaw('list_page_size', clamped);
  }

  @override
  Future<void> saveRequiredRules(RequiredRules rules) async {
    _transaction(() {
      _writeSettingRaw('required_rules', rules.toJson());
      _recalculateProgressInTx(rules);
      _logEvent(
        'update_rules',
        '更新必填规则至 ${rules.version}（共 ${rules.totalRequiredCount} 项）',
        'success',
      );
    });
  }

  void _recalculateProgressInTx(RequiredRules rules) {
    final rows = _db.select('''
      SELECT person.number, person.name, person.unit, person.department,
             person.job, person.rank, person.roster_details,
             person.current_version_id, version.body
      FROM person LEFT JOIN version ON person.current_version_id = version.id
    ''');
    _applyProgressRowsInTx(rows, rules);
  }

  void _recalculateProgressForNumbersInTx(
    Iterable<String> numbers,
    RequiredRules rules,
  ) {
    final unique = numbers.toSet().toList();
    if (unique.isEmpty) return;
    const chunkSize = 200;
    for (var i = 0; i < unique.length; i += chunkSize) {
      final chunk = unique.sublist(
        i,
        i + chunkSize > unique.length ? unique.length : i + chunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = _db.select('''
        SELECT person.number, person.name, person.unit, person.department,
               person.job, person.rank, person.roster_details,
               person.current_version_id, version.body
        FROM person LEFT JOIN version ON person.current_version_id = version.id
        WHERE person.number IN ($placeholders) AND person.current_version_id IS NOT NULL
      ''', chunk);
      _applyProgressRowsInTx(rows, rules);
    }
  }

  void _applyProgressRowsInTx(ResultSet rows, RequiredRules rules) {
    final stmt = _db.prepare(
      'UPDATE person SET progress = ?, rules_version = ? WHERE number = ?',
    );
    try {
      for (final row in rows) {
        final number = row['number'] as String;
        final bodyStr = row['body'] as String?;
        if (bodyStr == null) {
          stmt.execute([0, rules.version, number]);
          continue;
        }
        Map<String, dynamic> details = const {};
        try {
          final rawDet = row['roster_details'] as String? ?? '{}';
          details = Map<String, dynamic>.from(jsonDecode(rawDet) as Map);
        } catch (_) {}
        final merged = mergeArchiveRecordWithPerson(
          body: Map<String, dynamic>.from(jsonDecode(bodyStr) as Map),
          number: number,
          name: row['name'] as String? ?? '',
          unit: row['unit'] as String? ?? '',
          department: row['department'] as String? ?? '',
          job: row['job'] as String? ?? '',
          rank: row['rank'] as String? ?? '',
          rosterDetails: details,
        );
        final pct = calculateProgress(merged, rules).percentage;
        stmt.execute([pct, rules.version, number]);
      }
    } finally {
      stmt.dispose();
    }
  }

  @override
  Future<List<PersonRecord>> listPeople() async {
    final rows = _db.select('SELECT * FROM person ORDER BY name, number');
    return rows.map(_rowToPerson).toList();
  }

  @override
  Future<List<SubmissionRecord>> listSubmissions() async {
    final rows = _db.select('SELECT * FROM submission ORDER BY id ASC');
    return rows
        .map(
          (r) => SubmissionRecord(
            id: r['id'] as int,
            number: r['number'] as String,
            versionId: r['version_id'] as int,
            source: r['source'] as String,
            receivedAtUtcMs: r['received_at_utc_ms'] as int,
          ),
        )
        .toList();
  }

  @override
  Future<List<VersionRecord>> listVersions(String number) async {
    final rows = _db.select(
      'SELECT * FROM version WHERE number = ? ORDER BY id DESC',
      [number],
    );
    return rows.map(_rowToVersion).toList();
  }

  @override
  Future<VersionRecord?> getCurrentVersion(String number) async {
    final rows = _db.select('''
      SELECT version.* FROM version
      JOIN person ON person.current_version_id = version.id
      WHERE person.number = ?
    ''', [number]);
    if (rows.isEmpty) return null;
    return _rowToVersion(rows.first);
  }

  @override
  Future<Map<String, VersionRecord>> getAllCurrentVersions() async {
    final rows = _db.select('''
      SELECT version.* FROM version
      JOIN person ON person.current_version_id = version.id
    ''');
    return {
      for (final row in rows) row['number'] as String: _rowToVersion(row),
    };
  }

  @override
  Future<List<ImportOutcome>> importRosterEntries(
    List<ParsedRosterEntry> entries,
    String sourceLabel,
  ) async {
    final outcomes = <ImportOutcome>[];
    final orgIndex = _loadOrgIndexSync();
    final customMappings = _loadOrgMappingMapSync();
    final rules = _loadRulesSync();
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;

    _transaction(() {
      var okCount = 0;
      final updatedNumbersWithArchive = <String>[];
      for (final entry in entries) {
        if (!entry.isValid) {
          outcomes.add(
            ImportOutcome(
              success: false,
              message: '第 ${entry.lineNumber} 行 · ${entry.error}',
            ),
          );
          continue;
        }
        final existingRows = _db.select(
          'SELECT * FROM person WHERE number = ?',
          [entry.number],
        );
        if (existingRows.isNotEmpty) {
          final prev = _rowToPerson(existingRows.first);
          if (normalizeNameKey(prev.name) != normalizeNameKey(entry.name)) {
            outcomes.add(
              ImportOutcome(
                success: false,
                message:
                    '第 ${entry.lineNumber} 行 · 该身份证在档案库对应「${prev.name}」，本次导入为「${entry.name}」，请核对',
              ),
            );
            continue;
          }
          final mergedDetails = {...prev.rosterDetails, ...entry.extraDetails};
          final rawUnit = entry.unit.trim().isNotEmpty ? entry.unit.trim() : prev.unit;
          final rawDept =
              entry.department.trim().isNotEmpty ? entry.department.trim() : prev.department;
          final hints = <String>[
            (mergedDetails['address'] ?? '').toString(),
            (mergedDetails['originAddress'] ?? '').toString(),
            (mergedDetails['origin'] ?? '').toString(),
            (mergedDetails['birthplace'] ?? '').toString(),
          ];
          final String unit;
          final String dept;
          final String? resolvedOrg;
          if (prev.assignedOrgCode != null) {
            unit = prev.unit;
            dept = prev.department;
            resolvedOrg = prev.assignedOrgCode;
          } else {
            final matched = orgIndex.matchTarget(
              rawUnit,
              rawDept,
              contextHints: hints,
              customMappings: customMappings,
            );
            if (matched != null) {
              unit = matched.unit;
              dept = matched.department.isNotEmpty ? matched.department : rawDept;
              resolvedOrg = matched.code;
            } else if (prev.orgCode != null &&
                (orgIndex.root == null || orgIndex.targets.containsKey(prev.orgCode))) {
              // 保留已有归属，不被本次未命中的重导清空
              unit = prev.unit.isNotEmpty ? prev.unit : rawUnit;
              dept = prev.department.isNotEmpty ? prev.department : rawDept;
              resolvedOrg = prev.orgCode;
            } else {
              unit = rawUnit;
              dept = rawDept;
              resolvedOrg = null;
            }
          }

          _db.execute('''
            UPDATE person
            SET unit = ?, department = ?, job = ?, rank = ?,
                roster_details = ?, org_code = ?, roster_registered = 1,
                last_updated_utc_ms = ?
            WHERE number = ?
          ''', [
            unit,
            dept,
            entry.job,
            entry.rank,
            canonicalJsonEncode(mergedDetails),
            resolvedOrg,
            nowUtcMs,
            entry.number,
          ]);
          if (prev.currentVersionId != null) {
            updatedNumbersWithArchive.add(entry.number);
          }
        } else {
          final hints = <String>[
            (entry.extraDetails['address'] ?? '').toString(),
            (entry.extraDetails['originAddress'] ?? '').toString(),
            (entry.extraDetails['origin'] ?? '').toString(),
            (entry.extraDetails['birthplace'] ?? '').toString(),
          ];
          final resolvedOrg = orgIndex.match(
            entry.unit,
            entry.department,
            contextHints: hints,
            customMappings: customMappings,
          );
          _db.execute('''
            INSERT INTO person(
              number, name, unit, department, job, rank, roster_details,
              org_code, roster_registered, progress, rules_version, last_updated_utc_ms
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, 0, ?, ?)
          ''', [
            entry.number,
            entry.name,
            entry.unit,
            entry.department,
            entry.job,
            entry.rank,
            canonicalJsonEncode(entry.extraDetails),
            resolvedOrg,
            rules.version,
            nowUtcMs,
          ]);
        }
        okCount++;
        outcomes.add(
          ImportOutcome(
            success: true,
            message: '第 ${entry.lineNumber} 行 · 已建档或更新',
          ),
        );
      }
      _recalculateProgressForNumbersInTx(updatedNumbersWithArchive, rules);
      _logEvent(
        'import_roster',
        '来源 $sourceLabel：成功 $okCount / 共 ${entries.length} 条',
        okCount == entries.length ? 'success' : 'partial',
      );
    });
    return outcomes;
  }

  @override
  Future<List<ImportOutcome>> importRecords(
    List<Map<String, dynamic>> records,
    String sourceLabel, {
    bool createMissing = true,
    DateTime? timestampUtc,
  }) async {
    if (records.isEmpty) {
      throw const FormatException('档案包应包含至少一条档案');
    }
    final outcomes = <ImportOutcome>[];
    final orgIndex = _loadOrgIndexSync();
    final customMappings = _loadOrgMappingMapSync();
    final rules = _loadRulesSync();
    final nowUtcMs = (timestampUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;

    _transaction(() {
      var okCount = 0;
      for (var i = 0; i < records.length; i++) {
        final idx = i + 1;
        final record = enrichRecordFromContext(records[i]);
        try {
          final rawInfo = record['PersonInfo'];
          if (rawInfo is! Map) {
            throw const FormatException('缺少基本情况（PersonInfo）');
          }
          final info = canonicalizeSectionRow(
            'PersonInfo',
            Map<String, dynamic>.from(rawInfo),
          );
          final verified = validateIdentity(
            info['name']?.toString(),
            info['idCard']?.toString(),
          );
          final existingRows = _db.select(
            'SELECT * FROM person WHERE number = ?',
            [verified.number],
          );
          PersonRecord? prev =
              existingRows.isNotEmpty ? _rowToPerson(existingRows.first) : null;

          if (prev != null &&
              normalizeNameKey(prev.name) != normalizeNameKey(verified.name)) {
            throw FormatException(
              '该身份证号码在档案库对应「${prev.name}」，本次导入姓名为「${verified.name}」，请核对档案和名单',
            );
          }
          if (prev == null && !createMissing) {
            throw const FormatException('未找到匹配的名单档案，请先导入人员名单或核对姓名和身份证');
          }

          final normalizedBody = canonicalizeJsonValue(record) as Map<String, dynamic>;
          final bodyText = jsonEncode(normalizedBody);
          final digest = computeRecordDigest(normalizedBody);

          // 提取详表「基本情况」核心主档字段与扩展详情，用于直接建档或补全更新
          final extractedUnit = (info['parentBranchName'] ?? '').toString().trim();
          final extractedDept = (info['lzBranchName'] ?? '').toString().trim();
          final extractedJob = (info['job'] ?? '').toString().trim();
          final extractedRank = (info['rank'] ?? '').toString().trim();
          final detailExtras = <String, dynamic>{};
          const coreKeys = {
            'name',
            'idCard',
            'parentBranchName',
            'lzBranchName',
            'job',
            'rank',
            '_source',
          };
          for (final kv in info.entries) {
            if (coreKeys.contains(kv.key)) continue;
            final v = (kv.value ?? '').toString().trim();
            if (v.isNotEmpty) detailExtras[kv.key] = v;
          }

          final isNewArchive = prev == null;
          final String nextUnit;
          final String nextDept;
          final String nextJob;
          final String nextRank;
          final String? nextOrgCode;
          final Map<String, dynamic> nextDetails;

          // 仅依据详表自身填写的地址、籍贯与简历单位作为同名机构消歧线索（禁止使用导入文件路径）
          final contextHints = <String>[
            (info['address'] ?? '').toString(),
            (info['originAddress'] ?? '').toString(),
            (info['origin'] ?? '').toString(),
            (info['birthplace'] ?? '').toString(),
            if (record['ResumeInfo'] is List)
              for (final r in (record['ResumeInfo'] as List).whereType<Map>())
                (r['unit'] ?? r['单位'] ?? '').toString(),
          ];

          if (prev == null) {
            final matched = orgIndex.matchTarget(
              extractedUnit,
              extractedDept,
              contextHints: contextHints,
              customMappings: customMappings,
            );
            nextUnit = matched?.unit ?? extractedUnit;
            nextDept = (matched != null && matched.department.isNotEmpty)
                ? matched.department
                : extractedDept;
            nextJob = extractedJob;
            nextRank = extractedRank;
            nextOrgCode = matched?.code;
            nextDetails = detailExtras;
            _db.execute('''
              INSERT INTO person(
                number, name, unit, department, job, rank, roster_details, org_code,
                roster_registered, progress, rules_version, last_updated_utc_ms
              ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 0, ?, ?)
            ''', [
              verified.number,
              verified.name,
              nextUnit,
              nextDept,
              nextJob,
              nextRank,
              canonicalJsonEncode(nextDetails),
              nextOrgCode,
              rules.version,
              nowUtcMs,
            ]);
          } else {
            // 若已手动调整过组织归属，保留原单位/部门/归属码不被详表覆盖
            if (prev.assignedOrgCode != null) {
              nextUnit = prev.unit;
              nextDept = prev.department;
              nextOrgCode = prev.assignedOrgCode;
            } else {
              final rawUnit = extractedUnit.isNotEmpty ? extractedUnit : prev.unit;
              final rawDept = extractedDept.isNotEmpty ? extractedDept : prev.department;
              final matched = orgIndex.matchTarget(
                rawUnit,
                rawDept,
                contextHints: contextHints,
                customMappings: customMappings,
              );
              if (matched != null) {
                nextUnit = matched.unit;
                nextDept = matched.department.isNotEmpty ? matched.department : rawDept;
                nextOrgCode = matched.code;
              } else if (prev.orgCode != null &&
                  (orgIndex.root == null || orgIndex.targets.containsKey(prev.orgCode))) {
                // 重新导入已有档案且本次未匹配到机构时，保留已有 orgCode（及原有效归属单位）不清空
                nextUnit = prev.unit.isNotEmpty ? prev.unit : rawUnit;
                nextDept = prev.department.isNotEmpty ? prev.department : rawDept;
                nextOrgCode = prev.orgCode;
              } else {
                nextUnit = rawUnit;
                nextDept = rawDept;
                nextOrgCode = null;
              }
            }
            nextJob = extractedJob.isNotEmpty ? extractedJob : prev.job;
            nextRank = extractedRank.isNotEmpty ? extractedRank : prev.rank;
            nextDetails = {...prev.rosterDetails, ...detailExtras};
          }

          // 使用与详表查看完全一致的合并口径计算并落盘 progress
          final progressMerged = mergeArchiveRecordWithPerson(
            body: normalizedBody,
            number: verified.number,
            name: verified.name,
            unit: nextUnit,
            department: nextDept,
            job: nextJob,
            rank: nextRank,
            rosterDetails: nextDetails,
          );
          final progressBreakdown = calculateProgress(progressMerged, rules);
          final progress = progressBreakdown.percentage;

          // 按 (number, digest) 去重写入版本表
          final existingVersion = _db.select(
            'SELECT id FROM version WHERE number = ? AND digest = ?',
            [verified.number, digest],
          );

          final int versionId;
          String resultLabel;
          if (existingVersion.isEmpty) {
            _db.execute('''
              INSERT INTO version(number, digest, body, source, received_at_utc_ms)
              VALUES (?, ?, ?, ?, ?)
            ''', [verified.number, digest, bodyText, sourceLabel, nowUtcMs]);
            versionId = _db.lastInsertRowId;
            resultLabel = isNewArchive
                ? (nextUnit.isNotEmpty
                    ? '已直接建档并归档（${verified.name} · $nextUnit）'
                    : '已直接建档并归档（${verified.name}）')
                : '已更新档案（${verified.name}）';
          } else {
            versionId = existingVersion.first['id'] as int;
            resultLabel = (prev?.currentVersionId == versionId)
                ? '与当前版本一致（已登记本年度提交）'
                : '已将匹配的历史版本设为当前';
          }

          // 无论版本是否去重，本次成功提交均写入 submission 表，确保本年度复核计入自然年更新
          _db.execute('''
            INSERT INTO submission(number, version_id, source, received_at_utc_ms)
            VALUES (?, ?, ?, ?)
          ''', [verified.number, versionId, sourceLabel, nowUtcMs]);

          _db.execute('''
            UPDATE person
            SET unit = ?, department = ?, job = ?, rank = ?,
                roster_details = ?, org_code = ?,
                current_version_id = ?, progress = ?, rules_version = ?,
                last_updated_utc_ms = ?, last_submission_utc_ms = ?
            WHERE number = ?
          ''', [
            nextUnit,
            nextDept,
            nextJob,
            nextRank,
            canonicalJsonEncode(nextDetails),
            nextOrgCode,
            versionId,
            progress,
            rules.version,
            nowUtcMs,
            nowUtcMs,
            verified.number,
          ]);

          _rebuildRelationsForOwner(
            ownerNumber: verified.number,
            versionId: versionId,
            source: sourceLabel,
            body: normalizedBody,
          );

          okCount++;
          final issueCount = progressBreakdown.totalIssueSectionCount;
          final gapSuffix = issueCount > 0
              ? (progressBreakdown.logicIssues.isNotEmpty
                  ? ' · 存在 $issueCount 项待完善（${progressBreakdown.logicIssues.first}）'
                  : ' · 存在 $issueCount 项必填待完善')
              : '';
          outcomes.add(
            ImportOutcome(
              success: true,
              message: '第 $idx 条 · $resultLabel$gapSuffix',
            ),
          );
        } on FormatException catch (err) {
          outcomes.add(
            ImportOutcome(success: false, message: '第 $idx 条 · ${err.message}'),
          );
        }
      }
      _logEvent(
        'import_records',
        '来源 $sourceLabel：成功 $okCount / 共 ${records.length} 条',
        okCount == records.length ? 'success' : 'partial',
      );
    });
    return outcomes;
  }

  @override
  Future<PersonRecord> saveArchiveVersion({
    required String number,
    required Map<String, dynamic> body,
    required String source,
    DateTime? timestampUtc,
  }) async {
    final nowUtcMs = (timestampUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    final rules = _loadRulesSync();
    final orgIndex = _loadOrgIndexSync();
    final customMappings = _loadOrgMappingMapSync();

    return _transaction(() {
      final rows = _db.select('SELECT * FROM person WHERE number = ?', [number]);
      if (rows.isEmpty) {
        throw StateError('未找到该人员档案');
      }
      final prev = _rowToPerson(rows.first);
      final normalized = canonicalizeJsonValue(body) as Map<String, dynamic>;
      final digest = computeRecordDigest(normalized);
      final bodyText = jsonEncode(normalized);

      final existing = _db.select(
        'SELECT id FROM version WHERE number = ? AND digest = ?',
        [number, digest],
      );
      final int versionId;
      if (existing.isEmpty) {
        _db.execute('''
          INSERT INTO version(number, digest, body, source, received_at_utc_ms)
          VALUES (?, ?, ?, ?, ?)
        ''', [number, digest, bodyText, source, nowUtcMs]);
        versionId = _db.lastInsertRowId;
      } else {
        versionId = existing.first['id'] as int;
      }

      _db.execute('''
        INSERT INTO submission(number, version_id, source, received_at_utc_ms)
        VALUES (?, ?, ?, ?)
      ''', [number, versionId, source, nowUtcMs]);

      final info = normalized['PersonInfo'] is Map
          ? Map<String, dynamic>.from(normalized['PersonInfo'] as Map)
          : const <String, dynamic>{};
      final unit = (info['parentBranchName'] ?? prev.unit).toString().trim();
      final dept = (info['lzBranchName'] ?? prev.department).toString().trim();
      final job = (info['job'] ?? prev.job).toString().trim();
      final rank = (info['rank'] ?? prev.rank).toString().trim();
      final String nextUnit;
      final String nextDept;
      final String? nextOrg;
      if (prev.assignedOrgCode != null) {
        nextUnit = prev.unit;
        nextDept = prev.department;
        nextOrg = prev.assignedOrgCode;
      } else {
        final rawUnit = unit.isEmpty ? prev.unit : unit;
        final rawDept = dept.isEmpty ? prev.department : dept;
        final matched = orgIndex.matchTarget(
          rawUnit,
          rawDept,
          contextHints: [
            (info['address'] ?? '').toString(),
            (info['originAddress'] ?? '').toString(),
            (info['origin'] ?? '').toString(),
            (info['birthplace'] ?? '').toString(),
          ],
          customMappings: customMappings,
        );
        if (matched != null) {
          nextUnit = matched.unit;
          nextDept = matched.department.isNotEmpty ? matched.department : rawDept;
          nextOrg = matched.code;
        } else if (prev.orgCode != null &&
            (orgIndex.root == null || orgIndex.targets.containsKey(prev.orgCode))) {
          nextUnit = prev.unit.isNotEmpty ? prev.unit : rawUnit;
          nextDept = prev.department.isNotEmpty ? prev.department : rawDept;
          nextOrg = prev.orgCode;
        } else {
          nextUnit = rawUnit;
          nextDept = rawDept;
          nextOrg = null;
        }
      }
      final nextJobVal = job.isEmpty ? prev.job : job;
      final nextRankVal = rank.isEmpty ? prev.rank : rank;
      final progressMerged = mergeArchiveRecordWithPerson(
        body: normalized,
        number: number,
        name: prev.name,
        unit: nextUnit,
        department: nextDept,
        job: nextJobVal,
        rank: nextRankVal,
        rosterDetails: prev.rosterDetails,
      );
      final progress = calculateProgress(progressMerged, rules).percentage;

      _db.execute('''
        UPDATE person
        SET unit = ?, department = ?, job = ?, rank = ?, org_code = ?,
            current_version_id = ?, progress = ?, rules_version = ?,
            last_updated_utc_ms = ?, last_submission_utc_ms = ?
        WHERE number = ?
      ''', [
        nextUnit,
        nextDept,
        nextJobVal,
        nextRankVal,
        nextOrg,
        versionId,
        progress,
        rules.version,
        nowUtcMs,
        nowUtcMs,
        number,
      ]);

      _rebuildRelationsForOwner(
        ownerNumber: number,
        versionId: versionId,
        source: source,
        body: normalized,
      );
      _logEvent('edit_archive', '更新 1 份档案详表并生成版本 V$versionId', 'success');

      return _rowToPerson(
        _db.select('SELECT * FROM person WHERE number = ?', [number]).first,
      );
    });
  }

  @override
  Future<PersonRecord> restoreVersion(String number, int versionId) async {
    final rules = _loadRulesSync();
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    return _transaction(() {
      final vRows = _db.select(
        'SELECT * FROM version WHERE id = ? AND number = ?',
        [versionId, number],
      );
      if (vRows.isEmpty) {
        throw StateError('该版本不属于所选档案');
      }
      final version = _rowToVersion(vRows.first);
      final pRows = _db.select('SELECT * FROM person WHERE number = ?', [number]);
      final p = pRows.isNotEmpty ? _rowToPerson(pRows.first) : null;
      final merged = p == null
          ? version.body
          : mergeArchiveRecordWithPerson(
              body: version.body,
              number: p.number,
              name: p.name,
              unit: p.unit,
              department: p.department,
              job: p.job,
              rank: p.rank,
              rosterDetails: p.rosterDetails,
            );
      final progress = calculateProgress(merged, rules).percentage;

      // 恢复历史版本不写入 submission，避免虚增本年度更新
      _db.execute('''
        UPDATE person
        SET current_version_id = ?, progress = ?, rules_version = ?, last_updated_utc_ms = ?
        WHERE number = ?
      ''', [versionId, progress, rules.version, nowUtcMs, number]);

      _rebuildRelationsForOwner(
        ownerNumber: number,
        versionId: versionId,
        source: version.source,
        body: version.body,
      );
      _logEvent('restore_version', '将 1 份档案恢复至历史版本 V$versionId', 'success');

      return _rowToPerson(
        _db.select('SELECT * FROM person WHERE number = ?', [number]).first,
      );
    });
  }

  @override
  Future<void> assignOrganization({
    required List<String> numbers,
    required String orgCode,
    required String unit,
    required String department,
  }) async {
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final unique = numbers.toSet().toList();
    final rules = _loadRulesSync();
    _transaction(() {
      final stmt = _db.prepare('''
        UPDATE person
        SET unit = ?, department = ?, org_code = ?, assigned_org_code = ?, last_updated_utc_ms = ?
        WHERE number = ?
      ''');
      try {
        for (final num in unique) {
          stmt.execute([unit, department, orgCode, orgCode, nowUtcMs, num]);
        }
      } finally {
        stmt.dispose();
      }
      _recalculateProgressForNumbersInTx(unique, rules);
      _logEvent('assign_org', '批量调整 ${unique.length} 名人员的组织归属', 'success');
    });
  }

  @override
  Future<void> deleteArchives(List<String> numbers) async {
    final unique = numbers.toSet().toList();
    _transaction(() {
      final stmt = _db.prepare('DELETE FROM person WHERE number = ?');
      try {
        for (final num in unique) {
          stmt.execute([num]);
        }
      } finally {
        stmt.dispose();
      }
      _logEvent('delete_archive', '批量删除 ${unique.length} 份档案', 'success');
    });
  }

  @override
  Future<void> recalculateAllProgress(RequiredRules rules) async {
    _transaction(() {
      _recalculateProgressInTx(rules);
    });
  }

  /// 基于 `relation` 索引表执行双向 BFS 亲属追查，1 万人员 / 10 万关系下毫秒级响应。
  @override
  Future<KinshipGraph> buildKinshipGraph(
    String rootNumber, {
    int? edgeLimit,
  }) async {
    final rootRows = _db.select(
      'SELECT * FROM person WHERE number = ?',
      [rootNumber],
    );
    if (rootRows.isEmpty) {
      throw StateError('未找到指定人员的档案记录');
    }

    final personCache = <String, PersonRecord?>{
      rootNumber: _rowToPerson(rootRows.first),
    };

    PersonRecord? loadPerson(String key) {
      if (key.startsWith('unverified:')) return null;
      if (personCache.containsKey(key)) return personCache[key];
      final rows = _db.select('SELECT * FROM person WHERE number = ?', [key]);
      final p = rows.isEmpty ? null : _rowToPerson(rows.first);
      personCache[key] = p;
      return p;
    }

    final nodeDepth = <String, int>{rootNumber: 0};
    final nodeNames = <String, String>{rootNumber: personCache[rootNumber]!.name};
    final declarationsByPerson = <String, List<KinshipDeclaration>>{};
    final selectedEdges = <KinshipEdge>[];
    final seen = <(String, int)>{};
    final queue = Queue<String>()..add(rootNumber);
    var complete = true;

    final outStmt = _db.prepare(
      'SELECT * FROM relation WHERE owner_number = ? ORDER BY idx ASC',
    );
    final inStmt = _db.prepare(
      'SELECT * FROM relation WHERE relative_key = ? ORDER BY owner_number, idx ASC',
    );

    try {
      while (queue.isNotEmpty) {
        final current = queue.removeFirst();
        final directions = <(String, ResultSet)>[
          ('顺查', outStmt.select([current])),
          if (current != rootNumber) ('反查', inStmt.select([current])),
        ];

        for (final (direction, rows) in directions) {
          for (final row in rows) {
            final owner = row['owner_number'] as String;
            final idx = row['idx'] as int;
            final relativeKey = row['relative_key'] as String;
            if (owner == relativeKey) continue;
            if (!seen.add((owner, idx))) continue;
            if (edgeLimit != null && selectedEdges.length >= edgeLimit) {
              complete = false;
              break;
            }
            final reportedName = row['relative_name'] as String;
            final otherKey = direction == '顺查' ? relativeKey : owner;

            if (!nodeDepth.containsKey(otherKey)) {
              final person = loadPerson(otherKey);
              nodeDepth[otherKey] = nodeDepth[current]! + 1;
              nodeNames[otherKey] = person?.name ?? reportedName;
              if (!otherKey.startsWith('unverified:')) {
                queue.add(otherKey);
              }
            }

            final roster = loadPerson(relativeKey);
            if (roster == null) {
              final ownerPerson = loadPerson(owner);
              declarationsByPerson.putIfAbsent(relativeKey, () => []).add(
                KinshipDeclaration(
                  ownerName: ownerPerson?.name ?? owner,
                  source: row['source'] as String,
                  entry: Map<String, dynamic>.from(
                    jsonDecode(row['raw_entry'] as String) as Map,
                  ),
                ),
              );
            }

            selectedEdges.add(
              KinshipEdge(
                ownerKey: owner,
                relativeKey: relativeKey,
                relation: row['relation'] as String,
                reportedName: reportedName,
                reportedJob: row['reported_job'] as String? ?? '',
                reportedRank: row['reported_rank'] as String? ?? '',
                source: row['source'] as String,
                direction: direction,
                rosterName: roster?.name ?? '',
                rosterJob: roster?.job ?? '',
                rosterRank: roster?.rank ?? '',
              ),
            );
          }
          if (!complete) break;
        }
        if (!complete) break;
      }
    } finally {
      outStmt.dispose();
      inStmt.dispose();
    }

    final declaredLevels = <String, List<String>>{};
    for (final edge in selectedEdges) {
      if (isCadreHighlightRank(edge.reportedRank)) {
        declaredLevels
            .putIfAbsent(edge.relativeKey, () => [])
            .add(edge.reportedRank);
      }
    }

    final nodes = <String, KinshipNode>{};
    for (final key in nodeDepth.keys) {
      final depth = nodeDepth[key]!;
      final person = loadPerson(key);
      String? highlight;
      if (depth > 0) {
        final official = person != null ? normalizeRankGroup(person.rank) : '';
        if (isCadreHighlightRank(official)) {
          highlight = official;
        } else if (!kRankLevels.contains(official)) {
          final declared = declaredLevels[key];
          if (declared != null && declared.isNotEmpty) {
            declared.sort(
              (a, b) => kRankLevels.indexOf(a).compareTo(kRankLevels.indexOf(b)),
            );
            highlight = declared.last;
          }
        }
      }
      nodes[key] = KinshipNode(
        key: key,
        name: nodeNames[key]!,
        depth: depth,
        hasProfile: person != null,
        highlightRank: highlight,
        person: person,
        declarations: declarationsByPerson[key] ?? const [],
      );
    }

    return KinshipGraph(
      rootKey: rootNumber,
      nodes: nodes,
      edges: selectedEdges,
      complete: complete,
    );
  }

  @override
  Future<Map<String, dynamic>> loadDraft() async {
    final raw = _readSettingRaw('draft');
    if (raw == null) return {'PersonInfo': <String, dynamic>{}};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  @override
  Future<void> saveDraft(Map<String, dynamic> draft) async {
    _writeSettingRaw('draft', draft);
  }

  @override
  Future<Map<String, dynamic>> exportConfigBundle() async {
    final org = await loadOrganization();
    final rules = _loadRulesSync();
    final mappings = _loadOrgMappingsSync();
    return {
      'bundleType': 'lianzheng_config',
      'exportedAtUtcMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      'requiredRules': rules.toJson(),
      'organization': org?.toJson(),
      if (mappings.isNotEmpty)
        'orgMappings': mappings.map((m) => m.toJson()).toList(),
    };
  }

  @override
  Future<void> importConfigBundle(Map<String, dynamic> bundle) async {
    if (bundle['orgMappings'] is List) {
      final rawMap = <String, String>{};
      for (final item in (bundle['orgMappings'] as List).whereType<Map>()) {
        final m = OrgNameMapping.fromJson(Map<String, dynamic>.from(item));
        if (m.rawName.isNotEmpty && m.orgCode.isNotEmpty) {
          rawMap[m.rawName] = m.orgCode;
        }
      }
      if (rawMap.isNotEmpty) {
        await saveOrgMappings(rawMap);
      }
    }
    if (bundle['organization'] is Map) {
      await saveOrganization(
        OrgNode.fromJson(
          Map<String, dynamic>.from(bundle['organization'] as Map),
        ),
      );
    }
    if (bundle['requiredRules'] is Map) {
      await saveRequiredRules(
        RequiredRules.fromJson(
          Map<String, dynamic>.from(bundle['requiredRules'] as Map),
        ),
      );
    }
  }

  List<Map<String, dynamic>> _dumpTable(String table) {
    final rows = _db.select('SELECT * FROM $table');
    return rows.map((r) {
      final map = <String, dynamic>{};
      for (final col in rows.columnNames) {
        map[col] = r[col];
      }
      return map;
    }).toList();
  }

  @override
  Future<Map<String, dynamic>> createBackupSnapshot() async {
    final snap = {
      'format': 'lianzheng_v2',
      'person': _dumpTable('person'),
      'version': _dumpTable('version'),
      'submission': _dumpTable('submission'),
      'relation': _dumpTable('relation'),
      'settings': _dumpTable('settings'),
      'event_log': _dumpTable('event_log'),
    };
    _logEvent('backup_export', '导出加密整库快照', 'success');
    return snap;
  }

  static int _parseLegacySqliteUtcMs(dynamic raw) {
    if (raw is int) return raw;
    final text = (raw ?? '').toString().trim();
    if (text.isEmpty) return DateTime.now().toUtc().millisecondsSinceEpoch;
    final iso = text.contains('T') ? text : text.replaceFirst(' ', 'T');
    final withZ = iso.endsWith('Z') ? iso : '${iso}Z';
    return (DateTime.tryParse(withZ) ?? DateTime.now().toUtc())
        .toUtc()
        .millisecondsSinceEpoch;
  }

  @override
  Future<void> restoreBackupSnapshot(Map<String, dynamic> snapshot) async {
    // 1. 兼容旧版 Python 3 表快照（roster / version / settings）
    if (snapshot.containsKey('roster') &&
        snapshot.containsKey('version') &&
        snapshot.containsKey('settings') &&
        !snapshot.containsKey('person')) {
      _restoreLegacyThreeTableSnapshot(
        rosterRows: (snapshot['roster'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
        versionRows: (snapshot['version'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
        settingRows: (snapshot['settings'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
        eventSummary: '从旧版 .lzdb 整库备份恢复并回填索引',
      );
      return;
    }

    // 2. 新版 v2 快照恢复
    if (snapshot['format'] != 'lianzheng_v2') {
      throw const FormatException('备份数据库结构不兼容');
    }

    _transaction(() {
      _db.execute('PRAGMA defer_foreign_keys = ON;');
      for (final table in const [
        'relation',
        'submission',
        'version',
        'person',
        'settings',
        'event_log',
      ]) {
        _db.execute('DELETE FROM $table');
      }

      void insertAll(String table, List<String> cols) {
        final list = (snapshot[table] as List?) ?? const [];
        if (list.isEmpty) return;
        final placeholders = List.filled(cols.length, '?').join(',');
        final stmt = _db.prepare(
          'INSERT INTO $table(${cols.join(',')}) VALUES ($placeholders)',
        );
        try {
          for (final item in list) {
            final row = Map<String, dynamic>.from(item as Map);
            stmt.execute([for (final c in cols) row[c]]);
          }
        } finally {
          stmt.dispose();
        }
      }

      insertAll('settings', ['key', 'value']);
      insertAll('person', [
        'number',
        'name',
        'unit',
        'department',
        'job',
        'rank',
        'roster_details',
        'current_version_id',
        'org_code',
        'assigned_org_code',
        'roster_registered',
        'progress',
        'rules_version',
        'last_updated_utc_ms',
        'last_submission_utc_ms',
      ]);
      insertAll('version', [
        'id',
        'number',
        'digest',
        'body',
        'source',
        'received_at_utc_ms',
      ]);
      insertAll('submission', [
        'id',
        'number',
        'version_id',
        'source',
        'received_at_utc_ms',
      ]);
      insertAll('relation', [
        'id',
        'owner_number',
        'version_id',
        'idx',
        'relative_key',
        'relative_name',
        'relation',
        'reported_job',
        'reported_rank',
        'source',
        'raw_entry',
      ]);
      insertAll('event_log', [
        'id',
        'time_utc_ms',
        'action',
        'summary',
        'result',
      ]);

      final fkErrors = _db.select('PRAGMA foreign_key_check');
      if (fkErrors.isNotEmpty) {
        throw const FormatException('备份中的档案与版本关联无效');
      }
      _logEvent('backup_restore', '恢复新版 .lzdb 整库备份', 'success');
    });
    _ensureProgressConsistency();
  }

  void _restoreLegacyThreeTableSnapshot({
    required List<Map<String, dynamic>> rosterRows,
    required List<Map<String, dynamic>> versionRows,
    required List<Map<String, dynamic>> settingRows,
    required String eventSummary,
  }) {
    _transaction(() {
      _db.execute('PRAGMA defer_foreign_keys = ON;');
      for (final table in const [
        'relation',
        'submission',
        'version',
        'person',
        'settings',
      ]) {
        _db.execute('DELETE FROM $table');
      }

      for (final row in settingRows) {
        _db.execute(
          'INSERT OR REPLACE INTO settings(key, value) VALUES (?, ?)',
          [row['key'], row['value']],
        );
      }

      final orgIndex = _loadOrgIndexSync();
      final rules = _loadRulesSync();

      // 先插入人员主档（暂置 current_version_id = null）
      for (final row in rosterRows) {
        final number = row['number'] as String;
        final detailsRaw = (row['roster_details'] ?? '{}').toString();
        final details = Map<String, dynamic>.from(jsonDecode(detailsRaw) as Map);
        final assigned = details['_assigned_org']?.toString();
        final unit = (row['unit'] ?? '').toString();
        final dept = (row['department'] ?? '').toString();
        final resolvedOrg = assigned ?? orgIndex.match(unit, dept);
        final updatedMs = row['updated_at'] != null
            ? _parseLegacySqliteUtcMs(row['updated_at'])
            : null;

        _db.execute('''
          INSERT INTO person(
            number, name, unit, department, job, rank, roster_details,
            current_version_id, org_code, assigned_org_code, roster_registered,
            progress, rules_version, last_updated_utc_ms
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, 0, ?, ?)
        ''', [
          number,
          row['name'],
          unit,
          dept,
          (row['job'] ?? '').toString(),
          (row['rank'] ?? '').toString(),
          detailsRaw,
          row['current'],
          resolvedOrg,
          assigned,
          rules.version,
          updatedMs,
        ]);
      }

      // 插入全部历史版本，并为每条版本生成一条 submission 保证本年度更新统计连续
      final latestSubByNumber = <String, int>{};
      for (final row in versionRows) {
        final id = row['id'] as int;
        final number = row['number'] as String;
        final receivedMs = _parseLegacySqliteUtcMs(row['received']);
        _db.execute('''
          INSERT INTO version(id, number, digest, body, source, received_at_utc_ms)
          VALUES (?, ?, ?, ?, ?, ?)
        ''', [
          id,
          number,
          row['digest'],
          row['body'],
          row['source'],
          receivedMs,
        ]);
        _db.execute('''
          INSERT INTO submission(number, version_id, source, received_at_utc_ms)
          VALUES (?, ?, ?, ?)
        ''', [number, id, row['source'], receivedMs]);

        final prevMax = latestSubByNumber[number];
        if (prevMax == null || receivedMs > prevMax) {
          latestSubByNumber[number] = receivedMs;
        }
      }

      // 回填 last_submission_utc_ms 与亲属关系索引
      final currentRows = _db.select('''
        SELECT person.number, person.name, person.unit, person.department,
               person.job, person.rank, person.roster_details,
               person.current_version_id, version.body, version.source
        FROM person LEFT JOIN version ON person.current_version_id = version.id
      ''');
      for (final row in currentRows) {
        final number = row['number'] as String;
        final versionId = row['current_version_id'] as int?;
        final bodyStr = row['body'] as String?;
        final source = row['source'] as String? ?? '';
        final lastSub = latestSubByNumber[number];
        final Map<String, dynamic>? bodyMap = bodyStr == null
            ? null
            : Map<String, dynamic>.from(jsonDecode(bodyStr) as Map);
        Map<String, dynamic> details = const {};
        try {
          final rawDet = row['roster_details'] as String? ?? '{}';
          details = Map<String, dynamic>.from(jsonDecode(rawDet) as Map);
        } catch (_) {}
        final pct = bodyMap == null
            ? 0
            : calculateProgress(
                mergeArchiveRecordWithPerson(
                  body: bodyMap,
                  number: number,
                  name: row['name'] as String? ?? '',
                  unit: row['unit'] as String? ?? '',
                  department: row['department'] as String? ?? '',
                  job: row['job'] as String? ?? '',
                  rank: row['rank'] as String? ?? '',
                  rosterDetails: details,
                ),
                rules,
              ).percentage;
        _db.execute('''
          UPDATE person
          SET progress = ?, rules_version = ?, last_submission_utc_ms = ?
          WHERE number = ?
        ''', [pct, rules.version, lastSub, number]);

        if (versionId != null && bodyMap != null) {
          _rebuildRelationsForOwner(
            ownerNumber: number,
            versionId: versionId,
            source: source,
            body: bodyMap,
          );
        }
      }
      _writeSettingRaw('progress_calc_version', _kProgressCalcVersion);

      final fkErrors = _db.select('PRAGMA foreign_key_check');
      if (fkErrors.isNotEmpty) {
        throw const FormatException('旧版数据外键完整性校验失败');
      }
      _logEvent(
        'migrate_legacy',
        '$eventSummary（${rosterRows.length} 人 / ${versionRows.length} 版本）',
        'success',
      );
    });
  }

  @override
  Future<int> migrateLegacySqliteFile(String legacyDbPath) async {
    final legacy = sqlite3.open(legacyDbPath, mode: OpenMode.readOnly);
    try {
      List<Map<String, dynamic>> readAll(String table) {
        final rs = legacy.select('SELECT * FROM $table');
        return rs.map((r) {
          return {for (final c in rs.columnNames) c: r[c]};
        }).toList();
      }

      final roster = readAll('roster');
      final versions = readAll('version');
      final settings = readAll('settings');
      _restoreLegacyThreeTableSnapshot(
        rosterRows: roster,
        versionRows: versions,
        settingRows: settings,
        eventSummary: '从旧版复现版 SQLite 迁移',
      );
      return roster.length;
    } finally {
      legacy.dispose();
    }
  }

  @override
  Future<List<EventLogEntry>> listEventLogs({int limit = 200}) async {
    final rows = _db.select(
      'SELECT * FROM event_log ORDER BY id DESC LIMIT ?',
      [limit],
    );
    return rows
        .map(
          (r) => EventLogEntry(
            id: r['id'] as int,
            timeUtcMs: r['time_utc_ms'] as int,
            action: r['action'] as String,
            summary: r['summary'] as String,
            result: r['result'] as String,
          ),
        )
        .toList();
  }

  @override
  Future<void> close() async {
    _db.dispose();
  }
}
