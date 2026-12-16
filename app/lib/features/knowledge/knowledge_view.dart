import 'dart:math' as math;

import 'package:flutter/gestures.dart';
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

class _KgClusterHalo {
  final int clusterId;
  final Color color;
  final Set<String> memberIds;

  const _KgClusterHalo({
    required this.clusterId,
    required this.color,
    required this.memberIds,
  });
}

class _KgStraightEdge {
  final String fromId;
  final String toId;
  final String relation;
  final Offset p1;
  final Offset p2;
  final Offset arrowDir;
  final Offset labelPos;
  final bool dashed;

  const _KgStraightEdge({
    required this.fromId,
    required this.toId,
    required this.relation,
    required this.p1,
    required this.p2,
    required this.arrowDir,
    required this.labelPos,
    required this.dashed,
  });
}

class _KgClusterLayout {
  final Map<String, Offset> baseCenters;
  final Map<String, double> radii;
  final Map<String, Color> nodeColors;
  final Map<String, int> nodeClusterId;
  final Map<String, Set<String>> neighbors;
  final List<_KgClusterHalo> halos;
  final Rect contentBounds;
  final double width;
  final double height;

  const _KgClusterLayout({
    required this.baseCenters,
    required this.radii,
    required this.nodeColors,
    required this.nodeClusterId,
    required this.neighbors,
    required this.halos,
    required this.contentBounds,
    required this.width,
    required this.height,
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

class _KnowledgeGraphCanvasState extends State<_KnowledgeGraphCanvas> with SingleTickerProviderStateMixin {
  static const double _labelW = 128.0;
  static const double _canvasPad = 120.0;
  static const double _clusterGap = 86.0;
  static const double _minScale = 0.25;
  static const double _maxScale = 2.5;
  static const List<Color> _clusterPalette = [
    AppTheme.cyan,
    AppTheme.emerald,
    Color(0xFFA855F7),
    AppTheme.amber,
    AppTheme.accent,
    AppTheme.rose,
  ];

  final TransformationController _transformCtrl = TransformationController();
  late final AnimationController _floatCtrl;
  late _KgClusterLayout _layout;
  final Map<String, Offset> _manualCenters = <String, Offset>{};
  final Map<String, Offset> _pinnedAmbient = <String, Offset>{};
  String? _hoveredNodeId;
  String? _draggingNodeId;
  bool _isPanningCanvas = false;
  bool _userTransformed = false;
  bool? _showAllEdgeLabelsOverride;
  Size _viewportSize = Size.zero;
  Size _lastLayoutViewport = Size.zero;
  Size? _pendingLayoutViewport;

  bool get _showAllEdgeLabels => _showAllEdgeLabelsOverride ?? (widget.data.edges.length <= 8);

  static double _nodeRadius(int degree) => (9.0 + math.min(7.0, math.sqrt(degree) * 2.4)).clamp(9.0, 16.0).toDouble();

  static double _hitSizeForRadius(double radius) => math.max(36.0, radius * 2 + 12.0).clamp(36.0, 44.0).toDouble();

  static int _stableNodeHash(String id) {
    var hash = 0x811c9dc5;
    for (var i = 0; i < id.length; i++) {
      hash ^= id.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  static Offset _ambientOffset(String nodeId, double phase01) {
    final theta = phase01 * math.pi * 2.0;
    final h = _stableNodeHash(nodeId);
    final h2 = _stableNodeHash('$nodeId#y');

    final p1 = ((h & 0xFFFF) / 65535.0) * math.pi * 2.0;
    final p2 = (((h >> 16) & 0xFFFF) / 65535.0) * math.pi * 2.0;
    final p3 = ((h2 & 0xFFFF) / 65535.0) * math.pi * 2.0;
    final p4 = (((h2 >> 16) & 0xFFFF) / 65535.0) * math.pi * 2.0;

    final fx1 = 2 + (h & 1);
    final fx2 = fx1 + 1 + ((h >> 2) & 1);
    final fy1 = 2 + (h2 & 1);
    final fy2 = fy1 + 1 + ((h2 >> 2) & 1);

    final ax1 = 4.2 + (((h >> 4) & 0xF) / 15.0) * 2.4;
    final ax2 = 1.8 + (((h >> 8) & 0xF) / 15.0) * 1.4;
    final ay1 = 4.2 + (((h2 >> 4) & 0xF) / 15.0) * 2.4;
    final ay2 = 1.8 + (((h2 >> 8) & 0xF) / 15.0) * 1.4;

    final dx = math.sin(theta * fx1 + p1) * ax1 + math.cos(theta * fx2 + p2) * ax2;
    final dy = math.cos(theta * fy1 + p3) * ay1 + math.sin(theta * fy2 + p4) * ay2;
    return Offset(dx, dy);
  }

  Map<String, Offset> _liveCentersForPhase(double phase01) {
    final out = <String, Offset>{};
    for (final entry in _layout.baseCenters.entries) {
      final id = entry.key;
      final base = _manualCenters[id] ?? entry.value;
      final pinned = _pinnedAmbient[id];
      final drift = pinned ?? _ambientOffset(id, phase01);
      out[id] = base + drift;
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 36),
    )..repeat();
    _layout = _computeClusteredLayout(widget.data);
  }

  @override
  void didUpdateWidget(covariant _KnowledgeGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data)) {
      final validIds = {for (final n in widget.data.nodes) n.id};
      _manualCenters.removeWhere((id, _) => !validIds.contains(id));
      _pinnedAmbient.removeWhere((id, _) => !validIds.contains(id));
      if (_hoveredNodeId != null && !validIds.contains(_hoveredNodeId)) {
        _hoveredNodeId = null;
      }
      if (_draggingNodeId != null && !validIds.contains(_draggingNodeId)) {
        _draggingNodeId = null;
      }
      _layout = _computeClusteredLayout(widget.data, viewport: _viewportSize);
      if (!_userTransformed && !_viewportSize.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_userTransformed) {
            _fitToViewport();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    _transformCtrl.dispose();
    super.dispose();
  }

  void _zoomAt(double factor, Offset focal, {bool userInitiated = true}) {
    if (_viewportSize.isEmpty) return;
    final currentScale = _transformCtrl.value.getMaxScaleOnAxis();
    final targetScale = (currentScale * factor).clamp(_minScale, _maxScale);
    final appliedFactor = targetScale / currentScale;
    if ((appliedFactor - 1.0).abs() < 0.0005) return;

    final curTx = _transformCtrl.value.storage[12];
    final curTy = _transformCtrl.value.storage[13];
    final newTx = focal.dx - (focal.dx - curTx) * appliedFactor;
    final newTy = focal.dy - (focal.dy - curTy) * appliedFactor;
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(newTx, newTy, 0.0, 1.0)
      ..scaleByDouble(targetScale, targetScale, 1.0, 1.0);
    if (userInitiated) {
      _userTransformed = true;
    }
  }

  void _zoomBy(double factor) {
    if (_viewportSize.isEmpty) return;
    _zoomAt(factor, Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5));
  }

  void _panBy(Offset delta) {
    if (delta == Offset.zero) return;
    final scale = _transformCtrl.value.getMaxScaleOnAxis();
    final nextTx = _transformCtrl.value.storage[12] + delta.dx;
    final nextTy = _transformCtrl.value.storage[13] + delta.dy;
    final mat = _transformCtrl.value.clone();
    final minX = -_layout.width * scale + 80.0;
    final maxX = _viewportSize.width - 80.0;
    final minY = -_layout.height * scale + 80.0;
    final maxY = _viewportSize.height - 80.0;
    mat.storage[12] = minX <= maxX ? nextTx.clamp(minX, maxX).toDouble() : nextTx;
    mat.storage[13] = minY <= maxY ? nextTy.clamp(minY, maxY).toDouble() : nextTy;
    _transformCtrl.value = mat;
    _userTransformed = true;
  }

  void _fitToViewport({double maxScale = 1.25}) {
    if (_viewportSize.isEmpty || _layout.contentBounds.isEmpty) {
      _transformCtrl.value = Matrix4.identity();
      return;
    }
    const margin = 40.0;
    final availW = math.max(120.0, _viewportSize.width - margin * 2);
    final availH = math.max(120.0, _viewportSize.height - margin * 2);
    final bounds = _layout.contentBounds;
    final scale = math.min(availW / bounds.width, availH / bounds.height).clamp(_minScale, maxScale);
    final tx = _viewportSize.width * 0.5 - bounds.center.dx * scale;
    final ty = _viewportSize.height * 0.5 - bounds.center.dy * scale;
    _transformCtrl.value = Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0);
    _userTransformed = false;
  }

  _KgClusterLayout _computeClusteredLayout(KnowledgeGraphData data, {Size viewport = Size.zero}) {
    final nodes = data.nodes;
    final nodeById = {for (final n in nodes) n.id: n};
    final neighbors = <String, Set<String>>{for (final n in nodes) n.id: <String>{}};
    final validEdges = <KnowledgeEdge>[];

    for (final e in data.edges) {
      if (e.fromId == e.toId) continue;
      if (!nodeById.containsKey(e.fromId) || !nodeById.containsKey(e.toId)) continue;
      neighbors[e.fromId]!.add(e.toId);
      neighbors[e.toId]!.add(e.fromId);
      validEdges.add(e);
    }

    int degOf(String id) => neighbors[id]?.length ?? 0;
    final radii = <String, double>{for (final n in nodes) n.id: _nodeRadius(degOf(n.id))};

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
      final degA = a.fold<int>(0, (s, id) => s + degOf(id));
      final degB = b.fold<int>(0, (s, id) => s + degOf(id));
      if (degA != degB) return degB.compareTo(degA);
      return a.first.compareTo(b.first);
    });

    final nodeColors = <String, Color>{};
    final nodeClusterId = <String, int>{};
    final halos = <_KgClusterHalo>[];
    final compLayouts = <({
      int clusterId,
      Map<String, Offset> localPos,
      double width,
      double height,
      Offset minCorner,
    })>[];

    for (var compIdx = 0; compIdx < connectedComponents.length; compIdx++) {
      final comp = [...connectedComponents[compIdx]]
        ..sort((a, b) {
          final dc = degOf(b).compareTo(degOf(a));
          return dc != 0 ? dc : a.compareTo(b);
        });
      final clusterColor = _clusterPalette[compIdx % _clusterPalette.length];
      final memberSet = comp.toSet();
      for (final id in comp) {
        nodeColors[id] = clusterColor;
        nodeClusterId[id] = compIdx;
      }
      halos.add(_KgClusterHalo(clusterId: compIdx, color: clusterColor, memberIds: memberSet));

      // Deterministic golden-angle initialization (highest-degree hub at origin)
      final pos = <String, Offset>{};
      for (var i = 0; i < comp.length; i++) {
        if (i == 0) {
          pos[comp[i]] = Offset.zero;
        } else {
          final angle = i * 2.399963229728653;
          final dist = 92.0 + 30.0 * math.sqrt(i);
          pos[comp[i]] = Offset(math.cos(angle) * dist, math.sin(angle) * dist);
        }
      }

      final compEdges = validEdges.where((e) => memberSet.contains(e.fromId) && memberSet.contains(e.toId)).toList();

      const totalIters = 140;
      for (var iter = 0; iter < totalIters; iter++) {
        final t = iter / (totalIters - 1);
        final maxStep = 26.0 * (1.0 - t) + 1.5 * t;
        final disp = <String, Offset>{for (final id in comp) id: Offset.zero};

        for (var i = 0; i < comp.length; i++) {
          final u = comp[i];
          for (var j = i + 1; j < comp.length; j++) {
            final v = comp[j];
            var delta = pos[u]! - pos[v]!;
            var dist = delta.distance;
            if (dist < 0.01) {
              delta = Offset(1.0 + (i % 3) * 0.3, 0.7 - (j % 3) * 0.3);
              dist = delta.distance;
            }
            final dir = delta / dist;
            final rep = 14500.0 / math.max(900.0, dist * dist);
            final collisionBoost = dist < 118.0 ? (118.0 - dist) * 0.45 : 0.0;
            final push = dir * (rep + collisionBoost);
            disp[u] = disp[u]! + push;
            disp[v] = disp[v]! - push;
          }
        }

        for (final e in compEdges) {
          final delta = pos[e.toId]! - pos[e.fromId]!;
          final dist = math.max(0.01, delta.distance);
          final dir = delta / dist;
          final idealLen = 128.0 + math.min(34.0, (degOf(e.fromId) + degOf(e.toId)) * 3.0);
          final spring = dir * ((dist - idealLen) * 0.14);
          disp[e.fromId] = disp[e.fromId]! + spring;
          disp[e.toId] = disp[e.toId]! - spring;
        }

        for (final id in comp) {
          disp[id] = disp[id]! - pos[id]! * 0.025;
        }

        for (final id in comp) {
          final d = disp[id]!;
          final mag = d.distance;
          if (mag > 0.001) {
            pos[id] = pos[id]! + d * (math.min(mag, maxStep) / mag);
          }
        }
      }

      // Collision resolution ensuring circles & labels underneath stay separated even with ambient drift
      for (var pass = 0; pass < 14; pass++) {
        for (var i = 0; i < comp.length; i++) {
          final u = comp[i];
          for (var j = i + 1; j < comp.length; j++) {
            final v = comp[j];
            var delta = pos[u]! - pos[v]!;
            var dist = delta.distance;
            if (dist < 0.01) {
              delta = const Offset(1.0, 0.5);
              dist = delta.distance;
            }
            final minReq = (delta.dy.abs() < 56.0) ? 132.0 : 98.0;
            if (dist < minReq) {
              final push = (delta / dist) * ((minReq - dist) * 0.52);
              pos[u] = pos[u]! + push;
              pos[v] = pos[v]! - push;
            }
          }
        }
      }

      double minX = double.infinity;
      double minY = double.infinity;
      double maxX = -double.infinity;
      double maxY = -double.infinity;
      for (final id in comp) {
        final p = pos[id]!;
        minX = math.min(minX, p.dx - _labelW * 0.5);
        maxX = math.max(maxX, p.dx + _labelW * 0.5);
        minY = math.min(minY, p.dy - 26.0);
        maxY = math.max(maxY, p.dy + 54.0);
      }

      compLayouts.add((
        clusterId: compIdx,
        localPos: pos,
        width: math.max(160.0, maxX - minX),
        height: math.max(120.0, maxY - minY),
        minCorner: Offset(minX, minY),
      ));
    }

    final baseCenters = <String, Offset>{};
    final shelfLimit = viewport.width > 0
        ? math.max(960.0, viewport.width - _canvasPad * 1.4)
        : math.max(1020.0, math.sqrt(math.max(1, nodes.length)) * 250.0);
    double shelfX = _canvasPad;
    double shelfY = _canvasPad;
    double rowMaxH = 0.0;
    double packedMaxBottom = _canvasPad;

    for (final c in compLayouts) {
      if (shelfX > _canvasPad && shelfX + c.width > shelfLimit) {
        shelfX = _canvasPad;
        shelfY += rowMaxH + _clusterGap;
        rowMaxH = 0.0;
      }
      final originShift = Offset(shelfX, shelfY) - c.minCorner;
      for (final entry in c.localPos.entries) {
        baseCenters[entry.key] = entry.value + originShift;
      }
      packedMaxBottom = math.max(packedMaxBottom, shelfY + c.height);
      shelfX += c.width + _clusterGap;
      rowMaxH = math.max(rowMaxH, c.height);
    }

    if (isolatedIds.isNotEmpty) {
      final startY = compLayouts.isEmpty ? _canvasPad : (packedMaxBottom + _clusterGap * 0.75);
      final maxColsForViewport = viewport.width > 0
          ? math.max(3, math.min(9, ((viewport.width - _canvasPad) / 148.0).floor()))
          : math.max(3, math.min(6, math.sqrt(isolatedIds.length).ceil()));
      final isoCols = math.min(isolatedIds.length, maxColsForViewport).clamp(1, 9);
      const stepX = 148.0;
      const stepY = 86.0;
      for (var i = 0; i < isolatedIds.length; i++) {
        final id = isolatedIds[i];
        final n = nodeById[id]!;
        nodeColors[id] = n.scope == 'project' ? AppTheme.cyan : const Color(0xFFA855F7);
        nodeClusterId[id] = -1;
        final col = i % isoCols;
        final row = i ~/ isoCols;
        final center = Offset(_canvasPad + _labelW * 0.5 + col * stepX, startY + 24.0 + row * stepY);
        baseCenters[id] = center;
      }
    }

    double minX = double.infinity;
    double maxX = double.negativeInfinity;
    double minY = double.infinity;
    double maxY = double.negativeInfinity;
    for (final entry in baseCenters.entries) {
      final id = entry.key;
      final c = entry.value;
      final r = radii[id] ?? 12.0;
      final halfW = math.max(r + 12.0, _labelW * 0.5);
      minX = math.min(minX, c.dx - halfW);
      maxX = math.max(maxX, c.dx + halfW);
      minY = math.min(minY, c.dy - r - 18.0);
      maxY = math.max(maxY, c.dy + r + 42.0);
    }

    final rawBounds = baseCenters.isEmpty
        ? const Rect.fromLTWH(_canvasPad, _canvasPad, 400.0, 280.0)
        : Rect.fromLTRB(minX, minY, maxX, maxY);

    final targetW = viewport.width > 0 ? viewport.width : 960.0;
    final targetH = viewport.height > 0 ? viewport.height : 620.0;
    final width = math.max(targetW, rawBounds.width + _canvasPad * 2);
    final height = math.max(targetH, rawBounds.height + _canvasPad * 2);

    // Center all laid-out clusters & isolated nodes inside the viewport/canvas.
    final centerShift = Offset(
      (width - rawBounds.width) * 0.5 - rawBounds.left,
      (height - rawBounds.height) * 0.5 - rawBounds.top,
    );
    if (baseCenters.isNotEmpty) {
      for (final id in baseCenters.keys.toList()) {
        baseCenters[id] = baseCenters[id]! + centerShift;
      }
    }
    final contentBounds = baseCenters.isEmpty
        ? Rect.fromCenter(center: Offset(width * 0.5, height * 0.5), width: 320.0, height: 220.0)
        : rawBounds.shift(centerShift);

    return _KgClusterLayout(
      baseCenters: baseCenters,
      radii: radii,
      nodeColors: nodeColors,
      nodeClusterId: nodeClusterId,
      neighbors: neighbors,
      halos: halos,
      contentBounds: contentBounds,
      width: width,
      height: height,
    );
  }

  List<_KgStraightEdge> _computeStraightEdges(Map<String, Offset> centers) {
    final pairGroups = <String, List<KnowledgeEdge>>{};
    for (final e in widget.data.edges) {
      if (e.fromId == e.toId) continue;
      if (!centers.containsKey(e.fromId) || !centers.containsKey(e.toId)) continue;
      final key = e.fromId.compareTo(e.toId) <= 0 ? '${e.fromId}::${e.toId}' : '${e.toId}::${e.fromId}';
      pairGroups.putIfAbsent(key, () => []).add(e);
    }

    final out = <_KgStraightEdge>[];
    for (final group in pairGroups.values) {
      for (var idx = 0; idx < group.length; idx++) {
        final e = group[idx];
        final c1 = centers[e.fromId]!;
        final c2 = centers[e.toId]!;
        final delta = c2 - c1;
        final dist = delta.distance;
        final r1 = _layout.radii[e.fromId] ?? 11.0;
        final r2 = _layout.radii[e.toId] ?? 11.0;
        if (dist < r1 + r2 + 6.0) continue;

        final dir = delta / dist;
        final perp = Offset(-dir.dy, dir.dx);
        final laneShift = group.length == 1 ? 0.0 : (idx - (group.length - 1) * 0.5) * 9.0;

        final p1 = c1 + dir * (r1 + 4.0) + perp * laneShift;
        final p2 = c2 - dir * (r2 + 5.0) + perp * laneShift;
        final labelOffset = laneShift == 0.0 ? -11.0 : laneShift * 1.4;
        final labelPos = Offset.lerp(p1, p2, 0.5)! + perp * labelOffset;
        final style = _kgRelationStyle(e.relation);

        out.add(_KgStraightEdge(
          fromId: e.fromId,
          toId: e.toId,
          relation: e.relation,
          p1: p1,
          p2: p2,
          arrowDir: dir,
          labelPos: labelPos,
          dashed: style.dashed,
        ));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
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
                'Scroll to zoom · Drag background to pan · Drag circles to adjust · Hover node for 1-hop links',
                style: TextStyle(fontSize: 11.5, color: Colors.white54),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final vp = constraints.biggest;
              _viewportSize = vp;
              final shouldRelayout = _lastLayoutViewport == Size.zero ||
                  (_manualCenters.isEmpty &&
                      ((vp.width - _lastLayoutViewport.width).abs() > 48.0 ||
                          (vp.height - _lastLayoutViewport.height).abs() > 48.0));
              if (vp.width > 0 && vp.height > 0 && _pendingLayoutViewport != vp && shouldRelayout) {
                _pendingLayoutViewport = vp;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || _viewportSize.isEmpty) return;
                  _pendingLayoutViewport = null;
                  setState(() {
                    _lastLayoutViewport = _viewportSize;
                    _layout = _computeClusteredLayout(widget.data, viewport: _viewportSize);
                  });
                  if (!_userTransformed) {
                    _fitToViewport();
                  }
                });
              }

              return ClipRect(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      final dy = event.scrollDelta.dy;
                      if (dy.abs() > 0.01) {
                        final factor = math.exp(-dy * 0.0022).clamp(0.75, 1.35);
                        _zoomAt(factor, event.localPosition);
                      }
                    } else if (event is PointerScaleEvent) {
                      _zoomAt(event.scale, event.localPosition);
                    }
                  },
                  child: MouseRegion(
                    cursor: _isPanningCanvas ? SystemMouseCursors.grabbing : MouseCursor.defer,
                    child: DotGridBackground(
                      dotColor: Colors.white.withValues(alpha: 0.04),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onPanStart: (_) {
                                if (_draggingNodeId == null) {
                                  setState(() => _isPanningCanvas = true);
                                }
                              },
                              onPanUpdate: (details) {
                                if (_draggingNodeId == null) {
                                  _panBy(details.delta);
                                }
                              },
                              onPanEnd: (_) {
                                if (_isPanningCanvas) {
                                  setState(() => _isPanningCanvas = false);
                                }
                              },
                              onPanCancel: () {
                                if (_isPanningCanvas) {
                                  setState(() => _isPanningCanvas = false);
                                }
                              },
                            ),
                          ),
                          Positioned.fill(
                            child: OverflowBox(
                              alignment: Alignment.topLeft,
                              minWidth: 0,
                              maxWidth: double.infinity,
                              minHeight: 0,
                              maxHeight: double.infinity,
                              child: ValueListenableBuilder<Matrix4>(
                                valueListenable: _transformCtrl,
                                builder: (context, matrix, child) {
                                  return Transform(
                                    alignment: Alignment.topLeft,
                                    transform: matrix,
                                    child: child,
                                  );
                                },
                                child: SizedBox(
                                  width: _layout.width,
                                  height: _layout.height,
                                  child: AnimatedBuilder(
                                    animation: _floatCtrl,
                                    builder: (context, _) {
                                      final phase = _floatCtrl.value;
                                      final centers = _liveCentersForPhase(phase);
                                      final straightEdges = _computeStraightEdges(centers);

                                      return Stack(
                                        children: [
                                          IgnorePointer(
                                            child: RepaintBoundary(
                                              child: CustomPaint(
                                                size: Size(_layout.width, _layout.height),
                                                painter: _KnowledgeClusterHaloPainter(
                                                  halos: _layout.halos,
                                                  centers: centers,
                                                  radii: _layout.radii,
                                                  focusedClusterId: focusId == null ? null : _layout.nodeClusterId[focusId],
                                                ),
                                              ),
                                            ),
                                          ),
                                          IgnorePointer(
                                            child: RepaintBoundary(
                                              child: CustomPaint(
                                                size: Size(_layout.width, _layout.height),
                                                painter: _KnowledgeEdgePainter(
                                                  edges: straightEdges,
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
                                                  edges: straightEdges,
                                                  focusedNodeId: focusId,
                                                  showAllLabels: _showAllEdgeLabels,
                                                ),
                                              ),
                                            ),
                                          ),
                                          for (final n in widget.data.nodes)
                                            Builder(builder: (context) {
                                              final center = centers[n.id] ?? const Offset(120, 120);
                                              final radius = _layout.radii[n.id] ?? 11.0;
                                              final hitSize = _hitSizeForRadius(radius);
                                              final color = _layout.nodeColors[n.id] ?? AppTheme.cyan;
                                              final opacity = _nodeOpacity(n, focusedIds, isHoverFocus);
                                              final highlighted = focusedIds == null || focusedIds.contains(n.id);

                                              return Positioned(
                                                left: center.dx - _labelW * 0.5,
                                                top: center.dy - hitSize * 0.5,
                                                child: AnimatedOpacity(
                                                  duration: const Duration(milliseconds: 140),
                                                  curve: Curves.easeOut,
                                                  opacity: opacity,
                                                  child: SizedBox(
                                                    width: _labelW,
                                                    child: Column(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        MouseRegion(
                                                          cursor: _draggingNodeId == n.id ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
                                                          onEnter: (_) {
                                                            if (_draggingNodeId == null && _hoveredNodeId != n.id) {
                                                              setState(() {
                                                                _hoveredNodeId = n.id;
                                                                _pinnedAmbient[n.id] = _ambientOffset(n.id, _floatCtrl.value);
                                                              });
                                                            }
                                                          },
                                                          onExit: (_) {
                                                            if (_draggingNodeId == null && _hoveredNodeId == n.id) {
                                                              setState(() {
                                                                _hoveredNodeId = null;
                                                                _pinnedAmbient.remove(n.id);
                                                              });
                                                            }
                                                          },
                                                          child: GestureDetector(
                                                            key: ValueKey('kg-node-${n.id}'),
                                                            behavior: HitTestBehavior.opaque,
                                                            onTap: () => widget.onSelect(n.id),
                                                            onPanStart: (_) {
                                                              setState(() {
                                                                _draggingNodeId = n.id;
                                                                _hoveredNodeId = n.id;
                                                                _pinnedAmbient.putIfAbsent(
                                                                  n.id,
                                                                  () => _ambientOffset(n.id, _floatCtrl.value),
                                                                );
                                                              });
                                                            },
                                                            onPanUpdate: (details) {
                                                              final scale = math.max(0.1, _transformCtrl.value.getMaxScaleOnAxis());
                                                              final cur = _manualCenters[n.id] ?? _layout.baseCenters[n.id] ?? Offset.zero;
                                                              final next = Offset(
                                                                (cur.dx + details.delta.dx / scale)
                                                                    .clamp(_labelW * 0.5 + 12.0, math.max(_labelW * 0.5 + 12.0, _layout.width - _labelW * 0.5 - 12.0))
                                                                    .toDouble(),
                                                                (cur.dy + details.delta.dy / scale)
                                                                    .clamp(hitSize * 0.5 + 12.0, math.max(hitSize * 0.5 + 12.0, _layout.height - 60.0))
                                                                    .toDouble(),
                                                              );
                                                              setState(() {
                                                                _manualCenters[n.id] = next;
                                                              });
                                                            },
                                                            onPanEnd: (_) {
                                                              setState(() {
                                                                _draggingNodeId = null;
                                                                _pinnedAmbient.remove(n.id);
                                                              });
                                                            },
                                                            onPanCancel: () {
                                                              setState(() {
                                                                _draggingNodeId = null;
                                                                _pinnedAmbient.remove(n.id);
                                                              });
                                                            },
                                                            child: _KnowledgeCircleNode(
                                                              node: n,
                                                              radius: radius,
                                                              hitSize: hitSize,
                                                              clusterColor: color,
                                                              selected: n.id == widget.selectedId,
                                                              hovered: _hoveredNodeId == n.id || _draggingNodeId == n.id,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(height: 2),
                                                        IgnorePointer(
                                                          child: Text(
                                                            n.title,
                                                            maxLines: 2,
                                                            overflow: TextOverflow.ellipsis,
                                                            textAlign: TextAlign.center,
                                                            style: TextStyle(
                                                              fontSize: 11.0,
                                                              height: 1.2,
                                                              fontWeight: (n.id == widget.selectedId || _hoveredNodeId == n.id)
                                                                  ? FontWeight.w700
                                                                  : FontWeight.w500,
                                                              color: highlighted ? Colors.white.withValues(alpha: 0.92) : Colors.white54,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              );
                                            }),
                                        ],
                                      );
                                    },
                                  ),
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
                                  ValueListenableBuilder<Matrix4>(
                                    valueListenable: _transformCtrl,
                                    builder: (context, matrix, _) {
                                      final pct = (matrix.getMaxScaleOnAxis() * 100).round();
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: Text(
                                          '$pct%',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white70,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Zoom in',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    onPressed: () => _zoomBy(1.25),
                                    icon: const Icon(Icons.add),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _fitToViewport(),
                                    icon: const Icon(Icons.fit_screen, size: 15),
                                    label: const Text('Fit', style: TextStyle(fontSize: 12)),
                                  ),
                                  if (_manualCenters.isNotEmpty) ...[
                                    const SizedBox(width: 2),
                                    TextButton.icon(
                                      onPressed: () {
                                        setState(() {
                                          _manualCenters.clear();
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
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static double _nodeOpacity(KnowledgeNode n, Set<String>? focusedIds, bool isHoverFocus) {
    final base = n.status == 'superseded' ? 0.58 : 1.0;
    if (focusedIds != null && !focusedIds.contains(n.id)) {
      return base * (isHoverFocus ? 0.22 : 0.34);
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

class _KnowledgeCircleNode extends StatelessWidget {
  final KnowledgeNode node;
  final double radius;
  final double hitSize;
  final Color clusterColor;
  final bool selected;
  final bool hovered;

  const _KnowledgeCircleNode({
    required this.node,
    required this.radius,
    required this.hitSize,
    required this.clusterColor,
    required this.selected,
    required this.hovered,
  });

  @override
  Widget build(BuildContext context) {
    final ringColor = selected ? AppTheme.gold : clusterColor;
    final diameter = radius * 2;
    final isSuperseded = node.status == 'superseded';
    final isStale = node.status == 'stale';

    Widget circle = Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Color.lerp(AppTheme.surfaceElevated, ringColor, (selected || hovered) ? 0.24 : 0.14),
        border: isSuperseded
            ? null
            : Border.all(
                color: ringColor.withValues(alpha: (selected || hovered) ? 1.0 : 0.86),
                width: (selected || hovered) ? 2.6 : 1.9,
              ),
        boxShadow: [
          BoxShadow(
            color: ringColor.withValues(alpha: selected ? 0.42 : (hovered ? 0.34 : 0.14)),
            blurRadius: (selected || hovered) ? 14 : 8,
            spreadRadius: (selected || hovered) ? 1.5 : 0.0,
          ),
        ],
      ),
      child: isSuperseded
          ? CustomPaint(
              painter: _DashedCirclePainter(color: ringColor.withValues(alpha: 0.72), strokeWidth: 1.7),
            )
          : null,
    );

    if (isStale) {
      circle = Stack(
        clipBehavior: Clip.none,
        children: [
          circle,
          Positioned(
            right: -1,
            top: -1,
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.amber,
                border: Border.all(color: AppTheme.bg, width: 1.2),
              ),
            ),
          ),
        ],
      );
    }

    return SizedBox(
      width: hitSize,
      height: hitSize,
      child: Center(child: circle),
    );
  }
}

class _DashedCirclePainter extends CustomPainter {
  final Color color;
  final double strokeWidth;

  const _DashedCirclePainter({required this.color, required this.strokeWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (math.min(size.width, size.height) - strokeWidth) * 0.5;
    if (radius <= 0) return;
    final rect = Rect.fromCircle(center: Offset(size.width * 0.5, size.height * 0.5), radius: radius);
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const segments = 10;
    const step = (math.pi * 2) / segments;
    for (var i = 0; i < segments; i++) {
      canvas.drawArc(rect, i * step, step * 0.58, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DashedCirclePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}

class _KnowledgeClusterHaloPainter extends CustomPainter {
  final List<_KgClusterHalo> halos;
  final Map<String, Offset> centers;
  final Map<String, double> radii;
  final int? focusedClusterId;

  const _KnowledgeClusterHaloPainter({
    required this.halos,
    required this.centers,
    required this.radii,
    this.focusedClusterId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final halo in halos) {
      if (halo.memberIds.isEmpty) continue;
      Offset sum = Offset.zero;
      var count = 0;
      for (final id in halo.memberIds) {
        final c = centers[id];
        if (c != null) {
          sum += c;
          count++;
        }
      }
      if (count == 0) continue;
      final centroid = sum / count.toDouble();
      double maxDist = 48.0;
      for (final id in halo.memberIds) {
        final c = centers[id];
        if (c != null) {
          maxDist = math.max(maxDist, (c - centroid).distance + (radii[id] ?? 12.0));
        }
      }
      final haloRadius = maxDist + 48.0;
      final isDimmed = focusedClusterId != null && focusedClusterId != halo.clusterId;
      final peakAlpha = isDimmed ? 0.03 : 0.11;
      final midAlpha = isDimmed ? 0.015 : 0.045;

      final rect = Rect.fromCircle(center: centroid, radius: haloRadius);
      canvas.drawCircle(
        centroid,
        haloRadius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              halo.color.withValues(alpha: peakAlpha),
              halo.color.withValues(alpha: midAlpha),
              halo.color.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.58, 1.0],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _KnowledgeClusterHaloPainter oldDelegate) =>
      !identical(oldDelegate.halos, halos) ||
      !identical(oldDelegate.centers, centers) ||
      oldDelegate.focusedClusterId != focusedClusterId;
}

void _drawKgArrowHead(Canvas canvas, Offset tip, Offset dir, Color color) {
  const len = 7.0;
  const halfH = 3.5;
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
  final List<_KgStraightEdge> edges;
  final String? focusedNodeId;
  final bool isHoverFocus;

  const _KnowledgeEdgePainter({
    required this.edges,
    this.focusedNodeId,
    this.isHoverFocus = false,
  });

  bool _isConnected(_KgStraightEdge e) =>
      focusedNodeId == null || e.fromId == focusedNodeId || e.toId == focusedNodeId;

  static void _drawStraightLine(Canvas canvas, Offset p1, Offset p2, bool dashed, Paint paint) {
    if (!dashed) {
      canvas.drawLine(p1, p2, paint);
      return;
    }
    final delta = p2 - p1;
    final total = delta.distance;
    if (total <= 0.5) return;
    final dir = delta / total;
    const dashLen = 6.0;
    const gapLen = 4.5;
    for (double d = 0.0; d < total; d += dashLen + gapLen) {
      final end = math.min(d + dashLen, total);
      if (end > d + 0.5) {
        canvas.drawLine(p1 + dir * d, p1 + dir * end, paint);
      }
    }
  }

  void _paintEdge(Canvas canvas, _KgStraightEdge item, {required bool dimmed, required bool emphasized}) {
    final style = _kgRelationStyle(item.relation);
    final dimAlpha = isHoverFocus ? 0.11 : 0.18;
    final alphaFactor = dimmed ? dimAlpha : 1.0;
    final strokeW = emphasized ? 2.0 : (dimmed ? 1.1 : 1.35);
    final lineAlpha = dimmed ? 1.0 : (emphasized ? 0.94 : 0.52);

    if (!dimmed && emphasized) {
      canvas.drawLine(
        item.p1,
        item.p2,
        Paint()
          ..color = style.color.withValues(alpha: 0.22)
          ..strokeWidth = 4.8
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    }

    _drawStraightLine(
      canvas,
      item.p1,
      item.p2,
      item.dashed,
      Paint()
        ..color = style.color.withValues(alpha: lineAlpha * alphaFactor)
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    _drawKgArrowHead(
      canvas,
      item.p2,
      item.arrowDir,
      style.pillColor.withValues(alpha: (emphasized ? 0.98 : 0.78) * alphaFactor),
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
  final List<_KgStraightEdge> edges;
  final String? focusedNodeId;
  final bool showAllLabels;

  const _KnowledgeEdgeLabelPainter({
    required this.edges,
    this.focusedNodeId,
    required this.showAllLabels,
  });

  bool _isConnected(_KgStraightEdge e) =>
      focusedNodeId == null || e.fromId == focusedNodeId || e.toId == focusedNodeId;

  void _paintLabel(Canvas canvas, Size size, _KgStraightEdge item, {required bool dimmed, required bool emphasized}) {
    final style = _kgRelationStyle(item.relation);
    final alphaFactor = dimmed ? 0.16 : 1.0;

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
