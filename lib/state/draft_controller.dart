import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../codec/excel_codec.dart';
import '../codec/legacy_package_codec.dart';
import '../config/required_rules.dart';
import '../config/sections.dart';
import '../data/archive_repository.dart';
import '../domain/identity.dart';
import '../domain/progress.dart';

/// 个人填报工作区草稿状态控制器（自动防抖保存 + 实时必填进度 + 1.1.0 提交包导入/导出）。
class DraftController extends ChangeNotifier {
  DraftController(this._repository);

  final ArchiveRepository _repository;

  Map<String, dynamic> _draft = {'PersonInfo': <String, dynamic>{}};
  Map<String, dynamic> get draft => _draft;

  RequiredRules _rules = RequiredRules.defaults();
  RequiredRules get rules => _rules;

  int _activeSectionIndex = 0;
  int get activeSectionIndex => _activeSectionIndex;
  ArchiveSectionDef get activeSection => kArchiveSections[_activeSectionIndex];

  String _saveHint = '本地离线 · 草稿已自动保存';
  String get saveHint => _saveHint;

  Timer? _debounce;

  ProgressBreakdown get progress => calculateProgress(
    _draft,
    _rules,
    allSectionKeys: kArchiveSections.map((s) => s.key),
  );

  Map<String, dynamic> get personInfo {
    final raw = _draft['PersonInfo'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      final converted = Map<String, dynamic>.from(raw);
      _draft['PersonInfo'] = converted;
      return converted;
    }
    final fresh = <String, dynamic>{};
    _draft['PersonInfo'] = fresh;
    return fresh;
  }

  List<Map<String, dynamic>> rowsOf(String sectionKey) {
    final raw = _draft[sectionKey];
    if (raw is! List) return [];
    return raw
        .map(
          (e) => e is Map
              ? Map<String, dynamic>.from(e)
              : <String, dynamic>{'remark': e.toString()},
        )
        .toList();
  }

  Future<void> initialize() async {
    _rules = await _repository.loadRequiredRules();
    _draft = await _repository.loadDraft();
    notifyListeners();
  }

  void syncRules(RequiredRules nextRules) {
    _rules = nextRules;
    notifyListeners();
  }

  void selectSection(int index) {
    if (index < 0 || index >= kArchiveSections.length) return;
    if (_activeSectionIndex == index) return;
    _activeSectionIndex = index;
    notifyListeners();
  }

  void nextSection() {
    if (_activeSectionIndex < kArchiveSections.length - 1) {
      _activeSectionIndex++;
      notifyListeners();
    }
  }

  void previousSection() {
    if (_activeSectionIndex > 0) {
      _activeSectionIndex--;
      notifyListeners();
    }
  }

  void updatePersonField(String field, String value) {
    personInfo[field] = value;
    _scheduleAutoSave();
    notifyListeners();
  }

  void setSectionRows(String sectionKey, List<Map<String, dynamic>> rows) {
    _draft[sectionKey] = rows;
    _scheduleAutoSave();
    notifyListeners();
  }

  void addRow(String sectionKey, Map<String, dynamic> row) {
    final list = rowsOf(sectionKey);
    if (isSectionMarkedNone(list)) {
      list.clear();
    }
    list.add(row);
    setSectionRows(sectionKey, list);
  }

  void updateRow(String sectionKey, int index, Map<String, dynamic> row) {
    final list = rowsOf(sectionKey);
    if (index < 0 || index >= list.length) return;
    list[index] = row;
    setSectionRows(sectionKey, list);
  }

  void deleteRow(String sectionKey, int index) {
    final list = rowsOf(sectionKey);
    if (index < 0 || index >= list.length) return;
    list.removeAt(index);
    setSectionRows(sectionKey, list);
  }

  void toggleNoSituation(String sectionKey) {
    final current = _draft[sectionKey];
    if (isSectionMarkedNone(current)) {
      setSectionRows(sectionKey, []);
    } else {
      setSectionRows(sectionKey, [
        {'remark': kNoSituationText},
      ]);
    }
  }

  void setNarrativeContent(String sectionKey, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      setSectionRows(sectionKey, []);
    } else {
      setSectionRows(sectionKey, [
        {'content': text},
      ]);
    }
  }

  /// 从 1.1.0 单人数据包（.zip）载入草稿。
  Future<void> loadDraftFromLegacyPackageBytes(Uint8List bytes) async {
    final decoded = decodeLegacyPackage(bytes);
    final rows = extractLegacyPackageRecords(decoded);
    if (rows.length != 1) {
      throw const FormatException('个人草稿只接受单人包，请在单位汇聚页打开多人包');
    }
    final record = rows.first;
    if (record['PersonInfo'] is! Map) {
      throw const FormatException('数据包缺少基本情况（PersonInfo）');
    }
    for (final sec in kArchiveSections.skip(1)) {
      if (record.containsKey(sec.key) && record[sec.key] is! List) {
        throw const FormatException('数据包章节结构与个人填报编辑器不一致');
      }
    }
    _draft = record;
    _activeSectionIndex = 0;
    await saveNow();
  }

  /// 从个人详表 Excel（.xlsx）载入草稿。
  Future<void> loadDraftFromDetailExcelBytes(Uint8List bytes) async {
    final parsed = enrichRecordFromContext(parseDetailWorkbook(bytes));
    if (parsed['PersonInfo'] is! Map) {
      throw const FormatException('个人详表缺少基本情况（PersonInfo）');
    }
    for (final sec in kArchiveSections.skip(1)) {
      if (parsed.containsKey(sec.key) && parsed[sec.key] is! List) {
        throw const FormatException('个人详表章节结构与个人填报编辑器不一致');
      }
    }
    _draft = parsed;
    _activeSectionIndex = 0;
    await saveNow();
  }

  /// 智能识别文件类型（.xlsx 个人详表 或 1.1.0 .zip 单人档案包）并载入个人草稿。
  Future<String> loadDraftFromFileBytes(
    Uint8List bytes,
    String fileName,
  ) async {
    final lower = fileName.trim().toLowerCase();
    if (lower.endsWith('.xls')) {
      throw const FormatException('暂不支持旧版 .xls 二进制格式，请先在 Excel/WPS 中另存为 .xlsx 后再导入');
    }
    final looksLikePkZip =
        bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
    if (lower.endsWith('.xlsx') || looksLikePkZip) {
      await loadDraftFromDetailExcelBytes(bytes);
      return '个人详表';
    }
    await loadDraftFromLegacyPackageBytes(bytes);
    return '档案包';
  }

  /// 核验身份并构建 1.1.0 兼容的个人档案记录（同时自动落盘草稿）。
  Future<({String name, String number, Map<String, dynamic> record})>
  buildValidatedDraftRecord() async {
    final info = Map<String, dynamic>.from(personInfo);
    final verified = validateIdentity(
      info['name']?.toString(),
      info['idCard']?.toString(),
    );
    final now = DateTime.now();
    final record = <String, dynamic>{
      for (final sec in kArchiveSections.skip(1)) sec.key: <dynamic>[],
    };
    record.addAll(_draft);
    record['id'] = _draft['id'] ?? _randomHexId();
    record['name'] = verified.name;
    record['idCard'] = verified.number;
    record['work'] = (info['parentBranchName'] ?? '').toString();
    record['unit'] = (info['lzBranchName'] ?? '').toString();
    record['job'] = (info['job'] ?? '').toString();
    record['registerYear'] = now.year;
    record['registerTime'] = now.millisecondsSinceEpoch;
    record['delFlag'] = false;
    record['PersonInfo'] = {
      'idCardType': '',
      ...info,
      'name': verified.name,
      'idCard': verified.number,
      'pass': true,
    };

    _draft = record;
    await saveNow();
    return (name: verified.name, number: verified.number, record: record);
  }

  /// 核验身份并生成严格兼容内网 1.1.0 单机版的提交包（.zip）加密字节。
  Future<({String suggestedFileName, Uint8List bytes})>
  exportDraftPackageBytes() async {
    final built = await buildValidatedDraftRecord();
    final normalized = normalizeRecordForIntranetExport(built.record);
    final bytes = encodeLegacyPackage([normalized]);
    return (
      suggestedFileName: '${built.name}-个人档案提交包.zip',
      bytes: bytes,
    );
  }

  static String _randomHexId() {
    final rng = Random.secure();
    return List.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> resetDraft() async {
    _draft = {'PersonInfo': <String, dynamic>{}};
    _activeSectionIndex = 0;
    await saveNow();
  }

  void _scheduleAutoSave() {
    _saveHint = '正在自动保存草稿...';
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      saveNow();
    });
  }

  Future<void> saveNow() async {
    _debounce?.cancel();
    await _repository.saveDraft(_draft);
    _saveHint = '本地离线 · 草稿已自动保存';
    notifyListeners();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}
