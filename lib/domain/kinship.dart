import 'dart:collection';

import 'identity.dart';
import 'models.dart';

/// 亲属关系网络双向追查与职级规范化（对齐 `kinship.py`）。

const Map<int, String> kRelationCodes = {
  1329: '父母',
  1330: '岳父母（公婆）',
  1331: '兄弟姐妹',
  1332: '配偶',
  1333: '子女',
  1334: '子女配偶',
};

const List<String> kRankLevels = [
  '一般干部',
  '乡科级',
  '县处级',
  '厅局级',
  '省部级及以上',
];

const Map<int, String> kLegacyRankCodes = {
  331: '省部级及以上',
  332: '省部级及以上',
  333: '厅局级',
  334: '县处级',
  335: '乡科级',
  336: '一般干部',
  337: '其他',
};

/// 职级规范化归类。
String normalizeRankGroup(dynamic raw) {
  final text = (raw ?? '').toString().trim();
  if (text.isEmpty) return '';
  if (text.startsWith('rank_')) {
    final code = int.tryParse(text.substring(5));
    if (code != null && kLegacyRankCodes.containsKey(code)) {
      return kLegacyRankCodes[code]!;
    }
    return text;
  }
  const aliases = <String, List<String>>{
    '乡科级': ['正乡科级', '副乡科级'],
    '县处级': ['正县处级', '副县处级'],
    '厅局级': ['正地厅级', '副地厅级', '副局级'],
    '省部级及以上': ['省部级以上', '省部级', '正省部级', '副省部级'],
  };
  for (final entry in aliases.entries) {
    if (entry.value.contains(text)) {
      return entry.key;
    }
  }
  return text;
}

/// 关系类别规范化。
String normalizeRelation(dynamic raw) {
  final text = (raw ?? '').toString().trim();
  if (text.startsWith('family_type_')) {
    final code = int.tryParse(text.substring('family_type_'.length));
    if (code != null && kRelationCodes.containsKey(code)) {
      return kRelationCodes[code]!;
    }
  }
  if (text.length == 4) {
    final code = int.tryParse(text);
    if (code != null && kRelationCodes.containsKey(code)) {
      return kRelationCodes[code]!;
    }
  }
  return text.isEmpty ? '关系未填写' : text;
}

bool isCadreHighlightRank(String normalizedRank) {
  final idx = kRankLevels.indexOf(normalizedRank);
  return idx >= 1; // 乡科级及以上
}

class _IndexedDeclaration {
  const _IndexedDeclaration({
    required this.owner,
    required this.index,
    required this.relativeKey,
    required this.relation,
    required this.reportedName,
    required this.reportedJob,
    required this.reportedRank,
    required this.source,
    required this.entry,
  });

  final String owner;
  final int index;
  final String relativeKey;
  final String relation;
  final String reportedName;
  final String reportedJob;
  final String reportedRank;
  final String source;
  final Map<String, dynamic> entry;
}

/// 构建以 [rootNumber] 为中心的亲属双向追查网络（顺查 + 关联节点的反查）。
KinshipGraph buildKinshipNetwork({
  required String rootNumber,
  required Map<String, PersonRecord> peopleByNumber,
  required Map<String, VersionRecord> currentVersionsByNumber,
  int? edgeLimit,
}) {
  final rootPerson = peopleByNumber[rootNumber];
  if (rootPerson == null) {
    throw StateError('未找到指定人员的档案记录');
  }

  final outgoing = <String, List<_IndexedDeclaration>>{};
  final incoming = <String, List<_IndexedDeclaration>>{};

  for (final entry in peopleByNumber.entries) {
    final owner = entry.key;
    final version = currentVersionsByNumber[owner];
    if (version == null) continue;
    final family = version.body['FamilyInfo'];
    if (family is! List) continue;

    for (var i = 0; i < family.length; i++) {
      final raw = family[i];
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final name = (item['name'] ?? '').toString().trim();
      if (name.isEmpty) continue;

      final relation = normalizeRelation(item['relation']);
      String relativeKey;
      var verified = false;
      try {
        final parsed = validateIdentity(name, item['idCard']?.toString());
        relativeKey = parsed.number;
        verified = true;
      } on FormatException {
        relativeKey = 'unverified:$owner:${i + 1}';
      }
      if (relativeKey == owner) continue;

      final location = (item['_source'] ?? 'FamilyInfo 第 ${i + 1} 条').toString();
      final decl = _IndexedDeclaration(
        owner: owner,
        index: i + 1,
        relativeKey: relativeKey,
        relation: relation,
        reportedName: name,
        reportedJob: (item['job'] ?? '').toString(),
        reportedRank: normalizeRankGroup(item['rank']),
        source: '${version.source} / 版本 ${version.id} / $location',
        entry: item,
      );
      outgoing.putIfAbsent(owner, () => []).add(decl);
      if (verified) {
        incoming.putIfAbsent(relativeKey, () => []).add(decl);
      }
    }
  }

  final nodeDepth = <String, int>{rootNumber: 0};
  final nodeNames = <String, String>{rootNumber: rootPerson.name};
  final declarationsByPerson = <String, List<KinshipDeclaration>>{};
  final selectedEdges = <KinshipEdge>[];
  final seen = <(String, int)>{};
  final queue = Queue<String>()..add(rootNumber);
  var complete = true;

  while (queue.isNotEmpty) {
    final current = queue.removeFirst();
    final directions = <(String, List<_IndexedDeclaration>)>[
      ('顺查', outgoing[current] ?? const []),
      if (current != rootNumber) ('反查', incoming[current] ?? const []),
    ];

    for (final (direction, list) in directions) {
      for (final decl in list) {
        if (decl.owner == decl.relativeKey) continue;
        final pair = (decl.owner, decl.index);
        if (!seen.add(pair)) continue;
        if (edgeLimit != null && selectedEdges.length >= edgeLimit) {
          complete = false;
          break;
        }
        final otherKey = direction == '顺查' ? decl.relativeKey : decl.owner;
        if (!nodeDepth.containsKey(otherKey)) {
          final person = peopleByNumber[otherKey];
          nodeDepth[otherKey] = nodeDepth[current]! + 1;
          nodeNames[otherKey] = person?.name ?? decl.reportedName;
          if (!otherKey.startsWith('unverified:')) {
            queue.add(otherKey);
          }
        }
        final roster = peopleByNumber[decl.relativeKey];
        if (roster == null) {
          declarationsByPerson.putIfAbsent(decl.relativeKey, () => []).add(
            KinshipDeclaration(
              ownerName: peopleByNumber[decl.owner]?.name ?? decl.owner,
              source: decl.source,
              entry: {
                ...decl.entry,
                'relation': decl.relation,
                'rank': decl.reportedRank,
              },
            ),
          );
        }
        selectedEdges.add(
          KinshipEdge(
            ownerKey: decl.owner,
            relativeKey: decl.relativeKey,
            relation: decl.relation,
            reportedName: decl.reportedName,
            reportedJob: decl.reportedJob,
            reportedRank: decl.reportedRank,
            source: decl.source,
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

  // 计算乡科级及以上高亮职级（主档优先，缺失时回退申报职级）
  final declaredLevels = <String, List<String>>{};
  for (final edge in selectedEdges) {
    if (isCadreHighlightRank(edge.reportedRank)) {
      declaredLevels.putIfAbsent(edge.relativeKey, () => []).add(edge.reportedRank);
    }
  }

  final nodes = <String, KinshipNode>{};
  for (final key in nodeDepth.keys) {
    final depth = nodeDepth[key]!;
    final person = peopleByNumber[key];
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
