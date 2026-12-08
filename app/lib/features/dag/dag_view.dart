import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class DagView extends ConsumerStatefulWidget {
  const DagView({super.key});

  @override
  ConsumerState<DagView> createState() => _DagViewState();
}

class _DagViewState extends ConsumerState<DagView> {
  bool _graphMode = true;
  String? _selectedNodeId;
  final _workLogCtrl = TextEditingController();
  String _workLogKind = 'progress';

  @override
  void dispose() {
    _workLogCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const Center(child: Text('Select a project first.'));
    }
    final dagAsync = ref.watch(dagProvider);
    final roles = ref.watch(rolesProvider).asData?.value ?? [];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Row(
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Execution DAG', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  Text('Goals, tasks, dependency cycles & work logs', style: TextStyle(fontSize: 12, color: Colors.white60)),
                ],
              ),
              const Spacer(),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, icon: Icon(Icons.account_tree, size: 16), label: Text('Graph')),
                  ButtonSegment(value: false, icon: Icon(Icons.view_column, size: 16), label: Text('Kanban')),
                ],
                selected: {_graphMode},
                onSelectionChanged: (v) => setState(() => _graphMode = v.first),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () {
                  final data = dagAsync.asData?.value;
                  if (data != null && data.nodes.length >= 2) {
                    _showEdgeDialog(context, projectId, data.nodes);
                  }
                },
                icon: const Icon(Icons.timeline, size: 16),
                label: const Text('Add Edge'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _showNodeDialog(context, projectId, roles),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New Goal/Task'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: dagAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (data) {
              final selected = data.nodes.where((n) => n.id == _selectedNodeId).firstOrNull;
              return Row(
                children: [
                  Expanded(
                    child: data.nodes.isEmpty
                        ? const Center(child: Text('No goals or tasks yet. Create one to start your DAG.', style: TextStyle(color: Colors.white54)))
                        : (_graphMode
                            ? _DagGraphCanvas(
                                data: data,
                                selectedId: _selectedNodeId,
                                onSelect: (id) => setState(() => _selectedNodeId = id),
                              )
                            : _DagKanbanBoard(
                                nodes: data.nodes,
                                selectedId: _selectedNodeId,
                                onSelect: (id) => setState(() => _selectedNodeId = id),
                              )),
                  ),
                  if (selected != null) ...[
                    const VerticalDivider(width: 1),
                    SizedBox(
                      width: 370,
                      child: _DagDetailDrawer(
                        projectId: projectId,
                        node: selected,
                        edges: data.edges,
                        allNodes: data.nodes,
                        roles: roles,
                        workLogCtrl: _workLogCtrl,
                        workLogKind: _workLogKind,
                        onWorkLogKindChanged: (v) => setState(() => _workLogKind = v),
                        onClose: () => setState(() => _selectedNodeId = null),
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

  Future<void> _showNodeDialog(BuildContext context, String projectId, List<Role> roles, {DAGNode? existing}) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    String kind = existing?.kind ?? 'task';
    String owner = existing?.ownerRoleSlug ?? (roles.firstOrNull?.slug ?? 'human');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'New Goal / Task' : 'Edit Node'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: 'Kind'),
                  items: const [
                    DropdownMenuItem(value: 'goal', child: Text('Goal')),
                    DropdownMenuItem(value: 'task', child: Text('Task')),
                  ],
                  onChanged: (v) => setS(() => kind = v ?? 'task'),
                ),
                const SizedBox(height: 10),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
                const SizedBox(height: 10),
                TextField(controller: descCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Description (@role supported)')),
                const SizedBox(height: 10),
                if (roles.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: roles.any((r) => r.slug == owner) ? owner : roles.first.slug,
                    decoration: const InputDecoration(labelText: 'Owner Role'),
                    items: [for (final r in roles) DropdownMenuItem(value: r.slug, child: Text('@${r.slug}'))],
                    onChanged: (v) => setS(() => owner = v ?? owner),
                  ),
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
    if (ok == true && titleCtrl.text.trim().isNotEmpty) {
      await ref.read(apiClientProvider).upsertDAGNode(
            projectId,
            nodeId: existing?.id,
            kind: kind,
            title: titleCtrl.text.trim(),
            description: descCtrl.text.trim(),
            ownerRole: owner,
          );
      invalidateProjectData(ref);
    }
  }

  Future<void> _showEdgeDialog(BuildContext context, String projectId, List<DAGNode> nodes) async {
    String fromId = nodes.first.id;
    String toId = nodes.length > 1 ? nodes[1].id : nodes.first.id;
    String rel = 'depends_on';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Add DAG Edge'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: fromId,
                  decoration: const InputDecoration(labelText: 'From Node'),
                  items: [for (final n in nodes) DropdownMenuItem(value: n.id, child: Text('[${n.kind}] ${n.title}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setS(() => fromId = v ?? fromId),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: rel,
                  decoration: const InputDecoration(labelText: 'Relation'),
                  items: const [
                    DropdownMenuItem(value: 'depends_on', child: Text('depends_on (From waits for To)')),
                    DropdownMenuItem(value: 'parent_of', child: Text('parent_of (From contains To)')),
                  ],
                  onChanged: (v) => setS(() => rel = v ?? 'depends_on'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: toId,
                  decoration: const InputDecoration(labelText: 'To Node'),
                  items: [for (final n in nodes) DropdownMenuItem(value: n.id, child: Text('[${n.kind}] ${n.title}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setS(() => toId = v ?? toId),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add Edge')),
          ],
        ),
      ),
    );
    if (ok == true) {
      try {
        await ref.read(apiClientProvider).addDAGEdge(projectId, fromId, toId, rel);
        invalidateProjectData(ref);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
        }
      }
    }
  }
}

class _DagGraphCanvas extends StatelessWidget {
  final DAGData data;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _DagGraphCanvas({required this.data, required this.selectedId, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final positions = _computeLayers(data.nodes, data.edges);
    double maxX = 900, maxY = 600;
    for (final p in positions.values) {
      maxX = math.max(maxX, p.dx + 280);
      maxY = math.max(maxY, p.dy + 160);
    }

    return InteractiveViewer(
      constrained: false,
      boundaryMargin: const EdgeInsets.all(200),
      minScale: 0.4,
      maxScale: 2.0,
      child: SizedBox(
        width: maxX,
        height: maxY,
        child: Stack(
          children: [
            CustomPaint(
              size: Size(maxX, maxY),
              painter: _DagEdgePainter(edges: data.edges, positions: positions),
            ),
            for (final n in data.nodes)
              Positioned(
                left: positions[n.id]?.dx ?? 40,
                top: positions[n.id]?.dy ?? 40,
                child: GestureDetector(
                  onTap: () => onSelect(n.id),
                  child: _AnimatedDashedBorder(
                    active: n.status == 'in_progress',
                    color: n.id == selectedId ? AppTheme.accent : AppTheme.dagStatusColor(n.status),
                    selected: n.id == selectedId,
                    borderRadius: 10,
                    child: Container(
                      width: 220,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: n.status == 'in_progress'
                            ? AppTheme.dagStatusColor('in_progress').withValues(alpha: 0.08)
                            : AppTheme.card,
                        borderRadius: BorderRadius.circular(10),
                        border: n.status == 'in_progress'
                            ? null
                            : Border.all(
                                color: n.id == selectedId ? AppTheme.accent : AppTheme.dagStatusColor(n.status).withValues(alpha: 0.7),
                                width: n.id == selectedId ? 2.5 : 1.3,
                              ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              StatusBadge(label: n.kind.toUpperCase(), color: n.kind == 'goal' ? AppTheme.accent : const Color(0xFF94A3B8)),
                              const Spacer(),
                              StatusBadge(label: n.status, color: AppTheme.dagStatusColor(n.status)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(n.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          const SizedBox(height: 6),
                          Text(
                            '@${n.ownerRoleSlug.isEmpty ? "unassigned" : n.ownerRoleSlug}',
                            style: const TextStyle(fontSize: 11, color: Colors.white54),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Map<String, Offset> _computeLayers(List<DAGNode> nodes, List<DAGEdge> edges) {
    final depth = <String, int>{for (final n in nodes) n.id: 0};
    for (var i = 0; i < nodes.length; i++) {
      for (final e in edges) {
        if (e.relation == 'depends_on') {
          final next = (depth[e.toNodeId] ?? 0) + 1;
          if (next > (depth[e.fromNodeId] ?? 0)) depth[e.fromNodeId] = next;
        } else {
          final next = (depth[e.fromNodeId] ?? 0) + 1;
          if (next > (depth[e.toNodeId] ?? 0)) depth[e.toNodeId] = next;
        }
      }
    }
    final byLayer = <int, List<DAGNode>>{};
    for (final n in nodes) {
      byLayer.putIfAbsent(depth[n.id] ?? 0, () => []).add(n);
    }
    final result = <String, Offset>{};
    final layers = byLayer.keys.toList()..sort();
    for (final l in layers) {
      final row = byLayer[l]!;
      for (var i = 0; i < row.length; i++) {
        result[row[i].id] = Offset(40.0 + l * 280.0, 40.0 + i * 135.0);
      }
    }
    return result;
  }
}

class _DagEdgePainter extends CustomPainter {
  final List<DAGEdge> edges;
  final Map<String, Offset> positions;
  _DagEdgePainter({required this.edges, required this.positions});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white30
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;

    for (final e in edges) {
      final a = positions[e.fromNodeId];
      final b = positions[e.toNodeId];
      if (a == null || b == null) continue;
      final p1 = a + const Offset(110, 52);
      final p2 = b + const Offset(110, 52);
      canvas.drawLine(p1, p2, paint);
      final angle = math.atan2(p2.dy - p1.dy, p2.dx - p1.dx);
      final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
      final arrow1 = mid - Offset(math.cos(angle - 0.5) * 10, math.sin(angle - 0.5) * 10);
      final arrow2 = mid - Offset(math.cos(angle + 0.5) * 10, math.sin(angle + 0.5) * 10);
      canvas.drawLine(mid, arrow1, paint);
      canvas.drawLine(mid, arrow2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DagEdgePainter oldDelegate) => true;
}

class _DagKanbanBoard extends StatelessWidget {
  final List<DAGNode> nodes;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _DagKanbanBoard({required this.nodes, required this.selectedId, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    const columns = ['todo', 'ready', 'in_progress', 'blocked', 'done'];
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(16),
      children: [
        for (final col in columns)
          Container(
            width: 260,
            margin: const EdgeInsets.only(right: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusBadge(label: col.toUpperCase(), color: AppTheme.dagStatusColor(col)),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView(
                    children: [
                      for (final n in nodes.where((x) => x.status == col))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _AnimatedDashedBorder(
                            active: n.status == 'in_progress',
                            color: n.id == selectedId ? AppTheme.accent : AppTheme.dagStatusColor(n.status),
                            selected: n.id == selectedId,
                            borderRadius: 12,
                            child: Card(
                              color: n.id == selectedId ? AppTheme.accent.withValues(alpha: 0.2) : AppTheme.card,
                              margin: EdgeInsets.zero,
                              shape: n.status == 'in_progress'
                                  ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide.none)
                                  : null,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => onSelect(n.id),
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(n.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                      const SizedBox(height: 4),
                                      Text('${n.kind} · @${n.ownerRoleSlug.isEmpty ? "none" : n.ownerRoleSlug}',
                                          style: const TextStyle(fontSize: 11, color: Colors.white54)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DagDetailDrawer extends ConsumerWidget {
  final String projectId;
  final DAGNode node;
  final List<DAGEdge> edges;
  final List<DAGNode> allNodes;
  final List<Role> roles;
  final TextEditingController workLogCtrl;
  final String workLogKind;
  final ValueChanged<String> onWorkLogKindChanged;
  final VoidCallback onClose;
  final VoidCallback onChanged;

  const _DagDetailDrawer({
    required this.projectId,
    required this.node,
    required this.edges,
    required this.allNodes,
    required this.roles,
    required this.workLogCtrl,
    required this.workLogKind,
    required this.onWorkLogKindChanged,
    required this.onClose,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final relatedEdges = edges.where((e) => e.fromNodeId == node.id || e.toNodeId == node.id).toList();
    String titleOf(String id) => allNodes.where((n) => n.id == id).firstOrNull?.title ?? id;

    return Container(
      color: AppTheme.surface,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusBadge(label: node.kind.toUpperCase(), color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(node.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              IconButton(onPressed: onClose, icon: const Icon(Icons.close, size: 18)),
            ],
          ),
          const SizedBox(height: 8),
          if (node.description.isNotEmpty) Text(node.description, style: const TextStyle(fontSize: 13, color: Colors.white70)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: node.status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: const [
              DropdownMenuItem(value: 'todo', child: Text('todo')),
              DropdownMenuItem(value: 'ready', child: Text('ready')),
              DropdownMenuItem(value: 'in_progress', child: Text('in_progress')),
              DropdownMenuItem(value: 'blocked', child: Text('blocked')),
              DropdownMenuItem(value: 'done', child: Text('done')),
              DropdownMenuItem(value: 'cancelled', child: Text('cancelled')),
            ],
            onChanged: (v) async {
              if (v == null || v == node.status) return;
              await ref.read(apiClientProvider).upsertDAGNode(
                    projectId,
                    nodeId: node.id,
                    kind: node.kind,
                    title: node.title,
                    description: node.description,
                    status: v,
                  );
              onChanged();
            },
          ),
          const SizedBox(height: 12),
          if (relatedEdges.isNotEmpty) ...[
            const Text('Edges', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Colors.white60)),
            const SizedBox(height: 4),
            for (final e in relatedEdges)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      e.fromNodeId == node.id ? '-> ${e.relation}: ${titleOf(e.toNodeId)}' : '<- ${e.relation}: ${titleOf(e.fromNodeId)}',
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 15),
                    onPressed: () async {
                      await ref.read(apiClientProvider).removeDAGEdge(projectId, e.id);
                      onChanged();
                    },
                  ),
                ],
              ),
            const Divider(height: 16),
          ],
          const Text('Work Logs', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<WorkLog>>(
              future: ref.read(apiClientProvider).listWorkLogs(projectId, node.id),
              builder: (context, snap) {
                final logs = snap.data ?? [];
                if (logs.isEmpty) {
                  return const Text('No work logs yet.', style: TextStyle(fontSize: 12, color: Colors.white38));
                }
                return ListView.separated(
                  itemCount: logs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final l = logs[idx];
                    return Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(8)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${l.kind} · @${l.roleSlug.isEmpty ? "human" : l.roleSlug}', style: const TextStyle(fontSize: 11, color: Colors.white54)),
                          const SizedBox(height: 4),
                          Text(l.content, style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              DropdownButton<String>(
                value: workLogKind,
                items: const [
                  DropdownMenuItem(value: 'progress', child: Text('progress')),
                  DropdownMenuItem(value: 'handoff', child: Text('handoff')),
                  DropdownMenuItem(value: 'blocker', child: Text('blocker')),
                  DropdownMenuItem(value: 'decision', child: Text('decision')),
                ],
                onChanged: (v) => onWorkLogKindChanged(v ?? 'progress'),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(controller: workLogCtrl, decoration: const InputDecoration(hintText: 'Add work log...')),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                onPressed: () async {
                  if (workLogCtrl.text.trim().isEmpty) return;
                  await ref.read(apiClientProvider).addWorkLog(projectId, node.id, workLogKind, workLogCtrl.text.trim());
                  workLogCtrl.clear();
                  onChanged();
                },
                icon: const Icon(Icons.send, size: 16),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AnimatedDashedBorder extends StatefulWidget {
  final bool active;
  final Color color;
  final bool selected;
  final double borderRadius;
  final Widget child;

  const _AnimatedDashedBorder({
    required this.active,
    required this.color,
    required this.selected,
    required this.borderRadius,
    required this.child,
  });

  @override
  State<_AnimatedDashedBorder> createState() => _AnimatedDashedBorderState();
}

class _AnimatedDashedBorderState extends State<_AnimatedDashedBorder> with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedDashedBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat();
    } else if (!widget.active && _controller != null) {
      _controller!.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || _controller == null) {
      return widget.child;
    }
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        boxShadow: [
          BoxShadow(
            color: widget.color.withValues(alpha: widget.selected ? 0.28 : 0.14),
            blurRadius: widget.selected ? 12 : 8,
            spreadRadius: 1,
          ),
        ],
      ),
      child: CustomPaint(
        foregroundPainter: _DashedRRectPainter(
          animation: _controller!,
          color: widget.color,
          strokeWidth: widget.selected ? 2.6 : 2.1,
          borderRadius: widget.borderRadius,
        ),
        child: widget.child,
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  final Animation<double> animation;
  final Color color;
  final double strokeWidth;
  final double borderRadius;

  _DashedRRectPainter({
    required this.animation,
    required this.color,
    required this.strokeWidth,
    required this.borderRadius,
  }) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    const dashLen = 8.0;
    const gapLen = 5.0;
    const period = dashLen + gapLen;

    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final shift = animation.value * period;
    for (final metric in path.computeMetrics()) {
      final total = metric.length;
      double dist = -period + shift;
      while (dist < total) {
        final start = math.max(0.0, dist);
        final end = math.min(total, dist + dashLen);
        if (end > start) {
          canvas.drawPath(metric.extractPath(start, end), paint);
        }
        dist += period;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth || oldDelegate.borderRadius != borderRadius;
}
