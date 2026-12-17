// 基于标准 OOXML（archive + xml）的 Excel（.xlsx）人员名单与个人详表解析器。
// 完全免疫第三方 Excel 库对政务模板复杂样式表、宏及 `#REF!` 旧命名区域的崩溃问题，
// 规则严格对齐原 `archive.py`（roster）与 `detail_excel.py`（read_detail / canonical_row）。

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../config/sections.dart';
import '../domain/identity.dart';

/// Excel 工作表中文名 -> 规范章节 Key 映射（含历史模板别名）。
final Map<String, String> kExcelSheetToSectionKey = {
  for (final sec in kArchiveSections) sec.title: sec.key,
  '领导干部述职述廉情况': 'LeaderReportOnWorkAndMorality',
  '个人科研工作及经费情况（高校、科研）': 'ResearchFunds',
  '个人科研工作及经费情况（高校必填）': 'ResearchFunds',
};

/// 历史旧包与 Excel 中文字段对照（完全对齐 `detail_excel.py`）。
const Map<String, Map<String, String>> kLegacyFieldLabels = {
  'PersonInfo': {
    'birthplace': '出生地',
    'joinPartyTime': '入党时间',
    'joinWorkTime': '参加工作时间',
    'health': '健康状况',
    'ccpRepresentative': '中共党代表',
    'npc': '人大代表',
    'politicalAdvisors': '政协委员',
    'timeEducation': '全日制学历（学历学位）',
    'timeEducationSchool': '全日制教育（学习院校及专业）',
    'jobEducation': '在职教育（学历学位）',
    'jobEducationSchool': '在职教育（学习院校及专业）',
    'secondRank': '职级二级',
    'rankDetail': '职级详情',
    'rankPosition': '任职情况',
    'isInspectionCadre': '纪检监察干部',
    'secondSupervise': '监察类型',
    'cadreType': '干部管理权限',
    'firstHandType': '是否一把手',
    'isTeam': '是否班子成员',
    'pccm': '党委委员',
    'diccm': '纪委委员',
    'sex': '性别',
    'birth': '出生年月',
    'nation': '民族',
    'origin': '籍贯',
    'politicalVisage': '政治面貌',
    'originAddress': '户籍地址',
    'parentBranchName': '工作单位',
    'lzBranchName': '部门',
    'job': '职务',
    'rank': '职级',
  },
  'FamilyInfo': {
    'politicalVisage': '政治面貌',
    'education': '学历',
    'isChinaNationality': '是否中国国籍',
    'isLiveAbroad': '是否境外居住',
    'relativesWorkInTheUnit': '是否在本单位任职',
  },
  'YearCheckInfo': {'checkResult': '考核等次', 'yearTime': '考核年度'},
  'PersonParttime': {'unitName': '社会兼职单位名称'},
  'MarriageInfo': {
    'oldMarriage': '当前婚姻状况',
    'changeFlag': '本年度婚姻变化',
    'changeStatus': '变化状态',
  },
  'FamilyHouse': {
    'familyNemberName': '产权人',
    'familyNemberType': '称谓',
    'commonProperty': '共有产权情况',
    'propertySource': '房产来源（去向）',
    'houseAddress': '房产坐落地址',
    'areaTime': '建筑时间',
    'areaOfStructure': '建筑面积(m²)',
    'propertyType': '房产性质',
    'tradeTime': '交易时间',
    'capitalSource': '资金来源',
    'tradeEarnings': '交易金额',
  },
};

final Map<String, Map<String, String>> _labelToFieldBySection = _buildLabelMap();

Map<String, Map<String, String>> _buildLabelMap() {
  final map = <String, Map<String, String>>{
    'PersonInfo': {
      '姓名': 'name',
      '证件号码': 'idCard',
      '证件类别': 'idCardType',
      '证件类型': 'idCardType',
      '常住地址': 'address',
      '移动电话': 'mobilePhone',
      '单位': 'parentBranchName',
      '所在单位': 'parentBranchName',
      '单位名称': 'parentBranchName',
      '工作单位名称': 'parentBranchName',
      '所在部门': 'lzBranchName',
      '工作部门': 'lzBranchName',
      '部门名称': 'lzBranchName',
      '科室': 'lzBranchName',
      '所在科室': 'lzBranchName',
      '现任职务': 'job',
      '现职级': 'rank',
      '核定职级': 'rank',
      '身份证号码': 'idCard',
      '身份证号': 'idCard',
    },
    'FamilyInfo': {
      '与本人关系': 'relation',
      '姓名': 'name',
      '证件号码': 'idCard',
      '证件类型': 'cardType',
      '工作单位': 'workUnit',
      '职务': 'job',
      '职级': 'rank',
    },
    'ResumeInfo': {
      '开始时间': 'beginTime',
      '起始时间': 'beginTime',
      '结束时间': 'endTime',
      '截止时间': 'endTime',
      '单位': 'unit',
      '工作单位': 'unit',
      '职务': 'job',
      '职级': 'rank',
      '备注': 'remark',
    },
    'MarriageInfo': {'当前婚姻状况': 'marriage', '变化时间': 'changeTime'},
  };
  for (final entry in kLegacyFieldLabels.entries) {
    final sectionMap = map.putIfAbsent(entry.key, () => {});
    for (final kv in entry.value.entries) {
      sectionMap.putIfAbsent(kv.value, () => kv.key);
    }
  }
  return map;
}

/// 将单行中文字段名规范化为 1.1.0 规范英文字段名（对齐 `detail_excel.py`）。
Map<String, dynamic> canonicalizeSectionRow(
  String? sectionKey,
  Map<String, dynamic> row,
) {
  final fields = sectionKey != null ? _labelToFieldBySection[sectionKey] : null;
  final result = Map<String, dynamic>.from(row);
  if (sectionKey == 'PersonInfo' &&
      (result['parentBranchName'] == null ||
          result['parentBranchName'].toString().isEmpty) &&
      result['workUnit'] != null &&
      result['workUnit'].toString().isNotEmpty) {
    result['parentBranchName'] = result['workUnit'];
  }
  if (fields == null) return result;
  for (final entry in fields.entries) {
    final label = entry.key;
    final field = entry.value;
    if (label == field || !result.containsKey(label)) continue;
    final value = result[label];
    if (result[field] == null || result[field].toString().isEmpty) {
      result[field] = value;
    }
    if (value == null || value.toString().isEmpty || result[field] == value) {
      result.remove(label);
    }
  }
  for (final key in result.keys.toList()) {
    if (isPhoneFieldKeyOrLabel(key) && result[key] != null) {
      final cleaned = normalizePhoneNumber(result[key]);
      if (cleaned.isNotEmpty) {
        result[key] = cleaned;
      }
    }
  }
  return result;
}

/// 轻量级 OOXML `.xlsx` 读取器（返回 `工作表名 -> (行号1起 -> 列索引0起单元格文本)`）。
Map<String, Map<int, List<String>>> _readXlsxSheets(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('无法读取 Excel 工作簿，请确认为有效的 .xlsx 文件');
  }

  ArchiveFile? findEntry(String path) {
    final normalized = path.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    for (final f in zip.files) {
      if (f.name.replaceAll('\\', '/') == normalized) return f;
    }
    return null;
  }

  XmlDocument? parseXml(String path) {
    final f = findEntry(path);
    if (f == null) return null;
    final content = f.content;
    final raw = content is Uint8List ? content : Uint8List.fromList(content as List<int>);
    return XmlDocument.parse(utf8.decode(raw, allowMalformed: true));
  }

  final workbookDoc = parseXml('xl/workbook.xml');
  final relsDoc = parseXml('xl/_rels/workbook.xml.rels');
  if (workbookDoc == null || relsDoc == null) {
    throw const FormatException('Excel 文件缺少核心工作簿清单（xl/workbook.xml）');
  }

  // 1. 解析共享字符串表 xl/sharedStrings.xml
  final sharedStrings = <String>[];
  final ssDoc = parseXml('xl/sharedStrings.xml');
  if (ssDoc != null) {
    for (final si in ssDoc.findAllElements('si')) {
      final sb = StringBuffer();
      for (final t in si.findAllElements('t')) {
        sb.write(t.innerText);
      }
      sharedStrings.add(sb.toString());
    }
  }

  // 2. 识别日期样式索引（内置 14..22, 45..47 或自定义含 y/m/d 格式串）
  final dateStyleIndices = <int>{};
  final stylesDoc = parseXml('xl/styles.xml');
  if (stylesDoc != null) {
    final customDateFmtIds = <int>{};
    for (final nf in stylesDoc.findAllElements('numFmt')) {
      final id = int.tryParse(nf.getAttribute('numFmtId') ?? '');
      final code = (nf.getAttribute('formatCode') ?? '').toLowerCase();
      if (id != null &&
          (code.contains('yy') || code.contains('mm') || code.contains('dd')) &&
          !code.contains('general')) {
        customDateFmtIds.add(id);
      }
    }
    final cellXfs = stylesDoc.findAllElements('cellXfs').firstOrNull;
    if (cellXfs != null) {
      var idx = 0;
      for (final xf in cellXfs.childElements.where((e) => e.localName == 'xf')) {
        final fmtId = int.tryParse(xf.getAttribute('numFmtId') ?? '') ?? 0;
        final isBuiltinDate =
            (fmtId >= 14 && fmtId <= 22) || (fmtId >= 45 && fmtId <= 47);
        if (isBuiltinDate || customDateFmtIds.contains(fmtId)) {
          dateStyleIndices.add(idx);
        }
        idx++;
      }
    }
  }

  // 3. 解析 rId -> sheet 路径映射
  final relTargets = <String, String>{};
  for (final rel in relsDoc.findAllElements('Relationship')) {
    final id = rel.getAttribute('Id');
    final target = rel.getAttribute('Target');
    if (id != null && target != null) {
      final clean = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      relTargets[id] = clean.replaceAll('xl/xl/', 'xl/');
    }
  }

  int colLettersToIndex(String ref) {
    var col = 0;
    for (var i = 0; i < ref.length; i++) {
      final ch = ref.codeUnitAt(i);
      if (ch >= 65 && ch <= 90) {
        col = col * 26 + (ch - 64);
      } else if (ch >= 97 && ch <= 122) {
        col = col * 26 + (ch - 96);
      } else {
        break;
      }
    }
    return col - 1;
  }

  String formatExcelSerialDate(double serial) {
    // Excel 1900 日期系统基准（含 1900-02-29 闰年偏移）
    final days = serial.floor();
    final base = DateTime.utc(1899, 12, 30);
    final dt = base.add(Duration(days: days));
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String extractCellValue(XmlElement cell) {
    final type = cell.getAttribute('t');
    if (type == 'inlineStr') {
      final sb = StringBuffer();
      for (final t in cell.findAllElements('t')) {
        sb.write(t.innerText);
      }
      return sb.toString().trim();
    }
    final vElem = cell.childElements.where((e) => e.localName == 'v').firstOrNull;
    if (vElem == null) return '';
    final raw = vElem.innerText;
    if (type == 's') {
      final idx = int.tryParse(raw);
      if (idx != null && idx >= 0 && idx < sharedStrings.length) {
        return sharedStrings[idx].trim();
      }
      return '';
    }
    if (type == 'str' || type == 'e') {
      return raw.trim();
    }
    if (type == 'b') {
      return raw == '1' ? '是' : '否';
    }
    // 数值或日期序列号
    final numVal = double.tryParse(raw);
    if (numVal != null) {
      final styleIdx = int.tryParse(cell.getAttribute('s') ?? '');
      if (styleIdx != null &&
          dateStyleIndices.contains(styleIdx) &&
          numVal >= 1 &&
          numVal < 2958466) {
        return formatExcelSerialDate(numVal);
      }
      if (numVal == numVal.roundToDouble() && raw.contains('.')) {
        return numVal.toInt().toString();
      }
    }
    return raw.trim();
  }

  // 4. 遍历工作表
  final sheets = <String, Map<int, List<String>>>{};
  for (final sheetEl in workbookDoc.findAllElements('sheet')) {
    final name = sheetEl.getAttribute('name');
    final rId =
        sheetEl.getAttribute('id', namespace: '*') ??
        sheetEl.getAttribute('r:id');
    if (name == null || rId == null) continue;
    final targetPath = relTargets[rId];
    if (targetPath == null) continue;

    final sheetDoc = parseXml(targetPath);
    if (sheetDoc == null) continue;

    final rowMap = <int, List<String>>{};
    var autoRowNumber = 0;
    for (final rowEl in sheetDoc.findAllElements('row')) {
      autoRowNumber = int.tryParse(rowEl.getAttribute('r') ?? '') ?? (autoRowNumber + 1);
      final cells = <int, String>{};
      var maxCol = -1;
      var sequentialCol = 0;
      for (final c in rowEl.childElements.where((e) => e.localName == 'c')) {
        final ref = c.getAttribute('r');
        final colIdx = (ref != null && ref.isNotEmpty)
            ? colLettersToIndex(ref)
            : sequentialCol;
        sequentialCol = colIdx + 1;
        if (colIdx < 0) continue;
        final text = extractCellValue(c);
        if (text.isNotEmpty) {
          cells[colIdx] = text;
          if (colIdx > maxCol) maxCol = colIdx;
        }
      }
      if (maxCol >= 0) {
        final list = List<String>.filled(maxCol + 1, '');
        cells.forEach((k, v) => list[k] = v);
        rowMap[autoRowNumber] = list;
      }
    }
    sheets[name] = rowMap;
  }

  return sheets;
}

/// 人员名单解析单行结果
class ParsedRosterEntry {
  const ParsedRosterEntry({
    required this.lineNumber,
    this.error,
    this.name = '',
    this.number = '',
    this.unit = '',
    this.department = '',
    this.job = '',
    this.rank = '',
    this.extraDetails = const {},
  });

  final int lineNumber;
  final String? error;
  final String name;
  final String number;
  final String unit;
  final String department;
  final String job;
  final String rank;
  final Map<String, dynamic> extraDetails;

  bool get isValid => error == null;
}

/// 解析人员名单工作簿（必须包含「人员列表」工作表，A 列姓名、C 列身份证号）。
List<ParsedRosterEntry> parseRosterWorkbook(Uint8List bytes) {
  final sheets = _readXlsxSheets(bytes);
  final sheet = sheets['人员列表'];
  if (sheet == null) {
    throw const FormatException('工作簿缺少「人员列表」工作表');
  }

  final sortedLines = sheet.keys.toList()..sort();
  int? headerLine;
  for (final line in sortedLines) {
    if (line > 10) break;
    final row = sheet[line]!;
    if (row.isNotEmpty && row[0].trim() == '姓名') {
      headerLine = line;
      break;
    }
  }
  if (headerLine == null) {
    throw const FormatException('未找到 A 列的「姓名」表头');
  }

  final headers = sheet[headerLine]!.map((s) => s.trim()).toList();
  final dataLines = sortedLines.where((l) => l > headerLine!).toList();

  final counts = <String, int>{};
  for (final line in dataLines) {
    final row = sheet[line]!;
    final raw = row.length > 2 ? row[2].trim().toUpperCase() : '';
    counts[raw] = (counts[raw] ?? 0) + 1;
  }

  String cellAt(List<String> row, int idx) {
    return idx >= 0 && idx < row.length ? row[idx].trim() : '';
  }

  int colFor(String label, int fallback) {
    final idx = headers.indexOf(label);
    return idx >= 0 ? idx : fallback;
  }

  final unitCol = colFor('工作单位', 8);
  final deptCol = colFor('部门', 9);
  final jobCol = colFor('职务', 10);
  final rankCol = colFor('职级', 12);

  final results = <ParsedRosterEntry>[];
  for (final line in dataLines) {
    final row = sheet[line]!;
    if (!row.any((v) => v.trim().isNotEmpty)) continue;

    final rawName = row.isNotEmpty ? row[0].trim() : '';
    final rawId = row.length > 2 ? row[2].trim() : '';
    try {
      final verified = validateIdentity(rawName, rawId);
      if ((counts[verified.number] ?? 0) > 1) {
        results.add(
          ParsedRosterEntry(lineNumber: line, error: '名单批次内身份证重复'),
        );
        continue;
      }

      final rawExtra = <String, dynamic>{};
      for (var c = 0; c < headers.length; c++) {
        final label = headers[c];
        final value = cellAt(row, c);
        if (label.isNotEmpty && value.isNotEmpty) {
          rawExtra[label] = value;
        }
      }
      final canonical = canonicalizeSectionRow('PersonInfo', rawExtra);
      for (final core in const [
        'name',
        'idCard',
        'parentBranchName',
        'lzBranchName',
        'job',
        'rank',
      ]) {
        canonical.remove(core);
      }

      results.add(
        ParsedRosterEntry(
          lineNumber: line,
          name: verified.name,
          number: verified.number,
          unit: cellAt(row, unitCol),
          department: cellAt(row, deptCol),
          job: cellAt(row, jobCol),
          rank: cellAt(row, rankCol),
          extraDetails: canonical,
        ),
      );
    } on FormatException catch (e) {
      results.add(ParsedRosterEntry(lineNumber: line, error: e.message));
    }
  }
  return results;
}

/// 解析个人详表工作簿（.xlsx）为 1.1.0 兼容记录对象。
Map<String, dynamic> parseDetailWorkbook(Uint8List bytes) {
  final sheets = _readXlsxSheets(bytes);
  if (!sheets.containsKey('基本情况')) {
    throw const FormatException('个人详表缺少「基本情况」工作表');
  }

  final record = <String, dynamic>{};
  final extraSheets = <String, List<Map<String, dynamic>>>{};

  for (final entry in sheets.entries) {
    final sheetTitle = entry.key;
    final rowMap = entry.value;
    if (rowMap.isEmpty) continue;

    final sortedLines = rowMap.keys.toList()..sort();
    final sectionKey = kExcelSheetToSectionKey[sheetTitle];
    final fieldMap =
        sectionKey != null ? (_labelToFieldBySection[sectionKey] ?? const {}) : const {};

    var headerLine = sortedLines.first;
    if (sectionKey == 'PersonInfo') {
      var found = false;
      for (final line in sortedLines) {
        if (line > 10) break;
        final keys = rowMap[line]!.map((v) {
          final text = v.trim();
          return fieldMap[text] ?? text;
        }).toSet();
        if (keys.contains('name') && keys.contains('idCard')) {
          headerLine = line;
          found = true;
          break;
        }
      }
      if (!found) {
        throw const FormatException('「基本情况」前 10 行未找到姓名和证件号码表头');
      }
    }

    final headers = rowMap[headerLine]!.map((v) => v.trim()).toList();
    final entries = <Map<String, dynamic>>[];

    for (final line in sortedLines.where((l) => l > headerLine)) {
      final values = rowMap[line]!;
      final parsedRow = <String, dynamic>{};
      final limit = headers.length < values.length ? headers.length : values.length;
      for (var c = 0; c < limit; c++) {
        final label = headers[c];
        final text = values[c].trim();
        if (label.isNotEmpty && text.isNotEmpty) {
          parsedRow[label] = text;
        }
      }
      if (parsedRow.isNotEmpty) {
        parsedRow['_source'] = '$sheetTitle!第 $line 行';
        entries.add(canonicalizeSectionRow(sectionKey, parsedRow));
      }
    }

    if (sectionKey == 'PersonInfo') {
      if (entries.length != 1) {
        throw const FormatException('「基本情况」须且只能填写一人');
      }
      record['PersonInfo'] = entries.first;
    } else if (entries.isNotEmpty) {
      if (sectionKey != null) {
        final existing = (record[sectionKey] as List<Map<String, dynamic>>?) ?? [];
        existing.addAll(entries);
        record[sectionKey] = existing;
      } else {
        extraSheets[sheetTitle] = entries;
      }
    }
  }

  if (extraSheets.isNotEmpty) {
    record['ExcelSheets'] = extraSheets;
  }
  return enrichRecordFromContext(record);
}

/// 当个人详表「基本情况」缺少性别、出生日期、工作单位、职务、职级时，
/// 按身份证号与「个人简历（ResumeInfo）」最新任职记录自动兜底补齐（绝不覆盖已有明确字段）。
Map<String, dynamic> enrichRecordFromContext(Map<String, dynamic> rawRecord) {
  final record = Map<String, dynamic>.from(rawRecord);
  final rawInfo = record['PersonInfo'];
  if (rawInfo is! Map) return record;
  final info = canonicalizeSectionRow(
    'PersonInfo',
    Map<String, dynamic>.from(rawInfo),
  );

  bool isMissing(dynamic v) {
    final s = (v ?? '').toString().trim();
    return s.isEmpty || s == '—';
  }

  final idCard = (info['idCard'] ?? '').toString().trim().toUpperCase();
  if (isMissing(info['sex'])) {
    final sex = extractSexFromIdCard(idCard);
    if (sex.isNotEmpty) info['sex'] = sex;
  }
  if (isMissing(info['birth'])) {
    final birth = extractBirthFromIdCard(idCard);
    if (birth.isNotEmpty) info['birth'] = birth;
  }
  if (isMissing(info['politicalVisage']) && !isMissing(info['joinPartyTime'])) {
    final jp = info['joinPartyTime'].toString().trim();
    if (jp != '无') info['politicalVisage'] = '中共党员';
  }
  if (!isMissing(info['mobilePhone'])) {
    final normalizedPhone = normalizePhoneNumber(info['mobilePhone']);
    if (normalizedPhone.isNotEmpty) {
      info['mobilePhone'] = normalizedPhone;
    }
  }

  // 从「个人简历」抽取最新任职补充缺失的工作单位、部门、职务与职级
  final needUnit = isMissing(info['parentBranchName']);
  final needDept = isMissing(info['lzBranchName']);
  final needJob = isMissing(info['job']);
  final needRank = isMissing(info['rank']);
  if (needUnit || needDept || needJob || needRank) {
    final rawResume = record['ResumeInfo'];
    if (rawResume is List && rawResume.isNotEmpty) {
      final resumeRows = rawResume
          .whereType<Map>()
          .map((r) => canonicalizeSectionRow('ResumeInfo', Map<String, dynamic>.from(r)))
          .where((r) {
            final u = (r['unit'] ?? '').toString().trim();
            final j = (r['job'] ?? '').toString().trim();
            final rk = (r['rank'] ?? '').toString().trim();
            return (u.isNotEmpty && u != '无') ||
                (j.isNotEmpty && j != '无') ||
                (rk.isNotEmpty && rk != '无');
          })
          .toList();

      if (resumeRows.isNotEmpty) {
        Map<String, dynamic>? latest;
        // 1) 优先取截止时间为「至今 / 现在 / 空白」的最后一条在职记录
        for (final row in resumeRows.reversed) {
          final end = (row['endTime'] ?? '').toString().trim();
          if (end.isEmpty || end.contains('至今') || end.contains('现在')) {
            latest = row;
            break;
          }
        }
        // 2) 若没有「至今」，按截止时间 / 起始时间降序选最新一条（同时间取靠后记录）
        if (latest == null) {
          String sortKey(Map<String, dynamic> r) {
            final end = (r['endTime'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
            final begin = (r['beginTime'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
            return end.isNotEmpty ? end.padRight(8, '0') : begin.padRight(8, '0');
          }

          latest = resumeRows.first;
          var bestKey = sortKey(latest);
          for (var i = 1; i < resumeRows.length; i++) {
            final k = sortKey(resumeRows[i]);
            if (k.compareTo(bestKey) >= 0) {
              bestKey = k;
              latest = resumeRows[i];
            }
          }
        }

        final chosen = latest!;
        final rUnit = (chosen['unit'] ?? '').toString().trim();
        final rDept = (chosen['department'] ?? chosen['部门'] ?? '').toString().trim();
        final rJob = (chosen['job'] ?? '').toString().trim();
        final rRank = (chosen['rank'] ?? '').toString().trim();
        if (needUnit && rUnit.isNotEmpty && rUnit != '无') {
          info['parentBranchName'] = rUnit;
        }
        if (needDept && rDept.isNotEmpty && rDept != '无') {
          info['lzBranchName'] = rDept;
        }
        if (needJob && rJob.isNotEmpty && rJob != '无') {
          info['job'] = rJob;
        }
        if (needRank && rRank.isNotEmpty && rRank != '无') {
          info['rank'] = rRank;
        }
      }
    }
  }

  record['PersonInfo'] = info;
  return record;
}

/// 轻量识别 Excel 工作簿类型：'roster'（人员名单）、'detail'（个人详表）或 'unknown'。
String detectWorkbookKind(Uint8List bytes) {
  try {
    final sheets = _readXlsxSheets(bytes);
    if (sheets.containsKey('基本情况')) return 'detail';
    if (sheets.containsKey('人员列表')) return 'roster';
    return 'unknown';
  } catch (_) {
    return 'unknown';
  }
}
