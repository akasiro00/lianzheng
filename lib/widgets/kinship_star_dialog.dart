import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../data/local_file_io.dart';
import '../domain/archive_dates.dart';
import '../domain/identity.dart';
import '../domain/kinship.dart';
import '../domain/models.dart';
import '../theme/nebula_theme.dart';
import 'masked_value_text.dart';
import 'shield_logo.dart';

/// 星云极光 · 沉浸式亲属关系双向追查星图。
///
/// 核心能力：
/// - 全画布星图 + 悬浮毛玻璃交互控件（左上搜索/层级、左下轻图例、底部缩放/避让/导出、右侧浮动节点卡）；
/// - 核心电光蓝光晕双环、职级分色双环据点、柔和单环亲属分支；
/// - 直系/配偶实线、旁系/跨据点虚线、交叉风险路径红线高亮；
/// - 「智能避让标签」自动排斥重叠关系胶囊与节点遮挡；
/// - 支持「设为中心」无缝重构星图、「高亮交叉网」、导出高清 PNG 图谱。
class KinshipStarDialog extends StatefulWidget {
  const KinshipStarDialog({
    super.key,
    required this.graph,
    required this.onOpenProfile,
    this.onRecenter,
    this.onLoadPersonVersion,
    this.onFeedback,
  });

  final KinshipGraph graph;
  final ValueChanged<PersonRecord> onOpenProfile;
  final Future<KinshipGraph> Function(String personNumber)? onRecenter;
  final Future<VersionRecord?> Function(String personNumber)? onLoadPersonVersion;
  final ValueChanged<String>? onFeedback;

  @override
  State<KinshipStarDialog> createState() => _KinshipStarDialogState();
}

class _KinshipStarDialogState extends State<KinshipStarDialog> {
  final GlobalKey _repaintKey = GlobalKey();
  final TextEditingController _searchCtrl = TextEditingController();
  final Map<String, Map<String, dynamic>> _personInfoCache = {};
  final Set<String> _loadingPersonInfo = {};

  late KinshipGraph _graph;
  final Map<String, Offset> _positions = {};
  final List<double> _ringRadii = [];
  final List<int> _edgeSlots = [];

  /// 层级筛选：1 / 2 / 3 / ... / null（全网不限层，默认）
  int? _maxDepth;
  int _maxGraphDepth = 0;
  String _searchQuery = '';
  bool _smartLabelAvoidance = true;
  bool _highlightCrossNetwork = false;
  bool _showMobileLegend = false;
  bool _recentering = false;
  bool _exporting = false;

  double _scale = 1.0;
  Offset _pan = Offset.zero;
  Size _canvasSize = const Size(960, 620);
  bool _layoutInitialized = false;

  String? _selectedNodeKey;
  int? _selectedEdgeIndex;
  String? _draggingNodeKey;
  Offset? _lastPointer;

  /// 双指捏合缩放状态（支持以双指中心为锚点无漂移缩放与平移）
  bool _isPinching = false;
  double _scaleStartScale = 1.0;
  double _scaleBaseFactor = 1.0;
  Offset _scaleStartFocalWorld = Offset.zero;

  /// 缓存每条可见边的最终标签位置（供点击命中与绘制共享）。
  Map<int, Offset> _labelCenters = const {};

  @override
  void initState() {
    super.initState();
    _initGraph(widget.graph, keepSelection: false);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _initGraph(KinshipGraph graph, {bool keepSelection = false}) {
    final cleanEdges =
        graph.edges.where((e) => e.ownerKey != e.relativeKey).toList();
    _graph = KinshipGraph(
      rootKey: graph.rootKey,
      nodes: graph.nodes,
      edges: cleanEdges,
      complete: graph.complete,
    );
    _edgeSlots.clear();
    final pairCounts = <(String, String), int>{};
    for (final edge in _graph.edges) {
      final a = edge.ownerKey.compareTo(edge.relativeKey) <= 0
          ? edge.ownerKey
          : edge.relativeKey;
      final b = a == edge.ownerKey ? edge.relativeKey : edge.ownerKey;
      final pair = (a, b);
      final slot = (pairCounts[pair] ?? 0) + 1;
      pairCounts[pair] = slot;
      _edgeSlots.add(slot);
    }

    var deepest = 0;
    for (final node in _graph.nodes.values) {
      if (node.depth > deepest) deepest = node.depth;
    }
    _maxGraphDepth = deepest;
    // 默认展示全网（不限层数），用户也可按需点击左上角层级胶囊筛选任意层
    _maxDepth = null;
    if (!keepSelection) {
      _selectedNodeKey = _graph.rootKey;
      _selectedEdgeIndex = null;
      _highlightCrossNetwork = false;
    }
    _layoutInitialized = false;
    _ensurePersonInfoLoaded(_selectedNodeKey);
  }

  void _ensurePersonInfoLoaded(String? nodeKey) {
    if (nodeKey == null || widget.onLoadPersonVersion == null) return;
    final person = _graph.nodes[nodeKey]?.person;
    if (person == null) return;
    final number = person.number;
    if (_personInfoCache.containsKey(number) ||
        _loadingPersonInfo.contains(number)) {
      return;
    }
    _loadingPersonInfo.add(number);
    widget.onLoadPersonVersion!(number).then((version) {
      _loadingPersonInfo.remove(number);
      final rawInfo = version?.body['PersonInfo'];
      if (rawInfo is Map) {
        _personInfoCache[number] = Map<String, dynamic>.from(rawInfo);
      } else {
        _personInfoCache[number] = const {};
      }
      if (mounted) setState(() {});
    }).catchError((_) {
      _loadingPersonInfo.remove(number);
    });
  }

  Set<String> get _visibleNodeKeys {
    final limit = _maxDepth;
    return {
      for (final entry in _graph.nodes.entries)
        if (limit == null || entry.value.depth <= limit) entry.key,
    };
  }

  List<int> get _visibleEdgeIndices {
    final visibleNodes = _visibleNodeKeys;
    return [
      for (var i = 0; i < _graph.edges.length; i++)
        if (_graph.edges[i].ownerKey != _graph.edges[i].relativeKey &&
            visibleNodes.contains(_graph.edges[i].ownerKey) &&
            visibleNodes.contains(_graph.edges[i].relativeKey))
          i,
    ];
  }

  Set<String> get _searchMatchedNodeKeys {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return const {};
    final matched = <String>{};
    for (final key in _visibleNodeKeys) {
      final node = _graph.nodes[key];
      if (node == null) continue;
      final p = node.person;
      final haystack = [
        node.name,
        p?.unit ?? '',
        p?.department ?? '',
        p?.job ?? '',
        p?.rank ?? '',
        node.highlightRank ?? '',
        for (final d in node.declarations) (d.entry['workUnit'] ?? '').toString(),
      ].join(' ').toLowerCase();
      if (haystack.contains(q)) {
        matched.add(key);
      }
    }
    return matched;
  }

  /// 识别跨据点交叉边（两端均已建主档且含跨据点回连/反查，或构成多据点互联）。
  Set<int> _computeCrossEdgeIndices(List<int> visibleEdges) {
    final cross = <int>{};
    final pairSet = <String, List<int>>{};
    for (final i in visibleEdges) {
      final e = _graph.edges[i];
      final owner = _graph.nodes[e.ownerKey];
      final rel = _graph.nodes[e.relativeKey];
      if (owner == null || rel == null) continue;

      final pairKey = e.ownerKey.compareTo(e.relativeKey) <= 0
          ? '${e.ownerKey}|${e.relativeKey}'
          : '${e.relativeKey}|${e.ownerKey}';
      pairSet.putIfAbsent(pairKey, () => []).add(i);

      final bothHubs = owner.hasProfile && rel.hasProfile;
      // 跨据点关联：反查发现的关联、或非核心节点之间直接连通的两个主档据点
      if (e.direction == '反查' ||
          (bothHubs && owner.depth > 0 && rel.depth > 0)) {
        cross.add(i);
      }
    }
    // 双向互报 / 多条边重连也属于交叉路径
    for (final list in pairSet.values) {
      if (list.length >= 2) {
        cross.addAll(list);
      }
    }
    return cross;
  }

  /// 计算选中节点激活「高亮交叉网」时聚焦的边与节点。
  (Set<int>, Set<String>) _computeFocusedCrossSet(
    List<int> visibleEdges,
    Set<int> crossEdges,
  ) {
    if (!_highlightCrossNetwork) return (const {}, const {});
    final focusKey = _selectedNodeKey ?? _graph.rootKey;
    final focusedEdges = <int>{};
    final focusedNodes = <String>{focusKey};

    // 先纳入所有全局交叉边以及与当前焦点直接相邻的已建主档边
    for (final i in visibleEdges) {
      final e = _graph.edges[i];
      final owner = _graph.nodes[e.ownerKey];
      final rel = _graph.nodes[e.relativeKey];
      final bothHubs = (owner?.hasProfile ?? false) && (rel?.hasProfile ?? false);
      final touchesFocus = e.ownerKey == focusKey || e.relativeKey == focusKey;
      if (crossEdges.contains(i) || (touchesFocus && bothHubs)) {
        focusedEdges.add(i);
        focusedNodes.add(e.ownerKey);
        focusedNodes.add(e.relativeKey);
      }
    }

    // 若图中暂无跨据点交叉边，则退化高亮当前节点相邻全部路径
    if (focusedEdges.isEmpty) {
      for (final i in visibleEdges) {
        final e = _graph.edges[i];
        if (e.ownerKey == focusKey || e.relativeKey == focusKey) {
          focusedEdges.add(i);
          focusedNodes.add(e.ownerKey);
          focusedNodes.add(e.relativeKey);
        }
      }
    }
    return (focusedEdges, focusedNodes);
  }

  /// 统计某节点的「关联据点」数与「亲属分支」数。
  (int hubs, int branches) _nodeNeighborCounts(String nodeKey) {
    final neighborKeys = <String>{};
    for (final e in _graph.edges) {
      if (e.ownerKey == nodeKey && e.relativeKey != nodeKey) {
        neighborKeys.add(e.relativeKey);
      } else if (e.relativeKey == nodeKey && e.ownerKey != nodeKey) {
        neighborKeys.add(e.ownerKey);
      }
    }
    var hubs = 0;
    var branches = 0;
    for (final k in neighborKeys) {
      final n = _graph.nodes[k];
      if (n == null) continue;
      if (n.hasProfile) {
        hubs++;
      } else {
        branches++;
      }
    }
    return (hubs, branches);
  }

  void _resetLayout(Size size) {
    _canvasSize = size;
    _scale = 1.0;
    _pan = Offset.zero;
    _positions.clear();
    _ringRadii.clear();

    final rings = <int, List<String>>{};
    for (final entry in _graph.nodes.entries) {
      rings.putIfAbsent(entry.value.depth, () => []).add(entry.key);
    }

    // 适当偏左预留右侧信息卡呼吸感，手机窄屏则居中
    final centerX = size.width >= 760 ? size.width * 0.45 : size.width * 0.5;
    final center = Offset(centerX, size.height * 0.5);

    var radius = 0.0;
    final sortedDepths = rings.keys.toList()..sort();
    for (final depth in sortedDepths) {
      final keys = rings[depth]!;
      // 按主档优先排列，视觉更均衡
      keys.sort((a, b) {
        final na = _graph.nodes[a]!;
        final nb = _graph.nodes[b]!;
        if (na.hasProfile != nb.hasProfile) return na.hasProfile ? -1 : 1;
        return na.name.compareTo(nb.name);
      });
      final baseStep = size.width < 640 ? 116.0 : 148.0;
      radius = depth == 0
          ? 0.0
          : math.max(radius + baseStep, keys.length * 108.0 / (math.pi * 2));
      if (depth > 0) _ringRadii.add(radius);

      final phaseOffset = depth.isOdd ? -math.pi * 0.72 : -math.pi * 0.5;
      for (var i = 0; i < keys.length; i++) {
        final angle = phaseOffset + (math.pi * 2 * i / keys.length);
        _positions[keys[i]] = Offset(
          center.dx + radius * math.cos(angle),
          center.dy + radius * math.sin(angle),
        );
      }
    }
    _layoutInitialized = true;
  }

  void _focusNode(String nodeKey) {
    final pos = _positions[nodeKey];
    if (pos == null) return;
    final targetCenter = Offset(
      _canvasSize.width >= 760 ? _canvasSize.width * 0.44 : _canvasSize.width * 0.5,
      _canvasSize.height * 0.5,
    );
    setState(() {
      _selectedNodeKey = nodeKey;
      _selectedEdgeIndex = null;
      _pan = targetCenter - pos * _scale;
    });
    _ensurePersonInfoLoaded(nodeKey);
  }

  Offset _toWorld(Offset local) => (local - _pan) / _scale;

  void _zoomAt(double factor, Offset focalLocal) {
    final nextScale = (_scale * factor).clamp(0.35, 2.6);
    final worldBefore = _toWorld(focalLocal);
    setState(() {
      _scale = nextScale;
      _pan = focalLocal - worldBefore * _scale;
    });
  }

  String? _hitNode(Offset worldPoint) {
    final visible = _visibleNodeKeys;
    for (final entry in _positions.entries.toList().reversed) {
      if (!visible.contains(entry.key)) continue;
      final node = _graph.nodes[entry.key];
      final hitRadius = (node?.depth == 0)
          ? 44.0
          : (node?.hasProfile ?? false)
          ? 38.0
          : 30.0;
      if ((entry.value - worldPoint).distance <= hitRadius) {
        return entry.key;
      }
    }
    return null;
  }

  int? _hitEdge(Offset worldPoint) {
    for (final entry in _labelCenters.entries) {
      if ((entry.value - worldPoint).distance <= 32) {
        return entry.key;
      }
    }
    return null;
  }

  void _onPointerDown(Offset local, {bool isTap = false}) {
    final world = _toWorld(local);
    final nodeKey = _hitNode(world);
    if (nodeKey != null) {
      setState(() {
        _draggingNodeKey = isTap ? null : nodeKey;
        _selectedNodeKey = nodeKey;
        _selectedEdgeIndex = null;
        _lastPointer = isTap ? null : local;
      });
      _ensurePersonInfoLoaded(nodeKey);
      return;
    }
    final edgeIdx = _hitEdge(world);
    if (edgeIdx != null) {
      setState(() {
        _selectedEdgeIndex = edgeIdx;
        _selectedNodeKey = null;
        _draggingNodeKey = null;
        _lastPointer = null;
      });
      return;
    }
    if (isTap) {
      setState(() {
        _selectedNodeKey = null;
        _selectedEdgeIndex = null;
      });
      return;
    }
    _draggingNodeKey = null;
    _lastPointer = local;
  }

  void _onPointerMove(Offset local) {
    if (_lastPointer == null) return;
    final delta = local - _lastPointer!;
    _lastPointer = local;
    setState(() {
      if (_draggingNodeKey != null) {
        final cur = _positions[_draggingNodeKey!]!;
        _positions[_draggingNodeKey!] = cur + delta / _scale;
      } else {
        _pan += delta;
      }
    });
  }

  void _onPointerUp() {
    _draggingNodeKey = null;
    _lastPointer = null;
  }

  void _beginPinch(Offset focalLocal, double currentScaleFactor) {
    _isPinching = true;
    _draggingNodeKey = null;
    _lastPointer = null;
    _scaleStartScale = _scale;
    _scaleBaseFactor = currentScaleFactor > 0 ? currentScaleFactor : 1.0;
    _scaleStartFocalWorld = _toWorld(focalLocal);
  }

  void _onScaleStart(ScaleStartDetails details) {
    if (details.pointerCount >= 2) {
      _beginPinch(details.localFocalPoint, 1.0);
    } else {
      _isPinching = false;
      _onPointerDown(details.localFocalPoint);
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final isMultiTouchOrScale =
        details.pointerCount >= 2 || (details.scale - 1.0).abs() > 0.001;
    if (isMultiTouchOrScale) {
      if (!_isPinching) {
        _beginPinch(details.localFocalPoint, details.scale);
      }
      final relative = details.scale / _scaleBaseFactor;
      final nextScale = (_scaleStartScale * relative).clamp(0.35, 2.6);
      setState(() {
        _scale = nextScale;
        _pan = details.localFocalPoint - _scaleStartFocalWorld * _scale;
      });
      return;
    }

    // 双指松开剩单指时，重置拖动锚点，避免画面瞬移
    if (_isPinching) {
      _isPinching = false;
      _scaleBaseFactor = 1.0;
      _draggingNodeKey = null;
      _lastPointer = details.localFocalPoint;
      return;
    }
    _onPointerMove(details.localFocalPoint);
  }

  void _onScaleEnd(ScaleEndDetails details) {
    _isPinching = false;
    _scaleBaseFactor = 1.0;
    _onPointerUp();
  }

  Future<void> _handleRecenter(PersonRecord person) async {
    if (widget.onRecenter == null || _recentering) return;
    setState(() => _recentering = true);
    try {
      final nextGraph = await widget.onRecenter!(person.number);
      if (!mounted) return;
      setState(() {
        _initGraph(nextGraph, keepSelection: false);
        _resetLayout(_canvasSize);
      });
      widget.onFeedback?.call('已切换「${person.name}」为星图核心节点');
    } catch (e) {
      widget.onFeedback?.call('切换中心失败：$e');
    } finally {
      if (mounted) setState(() => _recentering = false);
    }
  }

  Future<void> _handleExportImage() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final boundary =
          _repaintKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        widget.onFeedback?.call('图谱尚未就绪，请稍后再试');
        return;
      }
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        widget.onFeedback?.call('导出图像编码失败');
        return;
      }
      final rootName = _graph.nodes[_graph.rootKey]?.name ?? '亲属关系';
      final saved = await saveLocalFile(
        fileName: '$rootName-亲属星图.png',
        bytes: byteData.buffer.asUint8List(),
        allowedExtensions: const ['png'],
        dialogTitle: '导出亲属星图（PNG）',
      );
      if (saved != null) {
        widget.onFeedback?.call('亲属星图已导出为高清 PNG');
      }
    } catch (e) {
      widget.onFeedback?.call('导出图谱失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isNarrow = screen.width < 740;
    final rootNode = _graph.nodes[_graph.rootKey]!;
    final visibleNodes = _visibleNodeKeys;
    final visibleEdges = _visibleEdgeIndices;
    final crossEdges = _computeCrossEdgeIndices(visibleEdges);
    final (focusedEdges, focusedNodes) = _computeFocusedCrossSet(
      visibleEdges,
      crossEdges,
    );
    final matchedNodes = _searchMatchedNodeKeys;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.all(isNarrow ? 8 : 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1240, maxHeight: 780),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFF4F8FE),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 1.4),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF1E3A8A).withValues(alpha: 0.14),
                  blurRadius: 36,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: Column(
              children: [
                _buildTopBar(rootNode, visibleNodes.length, visibleEdges.length, isNarrow),
                Expanded(
                  child: Stack(
                    children: [
                      // 1. 全画布星图（带 RepaintBoundary 供导出 PNG）
                      Positioned.fill(
                        child: _buildCanvas(
                          visibleNodes: visibleNodes,
                          visibleEdges: visibleEdges,
                          crossEdges: crossEdges,
                          focusedEdges: focusedEdges,
                          focusedNodes: focusedNodes,
                          matchedNodes: matchedNodes,
                        ),
                      ),
                      // 2. 左上悬浮：搜索框 + 层级切换胶囊
                      Positioned(
                        top: 14,
                        left: 14,
                        right: isNarrow ? 14 : null,
                        child: _buildTopLeftControls(isNarrow, matchedNodes),
                      ),
                      // 3. 左下悬浮：毛玻璃图例卡（手机端可切换收起）
                      if (!isNarrow || _showMobileLegend)
                        Positioned(
                          left: 14,
                          bottom: isNarrow ? 64 : 14,
                          child: _buildLegendCard(isNarrow),
                        ),
                      // 4. 底部居中悬浮：缩放 / 智能避让标签 / 导出图谱 胶囊条
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 14,
                        child: Center(
                          child: _buildBottomControlCapsule(isNarrow),
                        ),
                      ),
                      // 5. 右侧/底部悬浮：节点或连线信息白卡
                      if (_selectedNodeKey != null || _selectedEdgeIndex != null)
                        if (isNarrow)
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 66,
                            child: _buildFloatingDetailCard(
                              isNarrow: true,
                              crossEdges: crossEdges,
                            ),
                          )
                        else
                          Positioned(
                            top: 16,
                            right: 16,
                            bottom: 68,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: SizedBox(
                                width: 296,
                                child: _buildFloatingDetailCard(
                                  isNarrow: false,
                                  crossEdges: crossEdges,
                                ),
                              ),
                            ),
                          ),
                      if (_recentering)
                        Positioned.fill(
                          child: ColoredBox(
                            color: Colors.white.withValues(alpha: 0.45),
                            child: const Center(child: CircularProgressIndicator()),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    KinshipNode rootNode,
    int nodeCount,
    int edgeCount,
    bool isNarrow,
  ) {
    return Container(
      height: 50,
      padding: EdgeInsets.fromLTRB(isNarrow ? 12 : 18, 0, isNarrow ? 6 : 10, 0),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.90),
        border: const Border(
          bottom: BorderSide(color: NebulaColors.divider),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                const ShieldLogo(size: 24),
                const SizedBox(width: 9),
                if (!isNarrow) ...[
                  const Text(
                    '廉政档案管理工作台',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    '|',
                    style: TextStyle(color: NebulaColors.subtleBorder, fontSize: 15),
                  ),
                  const SizedBox(width: 10),
                ],
                const Icon(
                  Icons.hub_outlined,
                  size: 16,
                  color: NebulaColors.cobalt,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '亲属星图 · ${rootNode.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: NebulaColors.panelTint,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: NebulaColors.subtleBorder),
                  ),
                  child: Text(
                    _maxGraphDepth > 0
                        ? '$nodeCount 人 · $edgeCount 关系 · $_maxGraphDepth 层'
                        : '$nodeCount 人 · $edgeCount 关系',
                    style: const TextStyle(
                      fontSize: 11,
                      color: NebulaColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (isNarrow)
            IconButton(
              tooltip: '图例说明',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  setState(() => _showMobileLegend = !_showMobileLegend),
              icon: Icon(
                Icons.info_outline_rounded,
                size: 19,
                color: _showMobileLegend
                    ? NebulaColors.cobalt
                    : NebulaColors.textSecondary,
              ),
            ),
          IconButton(
            tooltip: '关闭星图',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildTopLeftControls(bool isNarrow, Set<String> matchedNodes) {
    final maxOptionDepth = math.max(3, _maxGraphDepth);
    final depths = <(String, int?)>[
      for (var d = 1; d <= maxOptionDepth; d++) ('$d层', d),
      ('全网', null),
    ];

    final searchBox = Container(
      width: isNarrow ? double.infinity : 220,
      height: 36,
      decoration: _floatingGlassDecoration(radius: 11),
      child: TextField(
        controller: _searchCtrl,
        style: const TextStyle(fontSize: 12.5, color: NebulaColors.textPrimary),
        decoration: InputDecoration(
          hintText: '搜索姓名/单位',
          hintStyle: const TextStyle(fontSize: 12.5, color: NebulaColors.textMuted),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 16,
            color: NebulaColors.textMuted,
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 34, maxWidth: 34),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 15,
                  icon: const Icon(Icons.clear_rounded),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        ),
        onChanged: (v) => setState(() => _searchQuery = v),
        onSubmitted: (_) {
          if (matchedNodes.isNotEmpty) {
            _focusNode(matchedNodes.first);
          }
        },
      ),
    );

    final depthBar = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: isNarrow ? 340 : 480),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: _floatingGlassDecoration(radius: 11),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (label, value) in depths)
                GestureDetector(
                  onTap: () => setState(() => _maxDepth = value),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: EdgeInsets.symmetric(
                      horizontal: isNarrow ? 10 : 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      gradient:
                          _maxDepth == value ? NebulaColors.brandGradient : null,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: _maxDepth == value
                          ? [
                              BoxShadow(
                                color: NebulaColors.cobalt.withValues(alpha: 0.28),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : null,
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _maxDepth == value
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _maxDepth == value
                            ? Colors.white
                            : NebulaColors.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        searchBox,
        const SizedBox(height: 8),
        depthBar,
      ],
    );
  }

  Widget _buildLegendCard(bool isNarrow) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: _floatingGlassDecoration(radius: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '图例',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: NebulaColors.textPrimary,
                ),
              ),
              if (isNarrow) ...[
                const SizedBox(width: 20),
                GestureDetector(
                  onTap: () => setState(() => _showMobileLegend = false),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: NebulaColors.textMuted,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 7),
          const _LegendRow(
            icon: _LegendGlyph.doubleRing,
            color: NebulaColors.cobalt,
            label: '双圈·档案节点',
          ),
          const SizedBox(height: 5),
          const _LegendRow(
            icon: _LegendGlyph.singleRing,
            color: Color(0xFF7C8FB4),
            label: '单圈·亲属分支',
          ),
          const SizedBox(height: 5),
          const _LegendRow(
            icon: _LegendGlyph.solidLine,
            color: Color(0xFF3E6BA8),
            label: '实线·直系/配偶',
          ),
          const SizedBox(height: 5),
          const _LegendRow(
            icon: _LegendGlyph.dashedLine,
            color: Color(0xFF2FA89B),
            label: '虚线·跨节点交叉',
          ),
          const SizedBox(height: 5),
          const _LegendRow(
            icon: _LegendGlyph.cadreStar,
            color: Color(0xFFD97706),
            label: '金星·乡科级及以上',
          ),
        ],
      ),
    );
  }

  Widget _buildBottomControlCapsule(bool isNarrow) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isNarrow ? 8 : 12,
        vertical: 5,
      ),
      decoration: _floatingGlassDecoration(radius: 999),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.zoom_in_rounded,
              size: 16,
              color: NebulaColors.textSecondary,
            ),
            const SizedBox(width: 4),
            _CapsuleIconBtn(
              tooltip: '缩小',
              icon: Icons.remove_rounded,
              onTap: () => _zoomAt(
                1 / 1.18,
                Offset(_canvasSize.width / 2, _canvasSize.height / 2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '${(_scale * 100).round()}%',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: NebulaColors.textSecondary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            _CapsuleIconBtn(
              tooltip: '放大',
              icon: Icons.add_rounded,
              onTap: () => _zoomAt(
                1.18,
                Offset(_canvasSize.width / 2, _canvasSize.height / 2),
              ),
            ),
            _CapsuleIconBtn(
              tooltip: '回到中心',
              icon: Icons.center_focus_strong_outlined,
              onTap: () => setState(() => _resetLayout(_canvasSize)),
            ),
            const _CapsuleDivider(),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.scale(
                  scale: 0.72,
                  child: Switch(
                    value: _smartLabelAvoidance,
                    activeThumbColor: Colors.white,
                    activeTrackColor: NebulaColors.cobalt,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (v) => setState(() => _smartLabelAvoidance = v),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(
                    () => _smartLabelAvoidance = !_smartLabelAvoidance,
                  ),
                  child: const Text(
                    '智能避让标签',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: NebulaColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const _CapsuleDivider(),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: _exporting ? null : _handleExportImage,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _exporting
                          ? Icons.hourglass_top_rounded
                          : Icons.download_rounded,
                      size: 16,
                      color: NebulaColors.textPrimary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _exporting ? '导出中' : '导出图谱',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: NebulaColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCanvas({
    required Set<String> visibleNodes,
    required List<int> visibleEdges,
    required Set<int> crossEdges,
    required Set<int> focusedEdges,
    required Set<String> focusedNodes,
    required Set<String> matchedNodes,
  }) {
    return RepaintBoundary(
      key: _repaintKey,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-0.08, -0.05),
            radius: 1.05,
            colors: [
              Color(0xFFFFFFFF),
              Color(0xFFF3F8FF),
              Color(0xFFE9F2FC),
            ],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            if (!_layoutInitialized && size.width > 0 && size.height > 0) {
              _resetLayout(size);
            } else {
              _canvasSize = size;
            }

            // 预计算标签坐标（含智能避让），供绘制与命中检测共用
            _labelCenters = _computeLabelPositions(
              visibleNodes: visibleNodes,
              visibleEdges: visibleEdges,
            );

            final centerX = size.width >= 760
                ? size.width * 0.45
                : size.width * 0.5;

            return Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  final factor = event.scrollDelta.dy < 0 ? 1.14 : 1 / 1.14;
                  _zoomAt(factor, event.localPosition);
                } else if (event is PointerScaleEvent) {
                  _zoomAt(event.scale, event.localPosition);
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onScaleEnd: _onScaleEnd,
                onTapUp: (d) => _onPointerDown(d.localPosition, isTap: true),
                child: CustomPaint(
                  size: size,
                  painter: _KinshipStarPainter(
                    graph: _graph,
                    positions: _positions,
                    ringRadii: _ringRadii,
                    edgeSlots: _edgeSlots,
                    visibleNodes: visibleNodes,
                    visibleEdges: visibleEdges,
                    crossEdges: crossEdges,
                    focusedEdges: focusedEdges,
                    focusedNodes: focusedNodes,
                    highlightCrossMode: _highlightCrossNetwork,
                    matchedNodes: matchedNodes,
                    labelCenters: _labelCenters,
                    scale: _scale,
                    pan: _pan,
                    center: Offset(centerX, size.height * 0.5),
                    selectedNodeKey: _selectedNodeKey,
                    selectedEdgeIndex: _selectedEdgeIndex,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Map<int, Offset> _computeLabelPositions({
    required Set<String> visibleNodes,
    required List<int> visibleEdges,
  }) {
    final result = <int, Offset>{};
    final halfSizes = <int, Size>{};

    for (final i in visibleEdges) {
      final edge = _graph.edges[i];
      final start = _positions[edge.ownerKey];
      final end = _positions[edge.relativeKey];
      if (start == null || end == null) continue;
      final (_, mid) = _computeEdgeGeometry(start, end, _edgeSlots[i]);
      result[i] = mid;
      final label = edge.relation;
      halfSizes[i] = Size((label.length * 10.5 + 16) / 2, 12.5);
    }

    if (!_smartLabelAvoidance || result.length <= 1) {
      return result;
    }

    final keys = result.keys.toList();
    // 6 轮轻量级 AABB 推斥 + 避开节点圆心，保持标签贴近原连线又互不重叠
    for (var iter = 0; iter < 6; iter++) {
      for (var aIdx = 0; aIdx < keys.length; aIdx++) {
        final ka = keys[aIdx];
        var pa = result[ka]!;
        final sa = halfSizes[ka]!;

        // 1. 标签间避让
        for (var bIdx = aIdx + 1; bIdx < keys.length; bIdx++) {
          final kb = keys[bIdx];
          var pb = result[kb]!;
          final sb = halfSizes[kb]!;

          final dx = pb.dx - pa.dx;
          final dy = pb.dy - pa.dy;
          final overlapX = (sa.width + sb.width + 6) - dx.abs();
          final overlapY = (sa.height + sb.height + 6) - dy.abs();
          if (overlapX > 0 && overlapY > 0) {
            if (overlapY <= overlapX) {
              final shift = (overlapY / 2 + 1) * (dy >= 0 ? 1 : -1);
              pa = Offset(pa.dx, pa.dy - shift);
              pb = Offset(pb.dx, pb.dy + shift);
            } else {
              final shift = (overlapX / 2 + 1) * (dx >= 0 ? 1 : -1);
              pa = Offset(pa.dx - shift, pa.dy);
              pb = Offset(pb.dx + shift, pb.dy);
            }
            result[kb] = pb;
          }
        }

        // 2. 避开人物节点圆圈
        for (final nk in visibleNodes) {
          final np = _positions[nk];
          if (np == null) continue;
          final node = _graph.nodes[nk]!;
          final minDist = (node.depth == 0 ? 44.0 : node.hasProfile ? 38.0 : 28.0) + 16.0;
          final diff = pa - np;
          final dist = diff.distance;
          if (dist < minDist) {
            final dir = dist > 0.1
                ? Offset(diff.dx / dist, diff.dy / dist)
                : const Offset(0, -1);
            pa = np + dir * minDist;
          }
        }
        result[ka] = pa;
      }
    }
    return result;
  }

  Widget _buildFloatingDetailCard({
    required bool isNarrow,
    required Set<int> crossEdges,
  }) {
    if (_selectedEdgeIndex != null &&
        _selectedEdgeIndex! < _graph.edges.length) {
      final edge = _graph.edges[_selectedEdgeIndex!];
      final ownerName = _graph.nodes[edge.ownerKey]?.name ?? edge.ownerKey;
      final nameMismatch =
          edge.rosterName.isNotEmpty && edge.rosterName != edge.reportedName;
      final isCross = crossEdges.contains(_selectedEdgeIndex);

      return Container(
        constraints: BoxConstraints(maxHeight: isNarrow ? 230 : 380),
        padding: const EdgeInsets.all(14),
        decoration: _floatingCardDecoration(),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$ownerName → ${edge.reportedName}',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: NebulaColors.textPrimary,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => setState(() => _selectedEdgeIndex = null),
                    child: const Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: NebulaColors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _MiniTag(
                    label: edge.relation,
                    color: NebulaColors.cobalt,
                    bg: NebulaColors.selectedTint,
                  ),
                  _MiniTag(
                    label: isCross ? '跨节点交叉' : edge.direction,
                    color: isCross
                        ? const Color(0xFFD6455D)
                        : edge.direction == '顺查'
                        ? NebulaColors.successTeal
                        : NebulaColors.warningAmber,
                    bg: isCross
                        ? const Color(0xFFFFEFF2)
                        : edge.direction == '顺查'
                        ? NebulaColors.successSoft
                        : NebulaColors.warningSoft,
                  ),
                ],
              ),
              const Divider(height: 16),
              _kv('申报职务', edge.reportedJob),
              _kv('申报职级', edge.reportedRank),
              _kv('名单职务', edge.rosterJob),
              _kv('名单职级', edge.rosterRank),
              if (nameMismatch)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    '核对提示：主档姓名为「${edge.rosterName}」',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: NebulaColors.dangerRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              _kv('档案来源', edge.source),
            ],
          ),
        ),
      );
    }

    final nodeKey = _selectedNodeKey;
    final node = nodeKey == null ? null : _graph.nodes[nodeKey];
    if (node == null) return const SizedBox.shrink();

    final person = node.person;
    final cachedInfo =
        person != null ? (_personInfoCache[person.number] ?? const <String, dynamic>{}) : const <String, dynamic>{};
    final mergedInfo = <String, dynamic>{
      if (person != null) ...person.rosterDetails,
      ...cachedInfo,
    };

    String pickField(List<String> keys) {
      for (final k in keys) {
        final v = (mergedInfo[k] ?? '').toString().trim();
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    final displayUnit = person != null
        ? (person.unit.trim().isNotEmpty
            ? person.unit.trim()
            : pickField(const ['parentBranchName', 'workUnit', '工作单位', '单位']))
        : '';
    final displayDept = person != null
        ? (person.department.trim().isNotEmpty
            ? person.department.trim()
            : pickField(const ['lzBranchName', 'department', '部门', '所在部门']))
        : '';
    final displayJob = person != null
        ? (person.job.trim().isNotEmpty
            ? person.job.trim()
            : pickField(const ['job', '职务', '现任职务']))
        : '';
    final displayRank = person != null
        ? (person.rank.trim().isNotEmpty
            ? person.rank.trim()
            : pickField(const ['rank', '职级', '核定职级']))
        : '';
    final displaySex = pickField(const ['sex', '性别']);
    final displayNation = pickField(const ['nation', '民族']);
    final rawBirth = pickField(const ['birth', '出生年月']);
    final displayBirth = rawBirth.isNotEmpty
        ? displayArchiveDate('出生年月', rawBirth)
        : (person != null ? extractBirthFromIdCard(person.number) : '');
    final displayPolitics =
        pickField(const ['politicalVisage', 'politics', '政治面貌']);
    final displayPhone = normalizePhoneNumber(
      pickField(const ['mobilePhone', 'phone', '移动电话', '联系电话']),
    );
    final displayAddress = pickField(const ['address', '常住地址', 'originAddress', '户籍地址']);
    final sexNation = [displaySex, displayNation]
        .where((s) => s.isNotEmpty)
        .join(' · ');

    final (hubsCount, branchesCount) = _nodeNeighborCounts(node.key);
    final palette = _nodePalette(node);
    final badgeText = node.depth == 0
        ? '核心节点'
        : node.highlightRank != null
        ? '${node.highlightRank} · 节点'
        : node.hasProfile
        ? '档案节点'
        : '亲属分支';
    final subtitle = person != null
        ? [displayUnit, displayDept].where((s) => s.isNotEmpty).join(' · ')
        : (node.declarations.isNotEmpty
            ? '由 ${node.declarations.first.ownerName} 申报'
            : '来自亲属申报信息');

    final canRecenter =
        person != null && node.depth != 0 && widget.onRecenter != null;

    return Container(
      constraints: BoxConstraints(maxHeight: isNarrow ? 300 : 540),
      padding: const EdgeInsets.all(15),
      decoration: _floatingCardDecoration(),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      _MiniTag(
                        label: badgeText,
                        color: palette.stroke,
                        bg: palette.softBg,
                      ),
                    ],
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _selectedNodeKey = null),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: NebulaColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle.isEmpty ? '暂未填写工作单位' : subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: NebulaColors.textSecondary,
              ),
            ),
            const SizedBox(height: 11),
            // 关联节点 / 亲属分支双指标区
            Container(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF6F9FE),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: NebulaColors.divider),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        const Text(
                          '关联节点',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: NebulaColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$hubsCount',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 28,
                    color: NebulaColors.divider,
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        const Text(
                          '亲属分支',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: NebulaColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$branchesCount',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: NebulaColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 11),
            if (person != null) ...[
              _kvSensitive(
                '证件号码',
                rawValue: person.number,
                maskedValue: maskIdCard(person.number),
              ),
              if (sexNation.isNotEmpty) _kv('性别民族', sexNation),
              if (displayBirth.isNotEmpty) _kv('出生年月', displayBirth),
              if (displayPolitics.isNotEmpty) _kv('政治面貌', displayPolitics),
              _kv('工作单位', displayUnit),
              if (displayDept.isNotEmpty) _kv('所在部门', displayDept),
              _kv('现任职务', displayJob),
              _kv('核定职级', displayRank),
              if (displayPhone.isNotEmpty)
                _kvSensitive(
                  '联系电话',
                  rawValue: displayPhone,
                  maskedValue: maskPhone(displayPhone),
                ),
              if (displayAddress.isNotEmpty)
                _kvSensitive(
                  '常住地址',
                  rawValue: displayAddress,
                  maskedValue: maskAddress(displayAddress),
                ),
              _kv(
                '档案状态',
                person.isArchived
                    ? '已归档 · 完成度 ${person.progress}%'
                    : '待补详表 · 仅名单建档',
              ),
            ] else if (node.declarations.isNotEmpty) ...[
              _kv('申报关系', (node.declarations.first.entry['relation'] ?? '').toString()),
              if ((node.declarations.first.entry['idCard'] ?? '')
                  .toString()
                  .trim()
                  .isNotEmpty)
                _kvSensitive(
                  '证件号码',
                  rawValue: (node.declarations.first.entry['idCard'] ?? '').toString().trim(),
                  maskedValue: maskIdCard(
                    (node.declarations.first.entry['idCard'] ?? '').toString().trim(),
                  ),
                ),
              if ((node.declarations.first.entry['politicalVisage'] ?? '')
                  .toString()
                  .trim()
                  .isNotEmpty)
                _kv(
                  '政治面貌',
                  (node.declarations.first.entry['politicalVisage'] ?? '').toString(),
                ),
              _kv('工作单位', (node.declarations.first.entry['workUnit'] ?? '').toString()),
              _kv('申报职务', (node.declarations.first.entry['job'] ?? '').toString()),
              _kv('申报职级', (node.declarations.first.entry['rank'] ?? '').toString()),
              _kv('申报来源', node.declarations.first.ownerName),
            ],
            const SizedBox(height: 10),
            // 三个精致交互按钮：设为中心 / 高亮交叉网 / 查看档案
            if (canRecenter) ...[
              _CardActionButton(
                label: '设为中心',
                onTap: () => _handleRecenter(person),
              ),
              const SizedBox(height: 7),
            ],
            _CardActionButton(
              label: _highlightCrossNetwork ? '取消高亮交叉网' : '高亮交叉网',
              active: _highlightCrossNetwork,
              activeColor: const Color(0xFFD6455D),
              onTap: () => setState(
                () => _highlightCrossNetwork = !_highlightCrossNetwork,
              ),
            ),
            if (person != null) ...[
              const SizedBox(height: 7),
              _CardActionButton(
                label: '查看档案',
                primary: true,
                onTap: () {
                  Navigator.pop(context);
                  widget.onOpenProfile(person);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _kvSensitive(
    String label, {
    required String rawValue,
    required String maskedValue,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: NebulaColors.textMuted),
            ),
          ),
          Expanded(
            child: MaskedValueText(
              rawValue: rawValue,
              maskedValue: maskedValue,
              iconSize: 15,
              maxLines: 2,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: NebulaColors.textPrimary,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String label, String value) {
    final text = value.trim().isEmpty ? '—' : value.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: NebulaColors.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: NebulaColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  BoxDecoration _floatingGlassDecoration({double radius = 14}) {
    return BoxDecoration(
      color: Colors.white.withValues(alpha: 0.88),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: NebulaColors.subtleBorder.withValues(alpha: 0.95)),
      boxShadow: [
        BoxShadow(
          color: const Color(0xFF1E3A8A).withValues(alpha: 0.07),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  BoxDecoration _floatingCardDecoration() {
    return BoxDecoration(
      color: Colors.white.withValues(alpha: 0.95),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: NebulaColors.subtleBorder),
      boxShadow: [
        BoxShadow(
          color: const Color(0xFF1E3A8A).withValues(alpha: 0.11),
          blurRadius: 24,
          offset: const Offset(0, 10),
        ),
      ],
    );
  }
}

class _NodePalette {
  const _NodePalette({
    required this.stroke,
    required this.fill,
    required this.halo,
    required this.softBg,
  });

  final Color stroke;
  final Color fill;
  final Color halo;
  final Color softBg;
}

_NodePalette _nodePalette(KinshipNode node) {
  if (node.depth == 0) {
    return const _NodePalette(
      stroke: Color(0xFF2186EB),
      fill: Color(0xFFE7F3FF),
      halo: Color(0xFF38BDF8),
      softBg: Color(0xFFE5F2FF),
    );
  }

  final rank = node.highlightRank ?? node.person?.rank ?? '';
  if (rank.contains('省部') || rank.contains('厅局')) {
    return const _NodePalette(
      stroke: Color(0xFFD95B6E),
      fill: Color(0xFFFFF1F3),
      halo: Color(0xFFF59AA7),
      softBg: Color(0xFFFFECEF),
    );
  }
  if (rank.contains('县处') || rank.contains('处级')) {
    // 区分紫 / 红珊瑚，视觉层次更丰富
    final useCoral = node.key.hashCode.isEven;
    if (useCoral) {
      return const _NodePalette(
        stroke: Color(0xFFDD6672),
        fill: Color(0xFFFFF2F3),
        halo: Color(0xFFF5A4AD),
        softBg: Color(0xFFFFEEF0),
      );
    }
    return const _NodePalette(
      stroke: Color(0xFF7464D8),
      fill: Color(0xFFF3F1FF),
      halo: Color(0xFFB5A9F7),
      softBg: Color(0xFFEEEBFF),
    );
  }
  if (rank.contains('乡科')) {
    return const _NodePalette(
      stroke: Color(0xFFD3942C),
      fill: Color(0xFFFFF7E6),
      halo: Color(0xFFF4CE82),
      softBg: Color(0xFFFFF2D6),
    );
  }
  if (node.hasProfile) {
    return const _NodePalette(
      stroke: Color(0xFF26A69A),
      fill: Color(0xFFE9FBF8),
      halo: Color(0xFF8BE0D5),
      softBg: Color(0xFFE3F8F5),
    );
  }

  // 未建主档亲属分支：根据 key 分配柔和色调
  const softChoices = [
    _NodePalette(
      stroke: Color(0xFF8C7AE6),
      fill: Color(0xFFF7F5FF),
      halo: Color(0xFFD0C7FA),
      softBg: Color(0xFFF1EEFF),
    ),
    _NodePalette(
      stroke: Color(0xFFDBA444),
      fill: Color(0xFFFFFBF0),
      halo: Color(0xFFF6DFB0),
      softBg: Color(0xFFFFF4DC),
    ),
    _NodePalette(
      stroke: Color(0xFF45B3A6),
      fill: Color(0xFFF0FCF9),
      halo: Color(0xFFAEE6DE),
      softBg: Color(0xFFE6F8F5),
    ),
    _NodePalette(
      stroke: Color(0xFFE07D87),
      fill: Color(0xFFFFF5F6),
      halo: Color(0xFFF7C3C9),
      softBg: Color(0xFFFFEDF0),
    ),
  ];
  return softChoices[node.key.hashCode.abs() % softChoices.length];
}

bool _isDirectRelation(String relation) {
  return relation == '父母' || relation == '配偶' || relation == '子女';
}

(Path, Offset) _computeEdgeGeometry(Offset start, Offset end, int slot) {
  final delta = end - start;
  final dist = delta.distance;
  if (dist < 1) {
    final path = Path()
      ..moveTo(start.dx + 24, start.dy - 18)
      ..cubicTo(
        start.dx + 60,
        start.dy - 48 - slot * 10,
        start.dx + 60,
        start.dy,
        start.dx + 37,
        start.dy,
      );
    return (path, Offset(start.dx + 46, start.dy - 36 - slot * 8));
  }

  final dx = delta.dx / dist;
  final dy = delta.dy / dist;
  final bend = slot == 1 ? 0.0 : (slot * 20.0) * (slot.isEven ? -1 : 1);
  final inset = math.min(40.0, dist / 3);
  final a = Offset(start.dx + inset * dx, start.dy + inset * dy);
  final b = Offset(end.dx - inset * dx, end.dy - inset * dy);
  final mid = Offset(
    (a.dx + b.dx) / 2 - dy * bend * 0.6,
    (a.dy + b.dy) / 2 + dx * bend * 0.6,
  );
  final ctrl = Offset(
    (a.dx + b.dx) / 2 - dy * bend * 1.2,
    (a.dy + b.dy) / 2 + dx * bend * 1.2,
  );
  final path = Path()..moveTo(a.dx, a.dy);
  if (bend == 0) {
    path.lineTo(b.dx, b.dy);
  } else {
    path.quadraticBezierTo(ctrl.dx, ctrl.dy, b.dx, b.dy);
  }
  return (path, mid);
}

class _KinshipStarPainter extends CustomPainter {
  const _KinshipStarPainter({
    required this.graph,
    required this.positions,
    required this.ringRadii,
    required this.edgeSlots,
    required this.visibleNodes,
    required this.visibleEdges,
    required this.crossEdges,
    required this.focusedEdges,
    required this.focusedNodes,
    required this.highlightCrossMode,
    required this.matchedNodes,
    required this.labelCenters,
    required this.scale,
    required this.pan,
    required this.center,
    required this.selectedNodeKey,
    required this.selectedEdgeIndex,
  });

  final KinshipGraph graph;
  final Map<String, Offset> positions;
  final List<double> ringRadii;
  final List<int> edgeSlots;
  final Set<String> visibleNodes;
  final List<int> visibleEdges;
  final Set<int> crossEdges;
  final Set<int> focusedEdges;
  final Set<String> focusedNodes;
  final bool highlightCrossMode;
  final Set<String> matchedNodes;
  final Map<int, Offset> labelCenters;
  final double scale;
  final Offset pan;
  final Offset center;
  final String? selectedNodeKey;
  final int? selectedEdgeIndex;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(scale);

    // 1. 同心虚线极坐标轨道圆
    final orbitPaint = Paint()
      ..color = const Color(0xFFB5CBE4).withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0 / scale;
    final radiiToDraw = ringRadii.isEmpty ? const [145.0, 270.0] : ringRadii;
    for (final r in radiiToDraw) {
      _drawDashedCircle(canvas, center, r, orbitPaint);
    }
    if (radiiToDraw.isNotEmpty) {
      _drawDashedCircle(
        canvas,
        center,
        radiiToDraw.last + 115,
        Paint()
          ..color = const Color(0xFFB5CBE4).withValues(alpha: 0.30)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0 / scale,
      );
    }

    // 2. 连线（底层）
    final labelDrawList = <({
      int index,
      Offset center,
      String text,
      Color color,
      bool isCrossHighlight,
      bool isSelected,
      double opacity,
    })>[];

    for (final i in visibleEdges) {
      final edge = graph.edges[i];
      if (edge.ownerKey == edge.relativeKey) continue;
      final start = positions[edge.ownerKey];
      final end = positions[edge.relativeKey];
      if (start == null || end == null) continue;

      final isSelected = selectedEdgeIndex == i;
      final isCross = crossEdges.contains(i);
      final isFocused = highlightCrossMode && focusedEdges.contains(i);
      final isDimmed = highlightCrossMode && !isFocused;
      final isDirect = _isDirectRelation(edge.relation);

      final Color lineColor;
      if (isFocused || (isCross && highlightCrossMode)) {
        lineColor = const Color(0xFFE05D6F);
      } else if (isCross) {
        lineColor = const Color(0xFF2FA89B);
      } else if (edge.relation == '配偶') {
        lineColor = const Color(0xFFD3942C);
      } else if (isDirect) {
        lineColor = const Color(0xFF3E6BA8);
      } else {
        lineColor = const Color(0xFF3DA69A);
      }

      final opacity = isDimmed ? 0.18 : 1.0;
      final (path, fallbackMid) = _computeEdgeGeometry(start, end, edgeSlots[i]);
      final labelCenter = labelCenters[i] ?? fallbackMid;

      final linePaint = Paint()
        ..color = lineColor.withValues(alpha: isSelected || isFocused ? 0.96 : 0.78 * opacity)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = isFocused
            ? 3.2
            : isSelected
            ? 2.8
            : isDirect
            ? 1.9
            : 1.6;

      final useDashed = !isFocused && (isCross || !isDirect);
      if (useDashed) {
        _drawDashedPath(canvas, path, linePaint, dashLength: 7, gapLength: 5);
      } else {
        canvas.drawPath(path, linePaint);
      }

      final displayLabel = isFocused && isCross
          ? '交叉风险路径'
          : (isCross && edge.direction == '反查' ? '跨节点·${edge.relation}' : edge.relation);

      labelDrawList.add((
        index: i,
        center: labelCenter,
        text: displayLabel,
        color: lineColor,
        isCrossHighlight: isFocused,
        isSelected: isSelected,
        opacity: opacity,
      ));
    }

    // 3. 关系胶囊标签（中层，绘制在连线之上）
    for (final item in labelDrawList) {
      final tp = TextPainter(
        text: TextSpan(
          text: item.text,
          style: TextStyle(
            color: item.color.withValues(alpha: item.opacity),
            fontSize: item.isCrossHighlight ? 11 : 10.5,
            fontWeight: item.isSelected || item.isCrossHighlight
                ? FontWeight.w700
                : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final bgRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: item.center,
          width: tp.width + 14,
          height: tp.height + 6,
        ),
        const Radius.circular(999),
      );
      canvas.drawRRect(
        bgRect,
        Paint()
          ..color = (item.isCrossHighlight
                  ? const Color(0xFFFFF2F4)
                  : Colors.white)
              .withValues(alpha: 0.94 * item.opacity),
      );
      canvas.drawRRect(
        bgRect,
        Paint()
          ..color = item.color.withValues(
            alpha: (item.isSelected || item.isCrossHighlight ? 0.85 : 0.38) *
                item.opacity,
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = item.isCrossHighlight ? 1.3 : 1.0,
      );
      tp.paint(
        canvas,
        Offset(item.center.dx - tp.width / 2, item.center.dy - tp.height / 2),
      );
    }

    // 4. 人物节点（顶层）
    for (final key in visibleNodes) {
      final node = graph.nodes[key];
      final pos = positions[key];
      if (node == null || pos == null) continue;

      final isRoot = node.depth == 0;
      final isSelected = selectedNodeKey == key;
      final isMatched = matchedNodes.contains(key);
      final isDimmed = highlightCrossMode && !focusedNodes.contains(key);
      final alpha = isDimmed ? 0.28 : 1.0;
      final isSeniorCadre = node.highlightRank != null ||
          (node.person != null &&
              isCadreHighlightRank(normalizeRankGroup(node.person!.rank)));
      final palette = _nodePalette(node);

      final outerRadius = isRoot ? 42.0 : (node.hasProfile ? 35.0 : 25.0);
      final innerRadius = isRoot ? 34.0 : (node.hasProfile ? 28.0 : 25.0);

      // 核心电光蓝柔和光晕 / 乡科级及以上暖金光晕 / 搜索命中或选中光晕
      if (isRoot && !isDimmed) {
        canvas.drawCircle(
          pos,
          outerRadius + 6,
          Paint()
            ..color = palette.halo.withValues(alpha: 0.40)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
        );
      } else if (isSeniorCadre && !isDimmed) {
        canvas.drawCircle(
          pos,
          outerRadius + 7,
          Paint()
            ..color = const Color(0xFFF59E0B).withValues(alpha: 0.34)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
        );
      } else if ((isSelected || isMatched) && !isDimmed) {
        canvas.drawCircle(
          pos,
          outerRadius + 7,
          Paint()
            ..color = (isMatched ? NebulaColors.auroraCyan : palette.stroke)
                .withValues(alpha: 0.24)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
        );
      }

      if (node.hasProfile) {
        // 双圈节点：外柔色半透光环 + 白色间隔 + 内实色圈（乡科级及以上外圈叠加金色高光环）
        canvas.drawCircle(
          pos,
          outerRadius + 4,
          Paint()
            ..color = (isSeniorCadre && !isRoot
                    ? const Color(0xFFF59E0B)
                    : palette.halo)
                .withValues(alpha: 0.28 * alpha),
        );
        canvas.drawCircle(
          pos,
          outerRadius,
          Paint()..color = Colors.white.withValues(alpha: alpha),
        );
        canvas.drawCircle(
          pos,
          outerRadius,
          Paint()
            ..color = (isSeniorCadre && !isRoot
                    ? const Color(0xFFD97706)
                    : palette.stroke)
                .withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = isRoot
                ? 3.2
                : isSeniorCadre
                ? 2.8
                : (isSelected ? 2.8 : 2.1),
        );
        canvas.drawCircle(
          pos,
          innerRadius,
          Paint()..color = palette.fill.withValues(alpha: alpha),
        );
        canvas.drawCircle(
          pos,
          innerRadius,
          Paint()
            ..color = palette.stroke.withValues(alpha: 0.85 * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      } else {
        // 单圈亲属分支（若申报为乡科级及以上同样加金色醒目外环）
        canvas.drawCircle(
          pos,
          outerRadius + 3.5,
          Paint()
            ..color = (isSeniorCadre ? const Color(0xFFF59E0B) : palette.halo)
                .withValues(alpha: 0.28 * alpha),
        );
        canvas.drawCircle(
          pos,
          innerRadius,
          Paint()
            ..color = (isSeniorCadre
                    ? const Color(0xFFFFF8E1)
                    : palette.fill)
                .withValues(alpha: alpha),
        );
        canvas.drawCircle(
          pos,
          innerRadius,
          Paint()
            ..color = (isSeniorCadre ? const Color(0xFFD97706) : palette.stroke)
                .withValues(alpha: 0.95 * alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSeniorCadre || isSelected ? 2.4 : 1.6,
        );
      }

      // 乡科级及以上特殊标志：右上角绘制精致金色五角星徽章
      if (isSeniorCadre) {
        final badgeCenter = Offset(
          pos.dx + outerRadius * 0.72,
          pos.dy - outerRadius * 0.72,
        );
        canvas.drawCircle(
          badgeCenter,
          10.5,
          Paint()..color = Colors.white.withValues(alpha: alpha),
        );
        canvas.drawCircle(
          badgeCenter,
          9.2,
          Paint()..color = const Color(0xFFF59E0B).withValues(alpha: alpha),
        );
        _drawFivePointStar(
          canvas,
          badgeCenter,
          5.6,
          Paint()..color = Colors.white.withValues(alpha: alpha),
        );
      }

      final shortName =
          node.name.length <= 5 ? node.name : '${node.name.substring(0, 4)}…';
      final subLabel = isRoot
          ? '核心节点'
          : (node.highlightRank ??
              (node.hasProfile && (node.person?.rank.isNotEmpty ?? false)
                  ? node.person!.rank
                  : null));

      final tp = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(
              text: shortName,
              style: TextStyle(
                fontSize: isRoot ? 13 : (node.hasProfile ? 12 : 11.5),
                fontWeight: FontWeight.w700,
                color: NebulaColors.textPrimary.withValues(alpha: alpha),
                height: 1.22,
              ),
            ),
            if (subLabel != null && subLabel.isNotEmpty)
              TextSpan(
                text: '\n$subLabel',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: isSeniorCadre ? FontWeight.w700 : FontWeight.w600,
                  color: (isRoot
                          ? NebulaColors.cobalt
                          : isSeniorCadre
                          ? const Color(0xFFB45309)
                          : NebulaColors.textSecondary)
                      .withValues(alpha: alpha),
                  height: 1.25,
                ),
              ),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: innerRadius * 1.9);
      tp.paint(canvas, Offset(pos.dx - tp.width / 2, pos.dy - tp.height / 2));
    }

    canvas.restore();
  }

  void _drawFivePointStar(
    Canvas canvas,
    Offset center,
    double outerR,
    Paint paint,
  ) {
    final innerR = outerR * 0.44;
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? outerR : innerR;
      final angle = -math.pi / 2 + i * math.pi / 5;
      final pt = Offset(
        center.dx + r * math.cos(angle),
        center.dy + r * math.sin(angle),
      );
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  void _drawDashedCircle(Canvas canvas, Offset center, double radius, Paint paint) {
    final circumference = 2 * math.pi * radius;
    final dashCount = (circumference / 11).floor().clamp(24, 180);
    final step = 2 * math.pi / dashCount;
    final sweep = step * 0.48;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(rect, i * step, sweep, false, paint);
    }
  }

  void _drawDashedPath(
    Canvas canvas,
    Path path,
    Paint paint, {
    required double dashLength,
    required double gapLength,
  }) {
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _KinshipStarPainter oldDelegate) => true;
}

enum _LegendGlyph { doubleRing, singleRing, solidLine, dashedLine, cadreStar }

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.icon,
    required this.color,
    required this.label,
  });

  final _LegendGlyph icon;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 18,
          height: 14,
          child: CustomPaint(
            painter: _LegendGlyphPainter(glyph: icon, color: color),
          ),
        ),
        const SizedBox(width: 7),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            color: NebulaColors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _LegendGlyphPainter extends CustomPainter {
  const _LegendGlyphPainter({required this.glyph, required this.color});

  final _LegendGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final cx = size.width / 2;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    switch (glyph) {
      case _LegendGlyph.doubleRing:
        canvas.drawCircle(Offset(cx, cy), 5.6, stroke);
        canvas.drawCircle(Offset(cx, cy), 3.0, stroke..strokeWidth = 1.2);
      case _LegendGlyph.singleRing:
        canvas.drawCircle(
          Offset(cx, cy),
          4.8,
          Paint()..color = color.withValues(alpha: 0.14),
        );
        canvas.drawCircle(Offset(cx, cy), 4.8, stroke..strokeWidth = 1.4);
      case _LegendGlyph.solidLine:
        canvas.drawLine(Offset(1, cy), Offset(size.width - 1, cy), stroke);
      case _LegendGlyph.dashedLine:
        canvas.drawLine(Offset(1, cy), Offset(6, cy), stroke);
        canvas.drawLine(Offset(10, cy), Offset(size.width - 1, cy), stroke);
      case _LegendGlyph.cadreStar:
        canvas.drawCircle(Offset(cx, cy), 6.0, Paint()..color = color);
        final path = Path();
        for (var i = 0; i < 10; i++) {
          final r = i.isEven ? 4.0 : 1.8;
          final angle = -math.pi / 2 + i * math.pi / 5;
          final pt = Offset(cx + r * math.cos(angle), cy + r * math.sin(angle));
          if (i == 0) {
            path.moveTo(pt.dx, pt.dy);
          } else {
            path.lineTo(pt.dx, pt.dy);
          }
        }
        path.close();
        canvas.drawPath(path, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(covariant _LegendGlyphPainter oldDelegate) => false;
}

class _CapsuleIconBtn extends StatelessWidget {
  const _CapsuleIconBtn({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, size: 16, color: NebulaColors.textPrimary),
        ),
      ),
    );
  }
}

class _CapsuleDivider extends StatelessWidget {
  const _CapsuleDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: NebulaColors.divider,
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({
    required this.label,
    required this.color,
    required this.bg,
  });

  final String label;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _CardActionButton extends StatelessWidget {
  const _CardActionButton({
    required this.label,
    required this.onTap,
    this.primary = false,
    this.active = false,
    this.activeColor = NebulaColors.cobalt,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool active;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    final bg = active
        ? activeColor.withValues(alpha: 0.12)
        : primary
        ? NebulaColors.selectedTint
        : Colors.white;
    final border = active
        ? activeColor.withValues(alpha: 0.55)
        : primary
        ? NebulaColors.cobalt.withValues(alpha: 0.40)
        : NebulaColors.subtleBorder;
    final textColor = active
        ? activeColor
        : primary
        ? NebulaColors.cobalt
        : NebulaColors.textPrimary;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.5, horizontal: 12),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
