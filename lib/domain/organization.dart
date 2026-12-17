import 'models.dart';

/// 组织机构树全层级索引与智能匹配引擎。
///
/// 支持任意 2~5 级嵌套树（例如：`新干县 / 乡（镇、街道） / 七琴镇人民政府 / 直属机构 / XX村委会`
/// 或 `新干县 / 县直单位 / XX局 / 内设部门 / XX二级单位`）：
/// - 所有非根、非容器节点均可作为归属目标；
/// - 优先命中人工映射记忆，其次用单位名在全树（含内设部门/直属机构下的二级单位）定位节点，
///   再仅在该单位子树内匹配部门；
/// - 单位未命中时严禁拿「单位领导/内设部门/办公室」等通用名全树搜索。

/// 通用部门、分类容器与跨单位重复机构名黑名单。
/// 当「工作单位」未命中时，严禁拿这些通用名全树模糊搜索，也不应将其作为单位级人工映射记忆。
const Set<String> kGenericOrgNodeNames = {
  '单位领导',
  '班子成员',
  '领导班子',
  '内设部门',
  '内设机构',
  '内设股室',
  '内设科室',
  '内设部门或直属机构',
  '直属机构',
  '直属单位',
  '下属单位',
  '下属二级单位',
  '下属事业单位',
  '派出机构',
  '二级机构',
  '二级单位',
  '所属机构',
  '所属单位',
  '事业单位',
  '股室',
  '科室',
  '办公室',
  '党政办',
  '党政办公室',
  '党建办',
  '综合股',
  '综合室',
  '财务室',
  '财务股',
  '财务科',
  '财务处',
  '财政所',
  '政工股',
  '政工科',
  '人事股',
  '人事科',
  '人事处',
  '综合科',
  '综合处',
  '宣传部',
  '组织部',
  '统战部',
  '保卫科',
  '后勤部',
  '后勤科',
  '纪检室',
  '监察室',
  '纪检监察室',
  '党办',
  '院办',
  '校办',
  '机关党委',
  '工会',
  '村委会',
  '居委会',
  '社区',
};

/// 单字行政区划（省/市/县/区）后紧跟下列固定党政机构词时，不得将单字行政区划切掉
/// （避免将「县委宣传部」误切为「委宣传部」）。
const List<String> _kProtectedAdminHeads = [
  '委',
  '政府',
  '人大',
  '政协',
  '纪委',
  '监委',
  '法院',
  '检察院',
  '人武',
  '总工会',
  '党校',
];

const Set<String> _kContainerFolderNames = {
  '内设部门',
  '内设机构',
  '内设股室',
  '内设科室',
  '内设部门或直属机构',
  '直属机构',
  '直属单位',
  '下属单位',
  '下属二级单位',
  '下属事业单位',
  '派出机构',
  '二级机构',
  '二级单位',
  '所属机构',
  '所属单位',
  '事业单位',
  '村委会',
  '社区',
};

bool isGenericOrgNodeName(String? value) {
  final norm = normalizeOrgName(value);
  return norm.isEmpty || kGenericOrgNodeNames.contains(norm);
}

String normalizeOrgName(String? value) {
  if (value == null) return '';
  final sb = StringBuffer();
  for (final rune in value.runes) {
    if (rune == 0x3000 ||
        rune == 0x20 ||
        rune == 0x09 ||
        rune == 0x0A ||
        rune == 0x0D) {
      continue;
    }
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      sb.writeCharCode(rune - 0xFEE0);
    } else {
      sb.writeCharCode(rune);
    }
  }
  return sb.toString();
}

/// 去除半角/全角（已归一化为半角）括号注记，例如 `农业技术推广中心(挂牌XX)` -> `农业技术推广中心`。
String _stripBrackets(String norm) {
  final stripped = norm.replaceAll(RegExp(r'\([^()]*\)'), '');
  return stripped.isNotEmpty ? stripped : norm;
}

/// 去掉村委会/社区/政府等常见表述差异后缀，用于容错比对（如「幸福村」与「幸福村村民委员会」）。
String _stripOrgAliasSuffix(String norm) {
  const suffixes = [
    '村民委员会',
    '居民委员会',
    '村委会',
    '居委会',
    '人民政府',
    '办事处',
  ];
  for (final s in suffixes) {
    if (norm.length > s.length + 1 && norm.endsWith(s)) {
      return norm.substring(0, norm.length - s.length);
    }
  }
  return norm;
}

/// 组织匹配结果：唯一命中 [matchedCode] 或存在多个同名候选 [ambiguousCandidates]。
class OrgMatchResult {
  const OrgMatchResult({
    this.matchedCode,
    this.unit = '',
    this.department = '',
    this.ambiguousCandidates = const [],
  });

  final String? matchedCode;
  final String unit;
  final String department;
  final List<String> ambiguousCandidates;

  bool get isMatched => matchedCode != null;
  bool get isAmbiguous => matchedCode == null && ambiguousCandidates.length > 1;
}

class OrganizationIndex {
  OrganizationIndex(this.root) {
    if (root != null) {
      _initAdminPrefixes(root!);
      _build(root!, null, null, const []);
      _sortedUnitPrefixes = _unitCodesByPrefix.keys.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
    }
  }

  final OrgNode? root;
  final Map<String?, List<String>> children = {};
  final Map<String, String> labels = {};
  final Map<String, String> paths = {};
  final Map<String, String?> parents = {};
  final Map<String, List<String>> _ancestorLabels = {};
  final Map<String, ({String unit, String department})> targets = {};
  final Map<String, Set<String>> _units = {};
  final Map<(String, String), Set<String>> _departments = {};

  /// 从组织树根节点动态提取的行政区划前缀（如 `['新干县', '县']`），按长度降序排列。
  final List<String> _adminPrefixes = [];
  String _rootAdminName = '';
  String _rootAdminSuffix = '';

  /// 实体单位级节点编码集合（用于匹配「工作单位」时优先于内设部门）
  final Set<String> _unitNodeCodes = {};

  /// 全树所有非根非容器节点按规范化名称索引（含 3/4/5 级直属机构、内设部门下二级单位、村委会等）
  final Map<String, Set<String>> _nodesByName = {};

  /// 按去括号与去本级行政区划前缀后的核心名称索引（不含通用机构名）
  final Map<String, Set<String>> _nodesByCoreName = {};

  /// 按去常见后缀后的核心名索引（如 `幸福村` 对应 `幸福村委会`/`幸福村村民委员会`）
  final Map<String, Set<String>> _nodesByAlias = {};

  /// 实体单位名称/简称 -> 节点编码映射，用于拆解「XX局YY中心」「XX镇财政所」等连写单位名
  final Map<String, Set<String>> _unitCodesByPrefix = {};
  List<String> _sortedUnitPrefixes = const [];

  void _initAdminPrefixes(OrgNode rootNode) {
    final rootNorm = _stripBrackets(normalizeOrgName(rootNode.name));
    if (rootNorm.isEmpty) return;
    _rootAdminName = rootNorm;
    _rootAdminSuffix = '';
    final set = <String>{};
    if (rootNorm.length >= 2) {
      set.add(rootNorm);
    }
    for (final suffix in const ['省', '市', '县', '区']) {
      if (rootNorm.endsWith(suffix) && rootNorm.length > 1) {
        _rootAdminSuffix = suffix;
        set.add(suffix);
        break;
      }
    }
    _adminPrefixes
      ..clear()
      ..addAll(set)
      ..sort((a, b) => b.length.compareTo(a.length));
  }

  bool _startsWithProtectedAdminHead(String rest) {
    for (final head in _kProtectedAdminHeads) {
      if (rest.startsWith(head)) return true;
    }
    return false;
  }

  String _stripAdminPrefix(String norm) {
    for (final prefix in _adminPrefixes) {
      if (prefix.isNotEmpty &&
          norm.startsWith(prefix) &&
          norm.length - prefix.length >= 2) {
        final rest = norm.substring(prefix.length);
        // 单字行政区划（如「县」）后接「委/政府/纪委」等固定简称时不可强行剥离
        if (prefix.length == 1 && _startsWithProtectedAdminHead(rest)) {
          continue;
        }
        return rest;
      }
    }
    return norm;
  }

  /// 提取规范化核心名集合（兼容「中共XX县委宣传部」<->「XX县委宣传部」<->「县委宣传部」等党政简称）
  Set<String> _extractCoreNames(String norm) {
    final out = <String>{};
    final noBracket = _stripBrackets(norm);
    if (noBracket.length < 2) return out;
    out.add(noBracket);

    void addVariants(String s) {
      if (s.length < 2) return;
      out.add(s);
      // 处理「中共XX县委...」「XX县委...」->「县委...」，以及「XX县政府/纪委...」->「县政府/纪委...」
      if (_rootAdminName.isNotEmpty &&
          _rootAdminSuffix.isNotEmpty &&
          s.startsWith(_rootAdminName) &&
          s.length > _rootAdminName.length) {
        final tail = s.substring(_rootAdminName.length);
        if (_startsWithProtectedAdminHead(tail)) {
          final shortHead = '$_rootAdminSuffix$tail';
          if (shortHead.length >= 2) {
            out.add(shortHead);
          }
          // 同步兼容「XX县委员会宣传部」->「县委宣传部」
          if (tail.startsWith('委员会') && tail.length > 3) {
            out.add('$_rootAdminSuffix委${tail.substring(3)}');
          }
        }
      }
      final stripped = _stripAdminPrefix(s);
      if (stripped.length >= 2) {
        out.add(stripped);
      }
    }

    addVariants(noBracket);
    if (noBracket.startsWith('中共') && noBracket.length > 3) {
      addVariants(noBracket.substring(2));
    }
    return out;
  }

  /// 判断前缀是否为纯行政区划或党政冠词（如「中共」「新干县」「江西省」「吉安市」）。
  bool _isAdminOrPartyPrefix(String prefix) {
    var p = _stripBrackets(prefix);
    if (p.isEmpty) return true;
    if (p == '中共') return true;
    if (p.startsWith('中共')) {
      p = p.substring(2);
      if (p.isEmpty) return true;
    }
    if (_adminPrefixes.contains(p)) return true;
    // 允许如「江西省」「吉安市」「江西省吉安市新干县」等纯多级行政区划前缀
    final reg = RegExp(r'^[\u4e00-\u9fa5]{2,8}[省市区县]$');
    if (reg.hasMatch(p)) return true;
    return false;
  }

  /// 校验复合名拆出的前缀是否归属于目标节点的任一非根祖先节点。
  bool _prefixMatchesAncestor(String code, String prefix) {
    final pNorm = _stripBrackets(prefix);
    if (pNorm.length < 2 || isGenericOrgNodeName(pNorm)) return false;
    final pForms = <String>{
      pNorm,
      ..._extractCoreNames(pNorm),
      _stripOrgAliasSuffix(pNorm),
      _stripOrgAliasSuffix(_stripAdminPrefix(pNorm)),
    }..removeWhere((s) => s.length < 2 || isGenericOrgNodeName(s));
    if (pForms.isEmpty) return false;

    final ancestors = _ancestorLabels[code] ?? const [];
    // 跳过根节点（索引 0，全县共用，不具备跨单位区分力）
    for (var i = 1; i < ancestors.length; i++) {
      final ancNorm = _stripBrackets(normalizeOrgName(ancestors[i]));
      if (ancNorm.length < 2 || _kContainerFolderNames.contains(ancNorm)) {
        continue;
      }
      final ancForms = <String>{
        ancNorm,
        ..._extractCoreNames(ancNorm),
        _stripOrgAliasSuffix(ancNorm),
        _stripOrgAliasSuffix(_stripAdminPrefix(ancNorm)),
      }..removeWhere((s) => s.length < 2 || _kContainerFolderNames.contains(s));

      for (final pf in pForms) {
        if (ancForms.contains(pf)) return true;
        if (pf.length >= 3) {
          for (final af in ancForms) {
            if (af.contains(pf) || (af.length >= 3 && pf.contains(af))) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  /// 当候选同时包含实体单位节点与内设部门节点时，优先保留实体单位节点。
  Set<String> _preferUnitNodes(Set<String> candidates) {
    if (candidates.length <= 1) return candidates;
    final unitOnly = candidates.where(_unitNodeCodes.contains).toSet();
    return unitOnly.isNotEmpty ? unitOnly : candidates;
  }

  bool _isUsableTarget(String code) {
    if (!targets.containsKey(code)) return false;
    final norm = normalizeOrgName(labels[code]);
    return norm.isNotEmpty && !_kContainerFolderNames.contains(norm);
  }

  void _registerUnitPrefixes(String code, String normName) {
    final noBracket = _stripBrackets(normName);
    final candidates = <String>{
      normName,
      noBracket,
      _stripAdminPrefix(noBracket),
      _stripOrgAliasSuffix(noBracket),
      _stripOrgAliasSuffix(_stripAdminPrefix(noBracket)),
    };
    for (final p in candidates) {
      if (p.length >= 2 && !isGenericOrgNodeName(p)) {
        _unitCodesByPrefix.putIfAbsent(p, () => {}).add(code);
      }
    }
  }

  void _build(
    OrgNode node,
    String? parentCode,
    String? activeUnitCode,
    List<String> ancestorNames,
  ) {
    final code = node.code.isNotEmpty ? node.code : 'local:${labels.length}';
    if (labels.containsKey(code)) {
      throw const FormatException('组织机构包包含重复机构编码');
    }
    labels[code] = node.name;
    parents[code] = parentCode;
    paths[code] =
        parentCode == null ? node.name : '${paths[parentCode]} / ${node.name}';
    _ancestorLabels[code] = ancestorNames;
    children.putIfAbsent(parentCode, () => []).add(code);

    var currentUnit = activeUnitCode;
    final kind = node.type;
    final normName = normalizeOrgName(node.name);
    final isContainer = _kContainerFolderNames.contains(normName);

    if (parentCode != null && !isContainer && normName.isNotEmpty) {
      // 全树任意非根非容器节点均进入名称、别名与去前缀核心名索引（含直属机构与内设部门下的二级单位）
      _nodesByName.putIfAbsent(normName, () => {}).add(code);
      final alias = _stripOrgAliasSuffix(normName);
      if (alias.isNotEmpty && alias != normName) {
        _nodesByAlias.putIfAbsent(alias, () => {}).add(code);
      }
      for (final core in _extractCoreNames(normName)) {
        if (core.length >= 2 && !isGenericOrgNodeName(core)) {
          _nodesByCoreName.putIfAbsent(core, () => {}).add(code);
        }
      }
    }

    if (kind == 'unit' ||
        (kind.isEmpty && currentUnit == null && parentCode != null)) {
      // 若外层已有上级 unit（如 乡（镇、街道） 下挂 某镇人民政府），优先把当前实体单位作为所属 unit
      final parentUnitLabel =
          currentUnit != null ? labels[currentUnit]! : '';
      currentUnit = code;
      _unitNodeCodes.add(code);
      _units.putIfAbsent(normName, () => {}).add(code);
      _registerUnitPrefixes(code, normName);
      targets[code] = parentUnitLabel.isNotEmpty
          ? (unit: node.name, department: '')
          : (unit: node.name, department: '');
      if (parentCode != null && parents[parentCode] != null) {
        _departments.putIfAbsent((parentCode, normName), () => {}).add(code);
      }
    } else if (parentCode != null) {
      // 任意层级下属节点（dept / group / village / 内设部门下二级单位）均登记为可归属目标
      final ownerUnitCode = currentUnit ?? parentCode;
      final ownerUnitName = labels[ownerUnitCode] ?? '';
      _departments.putIfAbsent((ownerUnitCode, normName), () => {}).add(code);
      if (parentCode != ownerUnitCode) {
        _departments.putIfAbsent((parentCode, normName), () => {}).add(code);
      }
      // 对于内设部门或直属机构下的二级单位/村委会，
      // 展示单位尽量取最近的实体上级（跳过“内设部门”“直属机构”等纯分类容器）
      final displayUnit = _pickDisplayUnit(parentCode, ownerUnitName);
      targets[code] = (unit: displayUnit, department: node.name);
    }

    final nextAncestors = [...ancestorNames, node.name];
    for (final child in node.children) {
      _build(child, code, currentUnit, nextAncestors);
    }
  }

  String _pickDisplayUnit(String parentCode, String fallbackUnit) {
    String? cursor = parentCode;
    while (cursor != null && parents[cursor] != null) {
      final name = (labels[cursor] ?? '').trim();
      if (name.isNotEmpty && !_kContainerFolderNames.contains(normalizeOrgName(name))) {
        return name;
      }
      cursor = parents[cursor];
    }
    return fallbackUnit;
  }

  int get nodeCount => labels.length;

  /// 按工作单位 + 部门匹配唯一机构编码（无唯一匹配或存在歧义返回 null）。
  String? match(
    String unit,
    String department, {
    List<String> contextHints = const [],
    Map<String, String> customMappings = const {},
  }) {
    return matchDetailed(
      unit,
      department,
      contextHints: contextHints,
      customMappings: customMappings,
    ).matchedCode;
  }

  /// 匹配唯一目标并返回规范化的 `(code, unit, department)`；未命中或存在同名歧义返回 null。
  ({String code, String unit, String department})? matchTarget(
    String unit,
    String department, {
    List<String> contextHints = const [],
    Map<String, String> customMappings = const {},
  }) {
    final res = matchDetailed(
      unit,
      department,
      contextHints: contextHints,
      customMappings: customMappings,
    );
    if (!res.isMatched) return null;
    return (
      code: res.matchedCode!,
      unit: res.unit,
      department: res.department,
    );
  }

  /// 完整智能匹配：
  /// 1. 优先命中人工记忆映射 [customMappings]；
  /// 2. 再用单位名在全树（含内设部门/直属机构下级单位）定位单位节点，并仅在该单位子树内匹配部门；
  /// 3. 对组合写法（`XX局/YY中心`、`XX局（YY中心）`、`XX局YY中心`、`XX镇财政所`）在确保安全前缀命中时拆解定位；
  /// 4. 单位未命中或为通用名称时，严禁拿通用部门名全树搜索。
  OrgMatchResult matchDetailed(
    String unit,
    String department, {
    List<String> contextHints = const [],
    Map<String, String> customMappings = const {},
  }) {
    final unitKey = normalizeOrgName(unit);
    final deptKey = normalizeOrgName(department);
    if (unitKey.isEmpty && deptKey.isEmpty) {
      return const OrgMatchResult();
    }

    OrgMatchResult toMatchedResult(String code) {
      final t = targets[code]!;
      return OrgMatchResult(
        matchedCode: code,
        unit: t.unit,
        department: t.department,
      );
    }

    Set<String> extractDeptCompareForms(String norm, List<String> ownerPrefixes) {
      final forms = <String>{};
      void addBaseForms(String s) {
        if (s.isEmpty) return;
        forms.add(s);
        final noBr = _stripBrackets(s);
        if (noBr.length >= 2) forms.add(noBr);
        final adm = _stripAdminPrefix(noBr);
        if (adm.length >= 2) forms.add(adm);
        final alias = _stripOrgAliasSuffix(noBr);
        if (alias.length >= 2) forms.add(alias);
        final admAlias = _stripOrgAliasSuffix(adm);
        if (admAlias.length >= 2) forms.add(admAlias);
      }

      addBaseForms(norm);
      final noBr = _stripBrackets(norm);
      for (final op in ownerPrefixes) {
        if (op.length >= 2 &&
            noBr.startsWith(op) &&
            noBr.length - op.length >= 2) {
          addBaseForms(noBr.substring(op.length));
        }
      }
      return forms;
    }

    Set<String> matchDeptInSubtree(String ownerCode, String targetDeptKey) {
      if (targetDeptKey.isEmpty ||
          targetDeptKey == normalizeOrgName(labels[ownerCode])) {
        return const {};
      }
      final hits = <String>{};
      final direct = _departments[(ownerCode, targetDeptKey)];
      if (direct != null) {
        hits.addAll(direct.where(_isUsableTarget));
      }
      if (hits.isNotEmpty) return hits;

      final sub = subtree(ownerCode);
      final exact = _nodesByName[targetDeptKey];
      if (exact != null) {
        hits.addAll(exact.where((c) => c != ownerCode && sub.contains(c) && _isUsableTarget(c)));
      }
      if (hits.isNotEmpty) return hits;

      final alias = _stripOrgAliasSuffix(targetDeptKey);
      if (alias.length >= 2) {
        final byAlias = _nodesByAlias[alias];
        if (byAlias != null) {
          hits.addAll(byAlias.where((c) => c != ownerCode && sub.contains(c) && _isUsableTarget(c)));
        }
        final byAliasName = _nodesByName[alias];
        if (byAliasName != null) {
          hits.addAll(byAliasName.where((c) => c != ownerCode && sub.contains(c) && _isUsableTarget(c)));
        }
        if (hits.isNotEmpty) return hits;
      }

      // 3) 去括号 + 去行政区划前缀 + 去所在单位前缀后的核心名精确匹配
      final ownerNorm = normalizeOrgName(labels[ownerCode] ?? '');
      final ownerNoBracket = _stripBrackets(ownerNorm);
      final ownerPrefixes = <String>{
        ownerNorm,
        ownerNoBracket,
        _stripAdminPrefix(ownerNoBracket),
        _stripOrgAliasSuffix(ownerNoBracket),
        _stripOrgAliasSuffix(_stripAdminPrefix(ownerNoBracket)),
      }.where((s) => s.length >= 2 && !isGenericOrgNodeName(s)).toList()
        ..sort((a, b) => b.length.compareTo(a.length));

      final targetForms = extractDeptCompareForms(targetDeptKey, ownerPrefixes);
      for (final c in sub) {
        if (c == ownerCode || !_isUsableTarget(c)) continue;
        final candNorm = normalizeOrgName(labels[c]);
        final candForms = extractDeptCompareForms(candNorm, ownerPrefixes);
        if (candForms.any(targetForms.contains)) {
          hits.add(c);
        }
      }
      if (hits.isNotEmpty) return hits;

      // 4) 子树内双向后缀容错（仅保留匹配长度最长的一组）
      final targetCore = _stripAdminPrefix(_stripBrackets(targetDeptKey));
      if (targetCore.length >= 2) {
        var bestLen = 0;
        final suffixHits = <String>{};
        for (final c in sub) {
          if (c == ownerCode || !_isUsableTarget(c)) continue;
          final candCore = _stripAdminPrefix(_stripBrackets(normalizeOrgName(labels[c])));
          if (candCore.length < 2) continue;
          var matchedLen = 0;
          if (targetCore.endsWith(candCore)) {
            matchedLen = candCore.length;
          } else if (candCore.endsWith(targetCore) && targetCore.length >= 3) {
            matchedLen = targetCore.length;
          }
          if (matchedLen > 0) {
            if (matchedLen > bestLen) {
              bestLen = matchedLen;
              suffixHits
                ..clear()
                ..add(c);
            } else if (matchedLen == bestLen) {
              suffixHits.add(c);
            }
          }
        }
        if (suffixHits.isNotEmpty) return suffixHits;
      }

      return const {};
    }

    OrgMatchResult resolveCandidates(Set<String> rawCandidates) {
      final valid = rawCandidates.where(_isUsableTarget).toList();
      if (valid.isEmpty) return const OrgMatchResult();
      if (valid.length == 1) {
        return toMatchedResult(valid.first);
      }

      // 若存在多个同名候选（如不同乡镇同名村委会），尝试用详表自身上下文线索唯一消歧
      final allHints = <String>[
        if (unit.trim().isNotEmpty) unit.trim(),
        if (department.trim().isNotEmpty) department.trim(),
        ...contextHints,
      ].map(normalizeOrgName).where((s) => s.isNotEmpty).toList();

      if (allHints.isNotEmpty) {
        final narrowed = <String>[];
        for (final code in valid) {
          final ancestors = _ancestorLabels[code] ?? const [];
          var hit = false;
          // 跳过根节点（通常全县同名），用乡镇/局委等上级祖先名称匹配线索
          for (var i = 1; i < ancestors.length; i++) {
            final ancNorm = normalizeOrgName(ancestors[i]);
            final ancCore = _stripOrgAliasSuffix(ancNorm);
            if (ancCore.length < 2) continue;
            for (final hint in allHints) {
              if (hint.contains(ancNorm) ||
                  (ancCore.length >= 2 && hint.contains(ancCore))) {
                hit = true;
                break;
              }
            }
            if (hit) break;
          }
          if (hit) narrowed.add(code);
        }
        if (narrowed.length == 1) {
          return toMatchedResult(narrowed.first);
        }
        if (narrowed.length > 1) {
          narrowed.sort((a, b) => (paths[a] ?? a).compareTo(paths[b] ?? b));
          return OrgMatchResult(ambiguousCandidates: narrowed);
        }
      }

      valid.sort((a, b) => (paths[a] ?? a).compareTo(paths[b] ?? b));
      return OrgMatchResult(ambiguousCandidates: valid);
    }

    Set<String> findUnitCandidatesInTree(String key) {
      if (key.isEmpty || _kContainerFolderNames.contains(key)) return const {};

      // 1) 标准一级单位节点精确命中（即使名称短，只要是一级实体单位即允许精确命中）
      final directUnits = (_units[key] ?? const {}).where(_isUsableTarget).toSet();
      if (directUnits.isNotEmpty) return directUnits;

      if (isGenericOrgNodeName(key)) return const {};
      final keyNoBracket = _stripBrackets(key);
      final keyCore = _stripAdminPrefix(keyNoBracket);
      if (isGenericOrgNodeName(keyNoBracket) || isGenericOrgNodeName(keyCore)) {
        return const {};
      }

      // 2) 全树任意非容器节点精确命中（实体单位优先于内设部门）
      final exactNodes = _preferUnitNodes(
        (_nodesByName[key] ?? const {}).where(_isUsableTarget).toSet(),
      );
      if (exactNodes.isNotEmpty) return exactNodes;

      // 3) 别名去后缀容错匹配
      final alias = _stripOrgAliasSuffix(keyNoBracket);
      if (alias.length >= 2 && !isGenericOrgNodeName(alias)) {
        final aliasHits = _preferUnitNodes(<String>{
          ...(_nodesByName[alias] ?? const {}).where(_isUsableTarget),
          ...(_nodesByAlias[alias] ?? const {}).where(_isUsableTarget),
        });
        if (aliasHits.isNotEmpty) return aliasHits;
      }

      // 4) 去括号 / 党政简称 / 去本级行政区划前缀核心名双向命中
      final coreHits = <String>{};
      final keyCores = _extractCoreNames(key)
        ..removeWhere((c) => c.length < 2 || isGenericOrgNodeName(c));
      for (final c in keyCores) {
        coreHits.addAll((_nodesByName[c] ?? const {}).where(_isUsableTarget));
        coreHits.addAll((_nodesByCoreName[c] ?? const {}).where(_isUsableTarget));
      }
      final preferredCoreHits = _preferUnitNodes(coreHits);
      if (preferredCoreHits.isNotEmpty) return preferredCoreHits;

      // 5) 受控复合名后缀匹配：必须满足「前缀归属祖先」或「实体单位 + 纯行政/党政前缀」，
      //    严禁无祖先校验跨单位命中其他单位下的内设部门（如「县委宣传部」误配到某单位「宣传部」）。
      final suffixHits = <String>{};
      var bestSuffixLen = 0;
      void recordSuffixHit(String code, int matchedLen) {
        if (matchedLen > bestSuffixLen) {
          bestSuffixLen = matchedLen;
          suffixHits
            ..clear()
            ..add(code);
        } else if (matchedLen == bestSuffixLen) {
          suffixHits.add(code);
        }
      }

      for (final code in targets.keys) {
        if (!_isUsableTarget(code)) continue;
        final leaf = normalizeOrgName(labels[code] ?? '');
        if (isGenericOrgNodeName(leaf)) continue;
        final leafNoBracket = _stripBrackets(leaf);
        final leafCore = _stripAdminPrefix(leafNoBracket);
        final leafAlias = _stripOrgAliasSuffix(leafNoBracket);
        final isUnit = _unitNodeCodes.contains(code);

        if (leaf.length >= 3 && key.endsWith(leaf) && key.length > leaf.length) {
          final prefix = key.substring(0, key.length - leaf.length);
          if (_prefixMatchesAncestor(code, prefix) ||
              (isUnit && _isAdminOrPartyPrefix(prefix))) {
            recordSuffixHit(code, leaf.length);
          }
        } else if (leafAlias.length >= 3 &&
            !isGenericOrgNodeName(leafAlias) &&
            alias.endsWith(leafAlias) &&
            alias.length > leafAlias.length) {
          final prefix = alias.substring(0, alias.length - leafAlias.length);
          if (_prefixMatchesAncestor(code, prefix) ||
              (isUnit && _isAdminOrPartyPrefix(prefix))) {
            recordSuffixHit(code, leafAlias.length);
          }
        } else if (keyCore.length >= 4 &&
            !isGenericOrgNodeName(keyCore) &&
            leafCore.endsWith(keyCore) &&
            leafCore.length > keyCore.length) {
          final leafPrefix =
              leafCore.substring(0, leafCore.length - keyCore.length);
          if (_isAdminOrPartyPrefix(leafPrefix)) {
            recordSuffixHit(code, keyCore.length);
          }
        }
      }
      return _preferUnitNodes(suffixHits);
    }

    OrgMatchResult resolveUnitAndOptionalDept(String uCode, String subDeptKey) {
      final targetSub = (subDeptKey.isNotEmpty && subDeptKey != normalizeOrgName(labels[uCode]))
          ? subDeptKey
          : deptKey;
      if (targetSub.isNotEmpty && targetSub != normalizeOrgName(labels[uCode])) {
        final hits = matchDeptInSubtree(uCode, targetSub);
        if (hits.isNotEmpty) {
          final resolved = resolveCandidates(hits);
          if (resolved.isMatched) {
            // 若上面解析到子二级单位且用户还另填了 deptKey，再尝试在其子树下细化
            if (subDeptKey.isNotEmpty &&
                deptKey.isNotEmpty &&
                deptKey != subDeptKey) {
              final deepHits = matchDeptInSubtree(resolved.matchedCode!, deptKey);
              if (deepHits.isNotEmpty) {
                final deepResolved = resolveCandidates(deepHits);
                if (deepResolved.isMatched || deepResolved.isAmbiguous) {
                  return deepResolved;
                }
              }
            }
            return resolved;
          }
          if (resolved.isAmbiguous) return resolved;
        }
      }
      return toMatchedResult(uCode);
    }

    // 1. 人工映射记忆优先命中
    if (customMappings.isNotEmpty) {
      if (unitKey.isNotEmpty && deptKey.isNotEmpty) {
        final combinedCode = customMappings['$unitKey::$deptKey'];
        if (combinedCode != null && _isUsableTarget(combinedCode)) {
          return toMatchedResult(combinedCode);
        }
      }
      if (unitKey.isNotEmpty) {
        final mappedCode = customMappings[unitKey];
        if (mappedCode != null && _isUsableTarget(mappedCode)) {
          if (deptKey.isNotEmpty && deptKey != unitKey) {
            final deptHits = matchDeptInSubtree(mappedCode, deptKey);
            if (deptHits.length == 1) {
              return toMatchedResult(deptHits.first);
            }
          }
          return toMatchedResult(mappedCode);
        }
      }
      if (unitKey.isEmpty && deptKey.isNotEmpty && !isGenericOrgNodeName(deptKey)) {
        final mappedCode = customMappings[deptKey];
        if (mappedCode != null && _isUsableTarget(mappedCode)) {
          return toMatchedResult(mappedCode);
        }
      }
    }

    // 2. 先用「工作单位」在全树定位；单位未命中时尝试安全拆解组合写法，严禁拿通用部门名全树搜索
    if (unitKey.isNotEmpty) {
      final rawUnitTrimmed = unit.trim();
      final parenMatch = RegExp(
        r'^(.+?)[（(]([^（）()]+)[）)](.*)$',
      ).firstMatch(rawUnitTrimmed);
      if (parenMatch != null &&
          !_units.containsKey(unitKey) &&
          !_nodesByName.containsKey(unitKey)) {
        final first = normalizeOrgName(parenMatch.group(1));
        final inner = normalizeOrgName(parenMatch.group(2));
        final rest = normalizeOrgName(parenMatch.group(3));
        final second = rest.isEmpty ? inner : '$inner$rest';
        if (first.isNotEmpty && second.isNotEmpty) {
          final firstCands = findUnitCandidatesInTree(first);
          if (firstCands.isNotEmpty) {
            final firstResolved = resolveCandidates(firstCands);
            if (firstResolved.isMatched) {
              final subHits = matchDeptInSubtree(
                firstResolved.matchedCode!,
                second,
              );
              if (subHits.isNotEmpty) {
                return resolveUnitAndOptionalDept(
                  firstResolved.matchedCode!,
                  second,
                );
              }
            }
          }
          if (!isGenericOrgNodeName(second)) {
            final secondCands = findUnitCandidatesInTree(second).where((c) {
              return _unitNodeCodes.contains(c) ||
                  _isAdminOrPartyPrefix(first) ||
                  _prefixMatchesAncestor(c, first);
            }).toSet();
            if (secondCands.isNotEmpty) {
              final secondResolved = resolveCandidates(secondCands);
              if (secondResolved.isMatched || secondResolved.isAmbiguous) {
                return secondResolved;
              }
            }
          }
        }
      }

      final unitCandidates = findUnitCandidatesInTree(unitKey);
      if (unitCandidates.isNotEmpty) {
        final unitResolved = resolveCandidates(unitCandidates);
        if (unitResolved.isMatched) {
          final uCode = unitResolved.matchedCode!;
          if (deptKey.isEmpty || deptKey == unitKey) {
            return unitResolved;
          }
          final deptHits = matchDeptInSubtree(uCode, deptKey);
          if (deptHits.isNotEmpty) {
            final deptResolved = resolveCandidates(deptHits);
            if (deptResolved.isMatched || deptResolved.isAmbiguous) {
              return deptResolved;
            }
          }
          // 子树内未匹配到具体科室时，归属到已唯一确定的单位本身
          return unitResolved;
        }

        // 单位本身存在多个同名候选：若同时填了部门，尝试通过子树内含该部门进一步消歧
        if (unitResolved.isAmbiguous && deptKey.isNotEmpty && deptKey != unitKey) {
          final narrowedDeptHits = <String>{};
          for (final uCode in unitResolved.ambiguousCandidates) {
            narrowedDeptHits.addAll(matchDeptInSubtree(uCode, deptKey));
          }
          if (narrowedDeptHits.isNotEmpty) {
            return resolveCandidates(narrowedDeptHits);
          }
        }
        return unitResolved;
      }

      // 2.1 显式分隔符拆解（如 `XX局/YY中心`、`XX县/XX局/内设部门/YY中心`）
      final List<(String first, String second)> splitPairs = [];
      final parts = rawUnitTrimmed
          .split(RegExp(r'[\/\\—–\-\·\s]+'))
          .map(normalizeOrgName)
          .where((p) => p.isNotEmpty && !_kContainerFolderNames.contains(p))
          .toList();
      final rootNorm = normalizeOrgName(root?.name);
      if (parts.length > 2 && rootNorm.isNotEmpty && parts.first == rootNorm) {
        parts.removeAt(0);
      }
      if (parts.length >= 2) {
        splitPairs.add((parts.first, parts.sublist(1).join()));
        if (parts.length > 2) {
          splitPairs.add((parts.first, parts.last));
        }
      }

      for (final pair in splitPairs) {
        final firstCands = findUnitCandidatesInTree(pair.$1);
        if (firstCands.isNotEmpty) {
          final firstResolved = resolveCandidates(firstCands);
          if (firstResolved.isMatched) {
            return resolveUnitAndOptionalDept(
              firstResolved.matchedCode!,
              pair.$2,
            );
          }
        }
        if (!isGenericOrgNodeName(pair.$2)) {
          final secondCands = findUnitCandidatesInTree(pair.$2).where((c) {
            return _unitNodeCodes.contains(c) ||
                _isAdminOrPartyPrefix(pair.$1) ||
                _prefixMatchesAncestor(c, pair.$1);
          }).toSet();
          if (secondCands.isNotEmpty) {
            final secondResolved = resolveCandidates(secondCands);
            if (secondResolved.isMatched || secondResolved.isAmbiguous) {
              return secondResolved;
            }
          }
        }
      }

      // 2.2 无分隔符连写前缀拆解（如 `XX县交通运输局公路事业发展中心`、`七琴镇财政所`）
      for (final prefix in _sortedUnitPrefixes) {
        if (!unitKey.startsWith(prefix) || unitKey.length - prefix.length < 2) {
          continue;
        }
        final tail = unitKey.substring(prefix.length);
        final ownerCodes = _unitCodesByPrefix[prefix];
        if (ownerCodes == null || ownerCodes.isEmpty) continue;
        final ownerResolved = resolveCandidates(ownerCodes);
        if (ownerResolved.isMatched) {
          final deptHits = matchDeptInSubtree(ownerResolved.matchedCode!, tail);
          if (deptHits.isNotEmpty) {
            final deptResolved = resolveCandidates(deptHits);
            if (deptResolved.isMatched || deptResolved.isAmbiguous) {
              return deptResolved;
            }
          }
        }
      }

      return const OrgMatchResult();
    }

    // 3. 单位为空、仅填部门时：禁止通用部门名全树搜，仅匹配具名独立节点（如直填某二级单位或村委会）
    final soloHits = findUnitCandidatesInTree(deptKey);
    if (soloHits.isEmpty) {
      return const OrgMatchResult();
    }
    return resolveCandidates(soloHits);
  }

  /// 获取指定机构编码及其所有后代编码集合。
  Set<String> subtree(String code) {
    final result = <String>{};
    final stack = <String>[code];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (result.add(current)) {
        final kids = children[current];
        if (kids != null) stack.addAll(kids);
      }
    }
    return result;
  }

  /// 计算人员最终归属编码（手动指定归属优先）。
  String? resolvePersonCode(
    PersonRecord person, {
    Map<String, String> customMappings = const {},
  }) {
    if (person.assignedOrgCode != null &&
        targets.containsKey(person.assignedOrgCode)) {
      return person.assignedOrgCode;
    }
    final hints = <String>[
      (person.rosterDetails['address'] ?? '').toString(),
      (person.rosterDetails['originAddress'] ?? '').toString(),
      (person.rosterDetails['origin'] ?? '').toString(),
      (person.rosterDetails['birthplace'] ?? '').toString(),
    ];
    return match(
      person.unit,
      person.department,
      contextHints: hints,
      customMappings: customMappings,
    );
  }
}

/// 组织机构包导入模式：增量合并或完全覆盖。
enum OrgImportMode {
  merge,
  replace,
}

/// 收集指定组织节点及其所有后代节点编码。
Set<String> collectOrgSubtreeCodes(OrgNode node) {
  final codes = <String>{node.code};
  for (final c in node.children) {
    codes.addAll(collectOrgSubtreeCodes(c));
  }
  return codes;
}

/// 根据类型前缀与当前组织树生成全树唯一的节点编码。
String generateUniqueOrgCode(OrgNode? root, String type) {
  final existing = root != null ? collectOrgSubtreeCodes(root) : const <String>{};
  final prefix = switch (type) {
    'group' => 'g-',
    'unit' => 'u-',
    _ => 'd-',
  };
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  var seq = 1;
  while (true) {
    final candidate = '$prefix$stamp-$seq';
    if (!existing.contains(candidate)) return candidate;
    seq++;
  }
}

/// 在 [parentCode] 下新增子节点。
OrgNode orgAddChild(OrgNode root, String parentCode, OrgNode child) {
  if (root.code == parentCode) {
    return OrgNode(
      code: root.code,
      name: root.name,
      type: root.type,
      children: [...root.children, child],
    );
  }
  return OrgNode(
    code: root.code,
    name: root.name,
    type: root.type,
    children: [for (final c in root.children) orgAddChild(c, parentCode, child)],
  );
}

/// 编辑指定节点的名称与类型（保持编码不变）。
OrgNode orgUpdateNode(
  OrgNode root,
  String targetCode, {
  required String name,
  required String type,
}) {
  if (root.code == targetCode) {
    return OrgNode(
      code: root.code,
      name: name,
      type: type,
      children: root.children,
    );
  }
  return OrgNode(
    code: root.code,
    name: root.name,
    type: root.type,
    children: [
      for (final c in root.children)
        orgUpdateNode(c, targetCode, name: name, type: type),
    ],
  );
}

/// 同级节点上移（`delta = -1`）或下移（`delta = 1`）。
OrgNode orgMoveSibling(OrgNode root, String targetCode, int delta) {
  final idx = root.children.indexWhere((c) => c.code == targetCode);
  if (idx != -1) {
    final nextIdx = idx + delta;
    if (nextIdx < 0 || nextIdx >= root.children.length) {
      return root;
    }
    final next = List<OrgNode>.from(root.children);
    final item = next.removeAt(idx);
    next.insert(nextIdx, item);
    return OrgNode(
      code: root.code,
      name: root.name,
      type: root.type,
      children: next,
    );
  }
  return OrgNode(
    code: root.code,
    name: root.name,
    type: root.type,
    children: [for (final c in root.children) orgMoveSibling(c, targetCode, delta)],
  );
}

OrgNode? _findOrgNode(OrgNode node, String code) {
  if (node.code == code) return node;
  for (final c in node.children) {
    final hit = _findOrgNode(c, code);
    if (hit != null) return hit;
  }
  return null;
}

/// 调整 [targetCode] 的上级节点至 [newParentCode]（严禁移入自身或自身后代防成环）。
OrgNode orgReparentNode(
  OrgNode root,
  String targetCode,
  String newParentCode,
) {
  if (root.code == targetCode) {
    throw const FormatException('顶级节点不可调整上级');
  }
  final moving = _findOrgNode(root, targetCode);
  if (moving == null) {
    throw const FormatException('未找到待调整的组织节点');
  }
  final forbidden = collectOrgSubtreeCodes(moving);
  if (forbidden.contains(newParentCode)) {
    throw const FormatException('不能将节点移动到自身或子孙节点下');
  }
  if (_findOrgNode(root, newParentCode) == null) {
    throw const FormatException('目标上级节点不存在');
  }
  final stripped = orgDeleteNode(root, targetCode);
  if (stripped == null) return root;
  return orgAddChild(stripped, newParentCode, moving);
}

/// 删除节点及其子树；若删除顶级根节点返回 null。
OrgNode? orgDeleteNode(OrgNode root, String targetCode) {
  if (root.code == targetCode) return null;
  final nextChildren = <OrgNode>[];
  for (final c in root.children) {
    if (c.code == targetCode) continue;
    final updated = orgDeleteNode(c, targetCode);
    if (updated != null) nextChildren.add(updated);
  }
  return OrgNode(
    code: root.code,
    name: root.name,
    type: root.type,
    children: nextChildren,
  );
}

void _indexOrgNodesByCode(OrgNode node, Map<String, OrgNode> out) {
  out[node.code] = node;
  for (final c in node.children) {
    _indexOrgNodesByCode(c, out);
  }
}

OrgNode _cloneExcludingCodes(OrgNode node, Set<String> excludedCodes) {
  return OrgNode(
    code: node.code,
    name: node.name,
    type: node.type,
    children: [
      for (final c in node.children)
        if (!excludedCodes.contains(c.code))
          _cloneExcludingCodes(c, excludedCodes),
    ],
  );
}

/// 增量合并两棵组织机构树：
/// - 按 `innerCode` 融合双方独有分支，重叠节点以 [incoming] 的名称、类型与层级为准；
/// - 若某旧节点在新树中更换了父节点，仅保留在新树位置并融合其原本独有子节点，防止编码重复。
OrgNode mergeOrganizationTrees(OrgNode existing, OrgNode incoming) {
  final incomingCodes = collectOrgSubtreeCodes(incoming);
  final oldByCode = <String, OrgNode>{};
  _indexOrgNodesByCode(existing, oldByCode);

  OrgNode mergeNode(OrgNode newNode) {
    final newChildCodes = {for (final c in newNode.children) c.code};
    final mergedChildren = <OrgNode>[
      for (final c in newNode.children) mergeNode(c),
    ];

    final oldSame = oldByCode[newNode.code];
    if (oldSame != null) {
      for (final oldChild in oldSame.children) {
        if (newChildCodes.contains(oldChild.code)) continue;
        if (incomingCodes.contains(oldChild.code)) continue;
        mergedChildren.add(_cloneExcludingCodes(oldChild, incomingCodes));
      }
    }

    return OrgNode(
      code: newNode.code,
      name: newNode.name,
      type: newNode.type,
      children: mergedChildren,
    );
  }

  var merged = mergeNode(incoming);
  if (!incomingCodes.contains(existing.code)) {
    final extraChildren = <OrgNode>[];
    if (existing.type == incoming.type) {
      for (final c in existing.children) {
        if (!incomingCodes.contains(c.code)) {
          extraChildren.add(_cloneExcludingCodes(c, incomingCodes));
        }
      }
    } else {
      extraChildren.add(_cloneExcludingCodes(existing, incomingCodes));
    }
    if (extraChildren.isNotEmpty) {
      merged = OrgNode(
        code: merged.code,
        name: merged.name,
        type: merged.type,
        children: [...merged.children, ...extraChildren],
      );
    }
  }

  // 校验合并后全树无重复编码
  OrganizationIndex(merged);
  return merged;
}

