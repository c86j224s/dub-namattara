import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class KnowledgeView extends ConsumerStatefulWidget {
  const KnowledgeView({super.key});

  @override
  ConsumerState<KnowledgeView> createState() => _KnowledgeViewState();
}

class _KnowledgeViewState extends ConsumerState<KnowledgeView> {
  final _searchCtrl = TextEditingController();
  bool _graphMode = true;
  String? _selectedId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const Center(child: Text('Select a project first.'));
    }
    final filter = ref.watch(knowledgeFilterProvider);
    final kgAsync = ref.watch(knowledgeProvider);
    final roles = ref.watch(rolesProvider).asData?.value ?? [];
    final kgData = kgAsync.asData?.value;

    return Column(
      children: [
        ViewHeader(
          icon: Icons.psychology,
          iconColor: AppTheme.gold,
          title: 'Knowledge & Memory Graph',
          subtitle: 'FTS5 indexed project specs, ADRs, and per-role persistent memory',
          metrics: [
            if (kgData != null) ...[
              MetricPill(label: 'nodes', value: '${kgData.nodes.length}', color: AppTheme.gold),
              MetricPill(label: 'edges', value: '${kgData.edges.length}', color: AppTheme.accent),
            ],
          ],
          actions: [
            SizedBox(
              width: 210,
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'FTS5 search...',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 17),
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear, size: 15),
                          onPressed: () {
                            _searchCtrl.clear();
                            ref.read(knowledgeFilterProvider.notifier).update(filter.copyWith(query: ''));
                          },
                        ),
                ),
                onSubmitted: (v) => ref.read(knowledgeFilterProvider.notifier).update(filter.copyWith(query: v.trim())),
              ),
            ),
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: AppTheme.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderBright),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: filter.scope,
                  dropdownColor: AppTheme.surfaceElevated,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Scope: All')),
                    DropdownMenuItem(value: 'project', child: Text('Project')),
                    DropdownMenuItem(value: 'role', child: Text('Role Memory')),
                  ],
                  onChanged: (v) => ref.read(knowledgeFilterProvider.notifier).update(filter.copyWith(scope: v ?? '')),
                ),
              ),
            ),
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: AppTheme.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.borderBright),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: filter.status,
                  dropdownColor: AppTheme.surfaceElevated,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Status: All')),
                    DropdownMenuItem(value: 'active', child: Text('Active')),
                    DropdownMenuItem(value: 'stale', child: Text('Stale')),
                    DropdownMenuItem(value: 'superseded', child: Text('Superseded')),
                  ],
                  onChanged: (v) => ref.read(knowledgeFilterProvider.notifier).update(filter.copyWith(status: v ?? '')),
                ),
              ),
            ),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, icon: Icon(Icons.hub, size: 15), label: Text('Graph')),
                ButtonSegment(value: false, icon: Icon(Icons.list, size: 15), label: Text('List')),
              ],
              selected: {_graphMode},
              onSelectionChanged: (s) => setState(() => _graphMode = s.first),
            ),
            FilledButton.icon(
              onPressed: () => _showKnowledgeDialog(context, projectId, roles),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Knowledge'),
            ),
          ],
        ),
        Expanded(
          child: kgAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (data) {
              final selected = data.nodes.where((n) => n.id == _selectedId).firstOrNull;
              return Row(
                children: [
                  Expanded(
                    child: data.nodes.isEmpty
                        ? const Center(child: Text('No knowledge nodes found.', style: TextStyle(color: Colors.white54)))
                        : (_graphMode
                            ? _KnowledgeGraphCanvas(
                                data: data,
                                selectedId: _selectedId,
                                onSelect: (id) => setState(() => _selectedId = id),
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.all(16),
                                itemCount: data.nodes.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 8),
                                itemBuilder: (_, idx) {
                                  final n = data.nodes[idx];
                                  return Card(
                                    color: n.id == _selectedId ? AppTheme.accent.withValues(alpha: 0.18) : AppTheme.card,
                                    child: ListTile(
                                      onTap: () => setState(() => _selectedId = n.id),
                                      title: Row(
                                        children: [
                                          StatusBadge(label: n.scope, color: n.scope == 'project' ? const Color(0xFF38BDF8) : const Color(0xFFA855F7)),
                                          const SizedBox(width: 6),
                                          StatusBadge(label: n.status, color: AppTheme.knowledgeStatusColor(n.status)),
                                          const SizedBox(width: 8),
                                          Expanded(child: Text(n.title, style: const TextStyle(fontWeight: FontWeight.w600))),
                                        ],
                                      ),
                                      subtitle: Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Text(n.content, maxLines: 2, overflow: TextOverflow.ellipsis),
                                      ),
                                    ),
                                  );
                                },
                              )),
                  ),
                  if (selected != null) ...[
                    const VerticalDivider(width: 1),
                    SizedBox(
                      width: 390,
                      child: _KnowledgeInspector(
                        projectId: projectId,
                        node: selected,
                        allNodes: data.nodes,
                        edges: data.edges,
                        dagLinks: data.dagLinks.where((l) => l.knowledgeNodeId == selected.id).toList(),
                        onClose: () => setState(() => _selectedId = null),
                        onEditSupersede: () => _showKnowledgeDialog(context, projectId, roles, existing: selected),
                        onAddEdge: () => _showEdgeDialog(context, projectId, selected, data.nodes),
                        onChanged: () => invalidateProjectData(ref),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showKnowledgeDialog(BuildContext context, String projectId, List<Role> roles, {KnowledgeNode? existing}) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final contentCtrl = TextEditingController(text: existing?.content ?? '');
    final tagsCtrl = TextEditingController(text: existing?.tags.join(', ') ?? '');
    String scope = existing?.scope ?? 'project';
    String kind = existing?.kind ?? 'fact';
    String mode = existing == null ? 'create' : 'supersede';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'Add Knowledge / Memory' : 'Update / Supersede Knowledge'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (existing != null)
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: const InputDecoration(labelText: 'Mode'),
                    items: const [
                      DropdownMenuItem(value: 'supersede', child: Text('Supersede (preserve old version)')),
                      DropdownMenuItem(value: 'update', child: Text('Update in-place (rev++)')),
                    ],
                    onChanged: (v) => setS(() => mode = v ?? 'supersede'),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: scope,
                        decoration: const InputDecoration(labelText: 'Scope'),
                        items: const [
                          DropdownMenuItem(value: 'project', child: Text('project (shared)')),
                          DropdownMenuItem(value: 'role', child: Text('role (memory)')),
                        ],
                        onChanged: (v) => setS(() => scope = v ?? 'project'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: kind,
                        decoration: const InputDecoration(labelText: 'Kind'),
                        items: const [
                          DropdownMenuItem(value: 'fact', child: Text('fact')),
                          DropdownMenuItem(value: 'decision', child: Text('decision')),
                          DropdownMenuItem(value: 'spec', child: Text('spec')),
                          DropdownMenuItem(value: 'memory', child: Text('memory')),
                          DropdownMenuItem(value: 'artifact', child: Text('artifact')),
                          DropdownMenuItem(value: 'convention', child: Text('convention')),
                        ],
                        onChanged: (v) => setS(() => kind = v ?? 'fact'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
                const SizedBox(height: 10),
                TextField(controller: contentCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'Content (@role mentions supported)')),
                const SizedBox(height: 10),
                TextField(controller: tagsCtrl, decoration: const InputDecoration(labelText: 'Tags (comma separated)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok == true && titleCtrl.text.trim().isNotEmpty && contentCtrl.text.trim().isNotEmpty) {
      final tags = tagsCtrl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      await ref.read(apiClientProvider).upsertKnowledgeNode(
            projectId,
            nodeId: existing?.id,
            mode: mode,
            scope: scope,
            kind: kind,
            title: titleCtrl.text.trim(),
            content: contentCtrl.text.trim(),
            tags: tags,
          );
      invalidateProjectData(ref);
    }
  }

  Future<void> _showEdgeDialog(BuildContext context, String projectId, KnowledgeNode from, List<KnowledgeNode> nodes) async {
    final others = nodes.where((n) => n.id != from.id).toList();
    if (others.isEmpty) return;
    String toId = others.first.id;
    final relCtrl = TextEditingController(text: 'relates_to');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Connect "${from.title}"'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: relCtrl, decoration: const InputDecoration(labelText: 'Relation (relates_to, depends_on, contradicts...)')),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: toId,
                  decoration: const InputDecoration(labelText: 'Target Knowledge Node'),
                  items: [for (final n in others) DropdownMenuItem(value: n.id, child: Text(n.title, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setS(() => toId = v ?? toId),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Connect')),
          ],
        ),
      ),
    );
    if (ok == true) {
      await ref.read(apiClientProvider).upsertKnowledgeEdge(projectId, from.id, toId, relCtrl.text.trim(), '');
      invalidateProjectData(ref);
    }
  }
}

enum _PortSide { left, right, top, bottom }

class _KgRelationStyle {
  final String label;
  final Color color;
  final Color pillColor;
  final bool dashed;

  const _KgRelationStyle({
    required this.label,
    required this.color,
    required this.pillColor,
    required this.dashed,
  });
}

_KgRelationStyle _kgRelationStyle(String relation) {
  final raw = relation.trim();
  final key = raw.toLowerCase();
  final label = raw.isEmpty ? 'relates_to' : raw;
  switch (key) {
    case 'supersedes':
      return _KgRelationStyle(
        label: label,
        color: AppTheme.amber,
        pillColor: const Color(0xFFFCD34D),
        dashed: true,
      );
    case 'contradicts':
      return _KgRelationStyle(
        label: label,
        color: AppTheme.rose,
        pillColor: const Color(0xFFFDA4AF),
        dashed: true,
      );
    case 'depends_on':
      return _KgRelationStyle(
        label: label,
        color: AppTheme.cyan,
        pillColor: const Color(0xFF67E8F9),
        dashed: false,
      );
    case 'implements':
    case 'implemented_by':
    case 'produces':
      return _KgRelationStyle(
        label: label,
        color: AppTheme.emerald,
        pillColor: const Color(0xFF6EE7B7),
        dashed: false,
      );
    default:
      return _KgRelationStyle(
        label: label,
        color: AppTheme.accent,
        pillColor: const Color(0xFFC7D2FE),
        dashed: false,
      );
  }
}

class _RoutedKgEdge {
  final String fromId;
  final String toId;
  final String relation;
  final Path path;
  final Path? dashedPath;
  final Offset p1;
  final Offset p2;
  final Offset arrowDir;
  final Offset labelPos;

  const _RoutedKgEdge({
    required this.fromId,
    required this.toId,
    required this.relation,
    required this.path,
    this.dashedPath,
    required this.p1,
    required this.p2,
    required this.arrowDir,
    required this.labelPos,
  });
}

class _KgLayout {
  final Map<String, Offset> basePositions;
  final Map<String, Set<String>> neighbors;
  final double width;
  final double height;
  final List<double> corridorsY;
  final List<double> guttersX;

  const _KgLayout({
    required this.basePositions,
    required this.neighbors,
    required this.width,
    required this.height,
    required this.corridorsY,
    required this.guttersX,
  });
}

class _KnowledgeGraphCanvas extends StatefulWidget {
  final KnowledgeGraphData data;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _KnowledgeGraphCanvas({
    required this.data,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  State<_KnowledgeGraphCanvas> createState() => _KnowledgeGraphCanvasState();
}

class _KnowledgeGraphCanvasState extends State<_KnowledgeGraphCanvas> {
  static const double _cardW = 244.0;
  static const double _cardH = 112.0;
  static const double _colGap = 116.0;
  static const double _rowGap = 72.0;
  static const double _colStep = _cardW + _colGap;
  static const double _rowStep = _cardH + _rowGap;
  static const double _componentGap = 92.0;
  static const double _padX = 80.0;
  static const double _padY = 72.0;

  final TransformationController _transformCtrl = TransformationController();
  late _KgLayout _layout;
  late List<_RoutedKgEdge> _routedEdges;
  final Map<String, Offset> _manualPositions = <String, Offset>{};
  String? _hoveredNodeId;
  String? _draggingNodeId;
  bool? _showAllEdgeLabelsOverride;
  Size _viewportSize = Size.zero;

  bool get _showAllEdgeLabels => _showAllEdgeLabelsOverride ?? (widget.data.edges.length <= 12);

  Map<String, Offset> get _effectivePositions => {
        for (final entry in _layout.basePositions.entries)
          entry.key: _manualPositions[entry.key] ?? entry.value,
      };

  @override
  void initState() {
    super.initState();
    _rebuildLayoutAndEdges();
  }

  @override
  void didUpdateWidget(covariant _KnowledgeGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data)) {
      final validIds = {for (final n in widget.data.nodes) n.id};
      _manualPositions.removeWhere((id, _) => !validIds.contains(id));
      if (_hoveredNodeId != null && !validIds.contains(_hoveredNodeId)) {
        _hoveredNodeId = null;
      }
      if (_draggingNodeId != null && !validIds.contains(_draggingNodeId)) {
        _draggingNodeId = null;
      }
      _rebuildLayoutAndEdges();
    }
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  void _rebuildLayoutAndEdges() {
    _layout = _computeLayout(widget.data);
    _routedEdges = _computeRoutedEdges(_effectivePositions);
  }

  void _rerouteEdges() {
    _routedEdges = _computeRoutedEdges(_effectivePositions);
  }

  void _zoomBy(double factor) {
    if (_viewportSize.isEmpty) return;
    final currentScale = _transformCtrl.value.getMaxScaleOnAxis();
    final targetScale = (currentScale * factor).clamp(0.25, 2.0);
    final appliedFactor = targetScale / currentScale;
    if ((appliedFactor - 1.0).abs() < 0.001) return;

    final focal = Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5);
    final mat = _transformCtrl.value.clone()
      ..translateByDouble(focal.dx, focal.dy, 0.0, 1.0)
      ..scaleByDouble(appliedFactor, appliedFactor, 1.0, 1.0)
      ..translateByDouble(-focal.dx, -focal.dy, 0.0, 1.0);
    _transformCtrl.value = mat;
  }

  void _fitToViewport() {
    if (_viewportSize.isEmpty || _layout.width <= 0 || _layout.height <= 0) {
      _transformCtrl.value = Matrix4.identity();
      return;
    }
    const margin = 24.0;
    final availW = math.max(120.0, _viewportSize.width - margin * 2);
    final availH = math.max(120.0, _viewportSize.height - margin * 2);
    final scale = math.min(availW / _layout.width, availH / _layout.height).clamp(0.25, 1.0);
    final tx = math.max(margin, (_viewportSize.width - _layout.width * scale) * 0.5);
    final ty = math.max(margin, (_viewportSize.height - _layout.height * scale) * 0.5);
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0);
  }

  _KgLayout _computeLayout(KnowledgeGraphData data) {
    final nodes = data.nodes;
    final nodeById = {for (final n in nodes) n.id: n};
    final neighbors = <String, Set<String>>{for (final n in nodes) n.id: <String>{}};
    final outDeg = <String, int>{for (final n in nodes) n.id: 0};
    final inDeg = <String, int>{for (final n in nodes) n.id: 0};

    for (final e in data.edges) {
      if (e.fromId == e.toId) continue;
      if (!nodeById.containsKey(e.fromId) || !nodeById.containsKey(e.toId)) continue;
      neighbors[e.fromId]!.add(e.toId);
      neighbors[e.toId]!.add(e.fromId);
      outDeg[e.fromId] = (outDeg[e.fromId] ?? 0) + 1;
      inDeg[e.toId] = (inDeg[e.toId] ?? 0) + 1;
    }

    int totalDeg(String id) => (outDeg[id] ?? 0) + (inDeg[id] ?? 0);

    final visited = <String>{};
    final connectedComponents = <List<String>>[];
    final isolatedIds = <String>[];

    for (final n in nodes) {
      if (visited.contains(n.id)) continue;
      if (neighbors[n.id]!.isEmpty) {
        visited.add(n.id);
        isolatedIds.add(n.id);
        continue;
      }
      final comp = <String>[];
      final queue = <String>[n.id];
      visited.add(n.id);
      while (queue.isNotEmpty) {
        final curr = queue.removeAt(0);
        comp.add(curr);
        final nbrs = neighbors[curr]!.toList()..sort();
        for (final nxt in nbrs) {
          if (!visited.contains(nxt)) {
            visited.add(nxt);
            queue.add(nxt);
          }
        }
      }
      connectedComponents.add(comp);
    }

    connectedComponents.sort((a, b) {
      final lenCmp = b.length.compareTo(a.length);
      if (lenCmp != 0) return lenCmp;
      final degA = a.fold<int>(0, (s, id) => s + totalDeg(id));
      final degB = b.fold<int>(0, (s, id) => s + totalDeg(id));
      if (degA != degB) return degB.compareTo(degA);
      return a.first.compareTo(b.first);
    });

    final basePositions = <String, Offset>{};
    double cursorY = _padY;
    int maxColsSeen = 1;

    for (final comp in connectedComponents) {
      final roots = comp.where((id) => (inDeg[id] ?? 0) == 0).toList();
      if (roots.isEmpty) {
        final sorted = [...comp]..sort((a, b) {
            final degCmp = totalDeg(b).compareTo(totalDeg(a));
            if (degCmp != 0) return degCmp;
            final na = nodeById[a]!;
            final nb = nodeById[b]!;
            if (na.scope != nb.scope) return na.scope == 'project' ? -1 : 1;
            return na.title.compareTo(nb.title);
          });
        roots.add(sorted.first);
      } else {
        roots.sort((a, b) {
          final degCmp = totalDeg(b).compareTo(totalDeg(a));
          if (degCmp != 0) return degCmp;
          return nodeById[a]!.title.compareTo(nodeById[b]!.title);
        });
      }

      // BFS layering
      final layerOf = <String, int>{};
      final bfsQueue = <String>[];
      for (final r in roots) {
        layerOf[r] = 0;
        bfsQueue.add(r);
      }
      while (bfsQueue.isNotEmpty) {
        final curr = bfsQueue.removeAt(0);
        final col = layerOf[curr]!;
        final nbrs = neighbors[curr]!.toList()
          ..sort((a, b) => totalDeg(b).compareTo(totalDeg(a)));
        for (final nxt in nbrs) {
          if (!layerOf.containsKey(nxt)) {
            layerOf[nxt] = col + 1;
            bfsQueue.add(nxt);
          }
        }
      }

      final byCol = <int, List<String>>{};
      int maxCol = 0;
      for (final id in comp) {
        final col = layerOf[id] ?? 0;
        maxCol = math.max(maxCol, col);
        byCol.putIfAbsent(col, () => []).add(id);
      }
      maxColsSeen = math.max(maxColsSeen, maxCol + 1);

      for (final list in byCol.values) {
        list.sort((a, b) {
          final degCmp = totalDeg(b).compareTo(totalDeg(a));
          if (degCmp != 0) return degCmp;
          return nodeById[a]!.title.compareTo(nodeById[b]!.title);
        });
      }

      // 2 passes of forward/backward barycenter ordering to reduce edge crossings
      final rowOf = <String, int>{};
      void syncRows() {
        for (var c = 0; c <= maxCol; c++) {
          final colList = byCol[c] ?? const [];
          for (var r = 0; r < colList.length; r++) {
            rowOf[colList[r]] = r;
          }
        }
      }

      syncRows();
      for (var pass = 0; pass < 2; pass++) {
        for (var c = 1; c <= maxCol; c++) {
          final list = byCol[c];
          if (list == null || list.length < 2) continue;
          list.sort((a, b) {
            final avgA = _barycenter(a, c - 1, neighbors, layerOf, rowOf);
            final avgB = _barycenter(b, c - 1, neighbors, layerOf, rowOf);
            final cmp = avgA.compareTo(avgB);
            if (cmp != 0) return cmp;
            return (rowOf[a] ?? 0).compareTo(rowOf[b] ?? 0);
          });
          syncRows();
        }
        for (var c = maxCol - 1; c >= 0; c--) {
          final list = byCol[c];
          if (list == null || list.length < 2) continue;
          list.sort((a, b) {
            final avgA = _barycenter(a, c + 1, neighbors, layerOf, rowOf);
            final avgB = _barycenter(b, c + 1, neighbors, layerOf, rowOf);
            final cmp = avgA.compareTo(avgB);
            if (cmp != 0) return cmp;
            return (rowOf[a] ?? 0).compareTo(rowOf[b] ?? 0);
          });
          syncRows();
        }
      }

      int maxRows = 1;
      for (var c = 0; c <= maxCol; c++) {
        final colList = byCol[c] ?? const [];
        maxRows = math.max(maxRows, colList.length);
        for (var r = 0; r < colList.length; r++) {
          basePositions[colList[r]] = Offset(_padX + c * _colStep, cursorY + r * _rowStep);
        }
      }
      cursorY += maxRows * _cardH + math.max(0, maxRows - 1) * _rowGap + _componentGap;
    }

    if (isolatedIds.isNotEmpty) {
      final isoCols = math.max(3, math.min(5, math.sqrt(isolatedIds.length).ceil()));
      maxColsSeen = math.max(maxColsSeen, isoCols);
      const isoGapX = 40.0;
      const isoGapY = 36.0;
      for (var i = 0; i < isolatedIds.length; i++) {
        final r = i ~/ isoCols;
        final c = i % isoCols;
        basePositions[isolatedIds[i]] = Offset(
          _padX + c * (_cardW + isoGapX),
          cursorY + r * (_cardH + isoGapY),
        );
      }
    }

    double maxRight = _padX + maxColsSeen * _cardW + math.max(0, maxColsSeen - 1) * _colGap;
    double maxBottom = cursorY;
    for (final pos in basePositions.values) {
      maxRight = math.max(maxRight, pos.dx + _cardW);
      maxBottom = math.max(maxBottom, pos.dy + _cardH);
    }
    final width = math.max(960.0, maxRight + _padX);
    final height = math.max(620.0, maxBottom + _padY);

    final rowYs = <double>{for (final pos in basePositions.values) pos.dy}.toList()..sort();
    final corridorsY = <double>[
      _padY * 0.5,
      for (var i = 0; i < rowYs.length - 1; i++) (rowYs[i] + _cardH + rowYs[i + 1]) * 0.5,
      height - _padY * 0.5,
    ];

    final colXs = <double>{for (final pos in basePositions.values) pos.dx}.toList()..sort();
    final guttersX = <double>[
      _padX * 0.5,
      for (var i = 0; i < colXs.length - 1; i++) (colXs[i] + _cardW + colXs[i + 1]) * 0.5,
      width - _padX * 0.5,
    ];

    return _KgLayout(
      basePositions: basePositions,
      neighbors: neighbors,
      width: width,
      height: height,
      corridorsY: corridorsY,
      guttersX: guttersX,
    );
  }

  static double _barycenter(
    String id,
    int targetCol,
    Map<String, Set<String>> neighbors,
    Map<String, int> layerOf,
    Map<String, int> rowOf,
  ) {
    final matching = <int>[];
    for (final nbr in (neighbors[id] ?? const <String>{})) {
      if (layerOf[nbr] == targetCol) {
        matching.add(rowOf[nbr] ?? 0);
      }
    }
    if (matching.isEmpty) return (rowOf[id] ?? 0).toDouble();
    final sum = matching.reduce((a, b) => a + b);
    return sum / matching.length;
  }

  static double _slotOffset(int slot, double step, double maxAbs) {
    if (slot == 0) return 0.0;
    final mag = ((slot + 1) ~/ 2) * step;
    final signed = slot.isOdd ? mag : -mag;
    return signed.clamp(-maxAbs, maxAbs);
  }

  static Offset _portPoint(Offset topLeft, _PortSide side, int idx, int total) {
    final frac = total <= 1 ? 0.5 : (0.22 + 0.56 * idx / (total - 1));
    switch (side) {
      case _PortSide.left:
        return Offset(topLeft.dx, topLeft.dy + _cardH * frac);
      case _PortSide.right:
        return Offset(topLeft.dx + _cardW, topLeft.dy + _cardH * frac);
      case _PortSide.top:
        return Offset(topLeft.dx + _cardW * frac, topLeft.dy);
      case _PortSide.bottom:
        return Offset(topLeft.dx + _cardW * frac, topLeft.dy + _cardH);
    }
  }

  static Path _buildRoundedPolylinePath(List<Offset> points, {double radius = 12.0}) {
    final path = Path();
    if (points.isEmpty) return path;
    final clean = <Offset>[points.first];
    for (var i = 1; i < points.length; i++) {
      if ((points[i] - clean.last).distance > 0.5) {
        clean.add(points[i]);
      }
    }
    if (clean.length == 1) {
      path.moveTo(clean.first.dx, clean.first.dy);
      return path;
    }
    path.moveTo(clean.first.dx, clean.first.dy);
    for (var i = 1; i < clean.length - 1; i++) {
      final prev = clean[i - 1];
      final curr = clean[i];
      final next = clean[i + 1];
      final v1 = prev - curr;
      final v2 = next - curr;
      final d1 = v1.distance;
      final d2 = v2.distance;
      if (d1 < 0.5 || d2 < 0.5) continue;
      final u1 = v1 / d1;
      final u2 = v2 / d2;
      if ((u1.dx + u2.dx).abs() < 0.01 && (u1.dy + u2.dy).abs() < 0.01) continue;
      final r = math.min(radius, math.min(d1, d2) * 0.45);
      final pIn = curr + u1 * r;
      final pOut = curr + u2 * r;
      path.lineTo(pIn.dx, pIn.dy);
      path.quadraticBezierTo(curr.dx, curr.dy, pOut.dx, pOut.dy);
    }
    path.lineTo(clean.last.dx, clean.last.dy);
    return path;
  }

  static Path _buildDashedPath(Path path, double dashLen, double gapLen) {
    final out = Path();
    final step = dashLen + gapLen;
    for (final metric in path.computeMetrics()) {
      final total = metric.length;
      for (double d = 0.0; d < total; d += step) {
        final end = math.min(d + dashLen, total);
        if (end > d + 0.5) {
          out.addPath(metric.extractPath(d, end), Offset.zero);
        }
      }
    }
    return out;
  }

  static Offset? _pointAtFraction(Path path, double fraction) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return null;
    double total = 0.0;
    for (final m in metrics) {
      total += m.length;
    }
    if (total <= 0.0) return null;
    double target = total * fraction.clamp(0.05, 0.95);
    for (final m in metrics) {
      if (target <= m.length) {
        return m.getTangentForOffset(target)?.position;
      }
      target -= m.length;
    }
    return metrics.last.getTangentForOffset(metrics.last.length)?.position;
  }

  List<_RoutedKgEdge> _computeRoutedEdges(Map<String, Offset> positions) {
    final cardRects = <String, Rect>{
      for (final e in positions.entries)
        e.key: Rect.fromLTWH(e.value.dx, e.value.dy, _cardW, _cardH).inflate(10.0),
    };
    final labelGuardRects = <Rect>[
      for (final pos in positions.values) Rect.fromLTWH(pos.dx, pos.dy, _cardW, _cardH).inflate(18.0),
    ];

    bool segmentClearH(double x1, double x2, double y, String skipA, String skipB) {
      final minX = math.min(x1, x2) + 1.0;
      final maxX = math.max(x1, x2) - 1.0;
      if (maxX <= minX) return true;
      for (final entry in cardRects.entries) {
        if (entry.key == skipA || entry.key == skipB) continue;
        final r = entry.value;
        if (r.left < maxX && r.right > minX && y >= r.top && y <= r.bottom) {
          return false;
        }
      }
      return true;
    }

    bool segmentClearV(double x, double y1, double y2, String skipA, String skipB) {
      final minY = math.min(y1, y2) + 1.0;
      final maxY = math.max(y1, y2) - 1.0;
      if (maxY <= minY) return true;
      for (final entry in cardRects.entries) {
        if (entry.key == skipA || entry.key == skipB) continue;
        final r = entry.value;
        if (x >= r.left && x <= r.right && r.top < maxY && r.bottom > minY) {
          return false;
        }
      }
      return true;
    }

    final prepared = <({
      KnowledgeEdge edge,
      Offset fromPos,
      Offset toPos,
      _PortSide exitSide,
      _PortSide entrySide,
      bool isSameColBypass,
    })>[];

    for (final e in widget.data.edges) {
      if (e.fromId == e.toId) continue;
      final fromPos = positions[e.fromId];
      final toPos = positions[e.toId];
      if (fromPos == null || toPos == null) continue;

      final _PortSide exitSide;
      final _PortSide entrySide;
      var sameColBypass = false;

      if (toPos.dx >= fromPos.dx + _cardW * 0.55) {
        exitSide = _PortSide.right;
        entrySide = _PortSide.left;
      } else if (fromPos.dx >= toPos.dx + _cardW * 0.55) {
        exitSide = _PortSide.left;
        entrySide = _PortSide.right;
      } else {
        final centerX = (fromPos.dx + toPos.dx + _cardW) * 0.5;
        final clearBetween = segmentClearV(
          centerX,
          math.min(fromPos.dy + _cardH, toPos.dy + _cardH),
          math.max(fromPos.dy, toPos.dy),
          e.fromId,
          e.toId,
        );
        if (clearBetween && (fromPos.dy - toPos.dy).abs() >= _cardH * 0.75) {
          if (toPos.dy >= fromPos.dy) {
            exitSide = _PortSide.bottom;
            entrySide = _PortSide.top;
          } else {
            exitSide = _PortSide.top;
            entrySide = _PortSide.bottom;
          }
        } else {
          exitSide = _PortSide.right;
          entrySide = _PortSide.right;
          sameColBypass = true;
        }
      }

      prepared.add((
        edge: e,
        fromPos: fromPos,
        toPos: toPos,
        exitSide: exitSide,
        entrySide: entrySide,
        isSameColBypass: sameColBypass,
      ));
    }

    final outGroups = <String, List<int>>{};
    final inGroups = <String, List<int>>{};
    for (var i = 0; i < prepared.length; i++) {
      final p = prepared[i];
      outGroups.putIfAbsent('${p.edge.fromId}:${p.exitSide.name}', () => []).add(i);
      inGroups.putIfAbsent('${p.edge.toId}:${p.entrySide.name}', () => []).add(i);
    }

    int sortPerp(Offset a, Offset b, _PortSide side) =>
        (side == _PortSide.left || side == _PortSide.right) ? a.dy.compareTo(b.dy) : a.dx.compareTo(b.dx);

    for (final entry in outGroups.entries) {
      final side = prepared[entry.value.first].exitSide;
      entry.value.sort((a, b) => sortPerp(prepared[a].toPos, prepared[b].toPos, side));
    }
    for (final entry in inGroups.entries) {
      final side = prepared[entry.value.first].entrySide;
      entry.value.sort((a, b) => sortPerp(prepared[a].fromPos, prepared[b].fromPos, side));
    }

    final outPortIndex = <int, (int, int)>{};
    for (final list in outGroups.values) {
      for (var k = 0; k < list.length; k++) {
        outPortIndex[list[k]] = (k, list.length);
      }
    }
    final inPortIndex = <int, (int, int)>{};
    for (final list in inGroups.values) {
      for (var k = 0; k < list.length; k++) {
        inPortIndex[list[k]] = (k, list.length);
      }
    }

    // Include dynamic horizontal gap midpoints for nodes (handles manual drag cleanly)
    final rowTops = <double>{for (final pos in positions.values) pos.dy}.toList()..sort();
    final candidateCorridorsY = <double>{
      ..._layout.corridorsY,
      for (var i = 0; i < rowTops.length - 1; i++)
        if (rowTops[i + 1] > rowTops[i] + _cardH) (rowTops[i] + _cardH + rowTops[i + 1]) * 0.5,
      math.max(18.0, (rowTops.isEmpty ? _padY : rowTops.first) - 28.0),
      (rowTops.isEmpty ? _layout.height - 28.0 : rowTops.last + _cardH + 28.0),
    }.toList()
      ..sort();

    final corridorSlots = <int, int>{};
    final gutterSlots = <int, int>{};
    final placedLabels = <Offset>[];
    final out = <_RoutedKgEdge>[];

    bool hitsLabelGuard(Offset pt) {
      for (final r in labelGuardRects) {
        if (r.contains(pt)) return true;
      }
      return false;
    }

    bool hitsPlacedLabel(Offset pt) {
      for (final other in placedLabels) {
        if ((other.dx - pt.dx).abs() < 76.0 && (other.dy - pt.dy).abs() < 22.0) {
          return true;
        }
      }
      return false;
    }

    for (var i = 0; i < prepared.length; i++) {
      final item = prepared[i];
      final e = item.edge;
      final (outIdx, outTotal) = outPortIndex[i]!;
      final (inIdx, inTotal) = inPortIndex[i]!;

      final p1 = _portPoint(item.fromPos, item.exitSide, outIdx, outTotal);
      final p2 = _portPoint(item.toPos, item.entrySide, inIdx, inTotal);

      final waypoints = <Offset>[p1];
      if (item.isSameColBypass) {
        final colBucket = (p1.dx / 50.0).round();
        final slot = gutterSlots[colBucket] ?? 0;
        gutterSlots[colBucket] = slot + 1;
        final gx = math.max(item.fromPos.dx + _cardW, item.toPos.dx + _cardW) + 26.0 + (slot % 5) * 12.0;
        waypoints.addAll([Offset(gx, p1.dy), Offset(gx, p2.dy)]);
      } else if ((item.exitSide == _PortSide.bottom && item.entrySide == _PortSide.top) ||
          (item.exitSide == _PortSide.top && item.entrySide == _PortSide.bottom)) {
        if ((p1.dx - p2.dx).abs() < 2.0) {
          // Straight vertical drop
        } else {
          final midY = (p1.dy + p2.dy) * 0.5;
          waypoints.addAll([Offset(p1.dx, midY), Offset(p2.dx, midY)]);
        }
      } else {
        // Horizontal exit/entry (right->left or left->right)
        final exitSign = item.exitSide == _PortSide.right ? 1.0 : -1.0;
        final entrySign = item.entrySide == _PortSide.left ? -1.0 : 1.0;

        if ((p1.dy - p2.dy).abs() < 2.0 && segmentClearH(p1.dx, p2.dx, p1.dy, e.fromId, e.toId)) {
          // Straight horizontal segment clear of cards
        } else {
          final midX = (p1.dx + p2.dx) * 0.5;
          final directClear = segmentClearH(p1.dx, midX, p1.dy, e.fromId, e.toId) &&
              segmentClearV(midX, p1.dy, p2.dy, e.fromId, e.toId) &&
              segmentClearH(midX, p2.dx, p2.dy, e.fromId, e.toId);
          if (directClear) {
            final bucket = (midX / 40.0).round();
            final slot = gutterSlots[bucket] ?? 0;
            gutterSlots[bucket] = slot + 1;
            final xMid = midX + _slotOffset(slot, 8.0, 22.0);
            waypoints.addAll([Offset(xMid, p1.dy), Offset(xMid, p2.dy)]);
          } else {
            final exitBucket = (p1.dx / 40.0).round();
            final exitSlot = gutterSlots[exitBucket] ?? 0;
            gutterSlots[exitBucket] = exitSlot + 1;
            final exitX = p1.dx + exitSign * (24.0 + (exitSlot % 4) * 9.0);

            final entryBucket = (p2.dx / 40.0).round() + 1000;
            final entrySlot = gutterSlots[entryBucket] ?? 0;
            gutterSlots[entryBucket] = entrySlot + 1;
            final entryX = p2.dx + entrySign * (24.0 + (entrySlot % 4) * 9.0);

            final targetMidY = (p1.dy + p2.dy) * 0.5;
            int bestCIdx = 0;
            double bestScore = double.infinity;
            for (var cIdx = 0; cIdx < candidateCorridorsY.length; cIdx++) {
              final cy = candidateCorridorsY[cIdx];
              final clear = segmentClearH(exitX, entryX, cy, e.fromId, e.toId) &&
                  segmentClearV(exitX, p1.dy, cy, e.fromId, e.toId) &&
                  segmentClearV(entryX, cy, p2.dy, e.fromId, e.toId);
              final penalty = clear ? 0.0 : 10000.0;
              final score = penalty + (cy - targetMidY).abs();
              if (score < bestScore) {
                bestScore = score;
                bestCIdx = cIdx;
              }
            }
            final cSlot = corridorSlots[bestCIdx] ?? 0;
            corridorSlots[bestCIdx] = cSlot + 1;
            final corridorY = candidateCorridorsY[bestCIdx] + _slotOffset(cSlot, 7.0, 14.0);
            waypoints.addAll([
              Offset(exitX, p1.dy),
              Offset(exitX, corridorY),
              Offset(entryX, corridorY),
              Offset(entryX, p2.dy),
            ]);
          }
        }
      }
      waypoints.add(p2);

      // Compute arrowhead direction vector from last non-zero segment
      Offset arrowDir = const Offset(1, 0);
      for (var w = waypoints.length - 1; w >= 1; w--) {
        final dv = waypoints[w] - waypoints[w - 1];
        if (dv.distance > 0.5) {
          arrowDir = dv / dv.distance;
          break;
        }
      }

      final path = _buildRoundedPolylinePath(waypoints);
      final style = _kgRelationStyle(e.relation);
      final dashedPath = style.dashed ? _buildDashedPath(path, 7.0, 5.0) : null;

      Offset baseLabel = Offset((p1.dx + p2.dx) * 0.5, (p1.dy + p2.dy) * 0.5);
      if (waypoints.length == 6) {
        baseLabel = Offset((waypoints[2].dx + waypoints[3].dx) * 0.5, waypoints[2].dy);
      } else {
        baseLabel = _pointAtFraction(path, 0.5) ?? baseLabel;
      }

      Offset labelPos = baseLabel;
      final candidates = <Offset>[
        baseLabel,
        for (final f in const [0.38, 0.62, 0.28, 0.72]) ?_pointAtFraction(path, f),
        baseLabel.translate(0, -20),
        baseLabel.translate(0, 20),
      ];
      for (final cand in candidates) {
        if (!hitsLabelGuard(cand) && !hitsPlacedLabel(cand)) {
          labelPos = cand;
          break;
        }
      }
      placedLabels.add(labelPos);

      out.add(_RoutedKgEdge(
        fromId: e.fromId,
        toId: e.toId,
        relation: e.relation,
        path: path,
        dashedPath: dashedPath,
        p1: p1,
        p2: p2,
        arrowDir: arrowDir,
        labelPos: labelPos,
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final positions = _effectivePositions;
    final focusId = _hoveredNodeId ?? widget.selectedId;
    final focusedIds = focusId == null ? null : <String>{focusId, ...?_layout.neighbors[focusId]};
    final isHoverFocus = _hoveredNodeId != null;

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
          decoration: const BoxDecoration(
            color: AppTheme.surface,
            border: Border(bottom: BorderSide(color: AppTheme.border)),
          ),
          child: Wrap(
            spacing: 16,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const _KgLegendChip(relation: 'relates_to'),
              const _KgLegendChip(relation: 'depends_on'),
              const _KgLegendChip(relation: 'implements'),
              const _KgLegendChip(relation: 'supersedes'),
              const _KgLegendChip(relation: 'contradicts'),
              FilterChip(
                avatar: Icon(
                  _showAllEdgeLabels ? Icons.label_outline : Icons.label_off_outlined,
                  size: 15,
                  color: _showAllEdgeLabels ? AppTheme.gold : Colors.white54,
                ),
                label: Text(
                  _showAllEdgeLabels ? 'Edge Labels: On' : 'Edge Labels: Hover',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _showAllEdgeLabels,
                selectedColor: AppTheme.gold.withValues(alpha: 0.14),
                side: BorderSide(
                  color: _showAllEdgeLabels ? AppTheme.gold.withValues(alpha: 0.55) : AppTheme.borderBright,
                ),
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showAllEdgeLabelsOverride = v),
              ),
              const Text(
                'Drag cards to adjust · Drag background to pan · Hover node to isolate 1-hop links',
                style: TextStyle(fontSize: 11.5, color: Colors.white54),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewportSize = constraints.biggest;
              return Stack(
                children: [
                  InteractiveViewer(
                    transformationController: _transformCtrl,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.all(240),
                    minScale: 0.25,
                    maxScale: 2.0,
                    panEnabled: _draggingNodeId == null,
                    child: SizedBox(
                      width: _layout.width,
                      height: _layout.height,
                      child: DotGridBackground(
                        dotColor: Colors.white.withValues(alpha: 0.045),
                        child: Stack(
                          children: [
                            IgnorePointer(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  size: Size(_layout.width, _layout.height),
                                  painter: _KnowledgeEdgePainter(
                                    edges: _routedEdges,
                                    focusedNodeId: focusId,
                                    isHoverFocus: isHoverFocus,
                                  ),
                                ),
                              ),
                            ),
                            IgnorePointer(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  size: Size(_layout.width, _layout.height),
                                  painter: _KnowledgeEdgeLabelPainter(
                                    edges: _routedEdges,
                                    focusedNodeId: focusId,
                                    showAllLabels: _showAllEdgeLabels,
                                  ),
                                ),
                              ),
                            ),
                            for (final n in widget.data.nodes)
                              Positioned(
                                left: (positions[n.id] ?? Offset.zero).dx,
                                top: (positions[n.id] ?? Offset.zero).dy,
                                child: MouseRegion(
                                  cursor: _draggingNodeId == n.id ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
                                  onEnter: (_) {
                                    if (_draggingNodeId == null && _hoveredNodeId != n.id) {
                                      setState(() => _hoveredNodeId = n.id);
                                    }
                                  },
                                  onExit: (_) {
                                    if (_draggingNodeId == null && _hoveredNodeId == n.id) {
                                      setState(() => _hoveredNodeId = null);
                                    }
                                  },
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => widget.onSelect(n.id),
                                    onPanStart: (_) {
                                      setState(() {
                                        _draggingNodeId = n.id;
                                        _hoveredNodeId = n.id;
                                      });
                                    },
                                    onPanUpdate: (details) {
                                      final scale = math.max(0.1, _transformCtrl.value.getMaxScaleOnAxis());
                                      final cur = _manualPositions[n.id] ?? _layout.basePositions[n.id] ?? Offset.zero;
                                      final next = Offset(
                                        (cur.dx + details.delta.dx / scale).clamp(16.0, math.max(16.0, _layout.width - _cardW - 16.0)).toDouble(),
                                        (cur.dy + details.delta.dy / scale).clamp(16.0, math.max(16.0, _layout.height - _cardH - 16.0)).toDouble(),
                                      );
                                      setState(() {
                                        _manualPositions[n.id] = next;
                                        _rerouteEdges();
                                      });
                                    },
                                    onPanEnd: (_) => setState(() => _draggingNodeId = null),
                                    onPanCancel: () => setState(() => _draggingNodeId = null),
                                    child: AnimatedOpacity(
                                      duration: const Duration(milliseconds: 140),
                                      curve: Curves.easeOut,
                                      opacity: _cardOpacity(n, focusedIds, isHoverFocus),
                                      child: _KnowledgeNodeCard(
                                        key: ValueKey('kg-node-${n.id}'),
                                        node: n,
                                        width: _cardW,
                                        height: _cardH,
                                        selected: n.id == widget.selectedId,
                                        hovered: _hoveredNodeId == n.id || _draggingNodeId == n.id,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 14,
                    bottom: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppTheme.borderBright),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 12),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Zoom out',
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            onPressed: () => _zoomBy(0.8),
                            icon: const Icon(Icons.remove),
                          ),
                          IconButton(
                            tooltip: 'Zoom in',
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            onPressed: () => _zoomBy(1.25),
                            icon: const Icon(Icons.add),
                          ),
                          TextButton.icon(
                            onPressed: _fitToViewport,
                            icon: const Icon(Icons.fit_screen, size: 15),
                            label: const Text('Fit', style: TextStyle(fontSize: 12)),
                          ),
                          if (_manualPositions.isNotEmpty) ...[
                            const SizedBox(width: 2),
                            TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _manualPositions.clear();
                                  _rerouteEdges();
                                });
                              },
                              icon: const Icon(Icons.restart_alt, size: 15),
                              label: const Text('Reset Layout', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  static double _cardOpacity(KnowledgeNode n, Set<String>? focusedIds, bool isHoverFocus) {
    final base = n.status == 'superseded' ? 0.62 : 1.0;
    if (focusedIds != null && !focusedIds.contains(n.id)) {
      return base * (isHoverFocus ? 0.22 : 0.36);
    }
    return base;
  }
}

class _KgLegendChip extends StatelessWidget {
  final String relation;

  const _KgLegendChip({required this.relation});

  @override
  Widget build(BuildContext context) {
    final style = _kgRelationStyle(relation);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 2.5,
          decoration: BoxDecoration(
            color: style.color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          style.label,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: style.pillColor),
        ),
      ],
    );
  }
}

class _KnowledgeNodeCard extends StatelessWidget {
  final KnowledgeNode node;
  final double width;
  final double height;
  final bool selected;
  final bool hovered;

  const _KnowledgeNodeCard({
    super.key,
    required this.node,
    required this.width,
    required this.height,
    required this.selected,
    required this.hovered,
  });

  @override
  Widget build(BuildContext context) {
    final statusColor = AppTheme.knowledgeStatusColor(node.status);
    final scopeColor = node.scope == 'project' ? AppTheme.cyan : const Color(0xFFA855F7);

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF161F33), AppTheme.surfaceElevated],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected
              ? AppTheme.gold
              : (hovered ? statusColor.withValues(alpha: 0.96) : statusColor.withValues(alpha: 0.68)),
          width: selected ? 2.2 : (hovered ? 1.8 : 1.2),
        ),
        boxShadow: [
          if (selected || hovered)
            BoxShadow(
              color: (selected ? AppTheme.gold : statusColor).withValues(alpha: selected ? 0.24 : 0.22),
              blurRadius: 16,
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 3,
            decoration: BoxDecoration(
              color: scopeColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: StatusBadge(label: node.kind, color: scopeColor),
                        ),
                      ),
                      const SizedBox(width: 6),
                      StatusBadge(label: node.status, color: statusColor),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: Text(
                      node.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, height: 1.22),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppTheme.bg,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Text(
                          'v${node.revision}',
                          style: AppTheme.monoStyle.copyWith(fontSize: 10, color: AppTheme.gold),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '@${node.ownerRoleSlug.isEmpty ? "project" : node.ownerRoleSlug}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Colors.white54),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _drawKgArrowHead(Canvas canvas, Offset tip, Offset dir, Color color) {
  const len = 8.0;
  const halfH = 4.2;
  final d = dir.distance > 0.01 ? dir / dir.distance : const Offset(1, 0);
  final perp = Offset(-d.dy, d.dx);
  final base = tip - d * len;
  final arrow = Path()
    ..moveTo(tip.dx, tip.dy)
    ..lineTo(base.dx + perp.dx * halfH, base.dy + perp.dy * halfH)
    ..lineTo(base.dx - perp.dx * halfH, base.dy - perp.dy * halfH)
    ..close();
  canvas.drawPath(
    arrow,
    Paint()
      ..color = color
      ..style = PaintingStyle.fill,
  );
}

class _KnowledgeEdgePainter extends CustomPainter {
  final List<_RoutedKgEdge> edges;
  final String? focusedNodeId;
  final bool isHoverFocus;

  const _KnowledgeEdgePainter({
    required this.edges,
    this.focusedNodeId,
    this.isHoverFocus = false,
  });

  bool _isConnected(_RoutedKgEdge e) =>
      focusedNodeId == null || e.fromId == focusedNodeId || e.toId == focusedNodeId;

  void _paintEdge(Canvas canvas, _RoutedKgEdge item, {required bool dimmed, required bool emphasized}) {
    final style = _kgRelationStyle(item.relation);
    final dimAlpha = isHoverFocus ? 0.12 : 0.2;
    final alphaFactor = dimmed ? dimAlpha : 1.0;
    final strokeW = emphasized ? 2.2 : (dimmed ? 1.2 : 1.5);
    final lineAlpha = dimmed ? 1.0 : (emphasized ? 0.94 : 0.56);

    if (!dimmed && emphasized) {
      canvas.drawPath(
        item.path,
        Paint()
          ..color = style.color.withValues(alpha: 0.22)
          ..strokeWidth = 5.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }

    canvas.drawPath(
      item.dashedPath ?? item.path,
      Paint()
        ..color = style.color.withValues(alpha: lineAlpha * alphaFactor)
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    canvas.drawCircle(
      item.p1,
      dimmed ? 1.8 : (emphasized ? 3.2 : 2.3),
      Paint()
        ..color = style.color.withValues(alpha: 0.85 * alphaFactor)
        ..style = PaintingStyle.fill,
    );

    _drawKgArrowHead(
      canvas,
      item.p2,
      item.arrowDir,
      style.pillColor.withValues(alpha: (emphasized ? 0.98 : 0.82) * alphaFactor),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (focusedNodeId == null) {
      for (final item in edges) {
        _paintEdge(canvas, item, dimmed: false, emphasized: false);
      }
      return;
    }
    for (final item in edges) {
      if (!_isConnected(item)) {
        _paintEdge(canvas, item, dimmed: true, emphasized: false);
      }
    }
    for (final item in edges) {
      if (_isConnected(item)) {
        _paintEdge(canvas, item, dimmed: false, emphasized: true);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _KnowledgeEdgePainter oldDelegate) =>
      !identical(oldDelegate.edges, edges) ||
      oldDelegate.focusedNodeId != focusedNodeId ||
      oldDelegate.isHoverFocus != isHoverFocus;
}

class _KnowledgeEdgeLabelPainter extends CustomPainter {
  final List<_RoutedKgEdge> edges;
  final String? focusedNodeId;
  final bool showAllLabels;

  const _KnowledgeEdgeLabelPainter({
    required this.edges,
    this.focusedNodeId,
    required this.showAllLabels,
  });

  bool _isConnected(_RoutedKgEdge e) =>
      focusedNodeId == null || e.fromId == focusedNodeId || e.toId == focusedNodeId;

  void _paintLabel(Canvas canvas, Size size, _RoutedKgEdge item, {required bool dimmed, required bool emphasized}) {
    final style = _kgRelationStyle(item.relation);
    final alphaFactor = dimmed ? 0.18 : 1.0;

    final tp = TextPainter(
      text: TextSpan(
        text: style.label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.25,
          color: style.pillColor.withValues(alpha: alphaFactor),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    const padX = 6.0;
    const padY = 2.0;
    final w = tp.width + padX * 2;
    final h = tp.height + padY * 2;
    final cx = item.labelPos.dx.clamp(w * 0.5 + 4.0, math.max(w * 0.5 + 4.0, size.width - w * 0.5 - 4.0)).toDouble();
    final cy = item.labelPos.dy.clamp(h * 0.5 + 2.0, math.max(h * 0.5 + 2.0, size.height - h * 0.5 - 2.0)).toDouble();
    final rect = Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(999));

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = AppTheme.surface.withValues(alpha: dimmed ? 0.28 : 0.94)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = style.color.withValues(alpha: (emphasized ? 0.94 : 0.7) * alphaFactor)
        ..strokeWidth = emphasized ? 1.2 : 1.0
        ..style = PaintingStyle.stroke,
    );
    tp.paint(canvas, Offset(rect.left + padX, rect.top + padY));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (focusedNodeId == null) {
      if (!showAllLabels) return;
      for (final item in edges) {
        _paintLabel(canvas, size, item, dimmed: false, emphasized: false);
      }
      return;
    }
    if (showAllLabels) {
      for (final item in edges) {
        if (!_isConnected(item)) {
          _paintLabel(canvas, size, item, dimmed: true, emphasized: false);
        }
      }
    }
    for (final item in edges) {
      if (_isConnected(item)) {
        _paintLabel(canvas, size, item, dimmed: false, emphasized: true);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _KnowledgeEdgeLabelPainter oldDelegate) =>
      !identical(oldDelegate.edges, edges) ||
      oldDelegate.focusedNodeId != focusedNodeId ||
      oldDelegate.showAllLabels != showAllLabels;
}

class _KnowledgeInspector extends ConsumerWidget {
  final String projectId;
  final KnowledgeNode node;
  final List<KnowledgeNode> allNodes;
  final List<KnowledgeEdge> edges;
  final List<DAGKnowledgeLink> dagLinks;
  final VoidCallback onClose;
  final VoidCallback onEditSupersede;
  final VoidCallback onAddEdge;
  final VoidCallback onChanged;

  const _KnowledgeInspector({
    required this.projectId,
    required this.node,
    required this.allNodes,
    required this.edges,
    required this.dagLinks,
    required this.onClose,
    required this.onEditSupersede,
    required this.onAddEdge,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final relatedEdges = edges.where((e) => e.fromId == node.id || e.toId == node.id).toList();
    String titleOf(String id) => allNodes.where((n) => n.id == id).firstOrNull?.title ?? id;

    return Container(
      color: AppTheme.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusBadge(label: node.scope, color: node.scope == 'project' ? const Color(0xFF38BDF8) : const Color(0xFFA855F7)),
              const SizedBox(width: 6),
              StatusBadge(label: node.status, color: AppTheme.knowledgeStatusColor(node.status)),
              const Spacer(),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close, size: 18)),
            ],
          ),
          const SizedBox(height: 8),
          Text(node.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [for (final t in node.tags) StatusBadge(label: '#$t', color: const Color(0xFF94A3B8))],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(node.content, style: const TextStyle(fontSize: 13, height: 1.45)),
                  const Divider(height: 22),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          await ref.read(apiClientProvider).markKnowledgeStatus(projectId, node.id, 'verify');
                          onChanged();
                        },
                        icon: const Icon(Icons.verified_outlined, size: 15),
                        label: const Text('Verify'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await ref.read(apiClientProvider).markKnowledgeStatus(projectId, node.id, 'stale');
                          onChanged();
                        },
                        icon: const Icon(Icons.schedule, size: 15),
                        label: const Text('Mark Stale'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onEditSupersede,
                        icon: const Icon(Icons.edit_note, size: 15),
                        label: const Text('Update/Supersede'),
                      ),
                      if (node.scope == 'role')
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            await ref.read(apiClientProvider).upsertKnowledgeNode(
                                  projectId,
                                  nodeId: node.id,
                                  mode: 'update',
                                  scope: 'project',
                                  kind: node.kind,
                                  title: node.title,
                                  content: node.content,
                                  promoteToProject: true,
                                );
                            onChanged();
                          },
                          icon: const Icon(Icons.publish, size: 15),
                          label: const Text('Promote to Project'),
                        ),
                      OutlinedButton.icon(
                        onPressed: onAddEdge,
                        icon: const Icon(Icons.add_link, size: 15),
                        label: const Text('Connect Node'),
                      ),
                    ],
                  ),
                  const Divider(height: 22),
                  if (relatedEdges.isNotEmpty) ...[
                    const Text('Connected Knowledge', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Colors.white60)),
                    const SizedBox(height: 4),
                    for (final e in relatedEdges)
                      Text(
                        e.fromId == node.id ? '-> [${e.relation}] ${titleOf(e.toId)}' : '<- [${e.relation}] ${titleOf(e.fromId)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    const SizedBox(height: 10),
                  ],
                  if (dagLinks.isNotEmpty) ...[
                    const Text('Linked DAG Nodes', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Colors.white60)),
                    const SizedBox(height: 4),
                    for (final l in dagLinks) Text('${l.relation}: ${l.dagNodeId}', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                  ],
                  const Text('Version History', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Colors.white60)),
                  const SizedBox(height: 6),
                  ref.watch(knowledgeHistoryProvider((projectId: projectId, nodeId: node.id))).when(
                        loading: () => const SizedBox(height: 24, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                        error: (e, _) => Text('Error: $e', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                        data: (hist) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final h in hist)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text('• [${h.status}] ${h.title} (rev ${h.revision})', style: const TextStyle(fontSize: 12)),
                              ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
