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
  final Map<String, bool> _collapsedOverrides = <String, bool>{};
  final _workLogCtrl = TextEditingController();
  String _workLogKind = 'progress';

  bool _isGoalCollapsed(DAGNode goal) {
    return _collapsedOverrides[goal.id] ?? (goal.status == 'done' || goal.status == 'cancelled');
  }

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
    final allNodes = dagAsync.asData?.value.nodes ?? const <DAGNode>[];
    final taskNodes = allNodes.where((n) => n.kind != 'goal');
    final inProgressCount = taskNodes.where((n) => n.status == 'in_progress').length;
    final readyCount = taskNodes.where((n) => n.status == 'ready').length;
    final blockedCount = taskNodes.where((n) => n.status == 'blocked').length;
    final doneCount = taskNodes.where((n) => n.status == 'done').length;

    return Column(
      children: [
        ViewHeader(
          icon: Icons.account_tree,
          iconColor: AppTheme.accent,
          title: 'Execution DAG',
          subtitle: 'Goals, tasks, dependency cycles & work logs',
          metrics: [
            MetricPill(
              label: 'active',
              value: '$inProgressCount',
              color: AppTheme.amber,
              pulse: inProgressCount > 0,
            ),
            MetricPill(label: 'ready', value: '$readyCount', color: const Color(0xFF38BDF8)),
            if (blockedCount > 0)
              MetricPill(label: 'blocked', value: '$blockedCount', color: AppTheme.rose),
            MetricPill(label: 'done', value: '$doneCount', color: AppTheme.emerald),
          ],
          actions: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, icon: Icon(Icons.account_tree, size: 15), label: Text('Graph')),
                ButtonSegment(value: false, icon: Icon(Icons.view_column, size: 15), label: Text('Kanban')),
              ],
              selected: {_graphMode},
              onSelectionChanged: (v) => setState(() => _graphMode = v.first),
            ),
            if (_graphMode && allNodes.any((n) => n.kind == 'goal'))
              Builder(builder: (context) {
                final goals = allNodes.where((n) => n.kind == 'goal').toList();
                final anyCollapsed = goals.any(_isGoalCollapsed);
                return OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      for (final g in goals) {
                        _collapsedOverrides[g.id] = anyCollapsed ? false : (g.status == 'done' || g.status == 'cancelled');
                      }
                    });
                  },
                  icon: Icon(anyCollapsed ? Icons.unfold_more : Icons.unfold_less, size: 15),
                  label: Text(anyCollapsed ? 'Expand All' : 'Collapse Done'),
                );
              }),
            OutlinedButton.icon(
              onPressed: () {
                final data = dagAsync.asData?.value;
                if (data != null && data.nodes.length >= 2) {
                  _showEdgeDialog(context, projectId, data.nodes);
                }
              },
              icon: const Icon(Icons.timeline, size: 15),
              label: const Text('Add Edge'),
            ),
            FilledButton.icon(
              onPressed: () => _showNodeDialog(context, projectId, roles),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('New Goal/Task'),
            ),
          ],
        ),
        Expanded(
          child: dagAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (data) {
              final selected = data.nodes.where((n) => n.id == _selectedNodeId).firstOrNull;
              final lanes = _partitionGoalLanes(data);
              final taskGoalTitles = <String, String>{
                for (final lane in lanes)
                  if (lane.goal != null)
                    for (final t in lane.tasks) t.id: lane.goal!.title,
              };
              return Row(
                children: [
                  Expanded(
                    child: data.nodes.isEmpty
                        ? const Center(child: Text('No goals or tasks yet. Create one to start your DAG.', style: TextStyle(color: Colors.white54)))
                        : (_graphMode
                            ? _DagSwimlanesView(
                                lanes: lanes,
                                selectedId: _selectedNodeId,
                                isGoalCollapsed: _isGoalCollapsed,
                                onToggleGoal: (goal) {
                                  setState(() {
                                    _collapsedOverrides[goal.id] = !_isGoalCollapsed(goal);
                                  });
                                },
                                onSelect: (id) => setState(() => _selectedNodeId = id),
                              )
                            : _DagKanbanBoard(
                                nodes: data.nodes,
                                taskGoalTitles: taskGoalTitles,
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

class _GoalLane {
  final DAGNode? goal;
  final List<DAGNode> tasks;
  final List<DAGEdge> internalEdges;

  _GoalLane({
    required this.goal,
    required this.tasks,
    required this.internalEdges,
  });
}

List<_GoalLane> _partitionGoalLanes(DAGData data) {
  final nodeById = {for (final n in data.nodes) n.id: n};
  final goals = data.nodes.where((n) => n.kind == 'goal').toList();

  bool isCompleted(DAGNode g) => g.status == 'done' || g.status == 'cancelled';
  goals.sort((a, b) {
    final ac = isCompleted(a) ? 1 : 0;
    final bc = isCompleted(b) ? 1 : 0;
    if (ac != bc) return ac.compareTo(bc);
    return b.priority.compareTo(a.priority);
  });

  final parentChildren = <String, List<String>>{};
  final undirectedDeps = <String, List<String>>{};
  for (final e in data.edges) {
    if (e.relation == 'parent_of') {
      parentChildren.putIfAbsent(e.fromNodeId, () => []).add(e.toNodeId);
    } else if (e.relation == 'depends_on') {
      final fromNode = nodeById[e.fromNodeId];
      final toNode = nodeById[e.toNodeId];
      if (fromNode != null && toNode != null && fromNode.kind != 'goal' && toNode.kind != 'goal') {
        undirectedDeps.putIfAbsent(e.fromNodeId, () => []).add(e.toNodeId);
        undirectedDeps.putIfAbsent(e.toNodeId, () => []).add(e.fromNodeId);
      }
    }
  }

  final assignedTaskIds = <String>{};
  final lanes = <_GoalLane>[];

  for (final g in goals) {
    final laneTaskIds = <String>{};
    final queue = <String>[...(parentChildren[g.id] ?? const [])];
    while (queue.isNotEmpty) {
      final id = queue.removeAt(0);
      final n = nodeById[id];
      if (n == null || n.kind == 'goal' || assignedTaskIds.contains(id) || laneTaskIds.contains(id)) {
        continue;
      }
      laneTaskIds.add(id);
      queue.addAll(parentChildren[id] ?? const []);
    }

    // Also include tasks connected transitively via depends_on within this goal's graph
    final depQueue = <String>[...laneTaskIds];
    while (depQueue.isNotEmpty) {
      final id = depQueue.removeAt(0);
      for (final nbr in (undirectedDeps[id] ?? const [])) {
        if (!assignedTaskIds.contains(nbr) && !laneTaskIds.contains(nbr)) {
          laneTaskIds.add(nbr);
          depQueue.add(nbr);
        }
      }
    }

    assignedTaskIds.addAll(laneTaskIds);
    final tasks = data.nodes.where((n) => laneTaskIds.contains(n.id)).toList();
    final internalEdges = data.edges
        .where((e) => laneTaskIds.contains(e.fromNodeId) && laneTaskIds.contains(e.toNodeId))
        .toList();
    lanes.add(_GoalLane(goal: g, tasks: tasks, internalEdges: internalEdges));
  }

  final orphanTasks = data.nodes.where((n) => n.kind != 'goal' && !assignedTaskIds.contains(n.id)).toList();
  if (orphanTasks.isNotEmpty) {
    final orphanIds = {for (final t in orphanTasks) t.id};
    final orphanEdges = data.edges
        .where((e) => orphanIds.contains(e.fromNodeId) && orphanIds.contains(e.toNodeId))
        .toList();
    lanes.add(_GoalLane(goal: null, tasks: orphanTasks, internalEdges: orphanEdges));
  }

  return lanes;
}

class _DagSwimlanesView extends StatelessWidget {
  final List<_GoalLane> lanes;
  final String? selectedId;
  final bool Function(DAGNode goal) isGoalCollapsed;
  final ValueChanged<DAGNode> onToggleGoal;
  final ValueChanged<String> onSelect;

  const _DagSwimlanesView({
    required this.lanes,
    required this.selectedId,
    required this.isGoalCollapsed,
    required this.onToggleGoal,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: lanes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 16),
      itemBuilder: (context, idx) {
        final lane = lanes[idx];
        final goal = lane.goal;
        final collapsed = goal != null && isGoalCollapsed(goal);
        final doneCount = lane.tasks.where((t) => t.status == 'done').length;
        final totalCount = lane.tasks.length;
        final isGoalSelected = goal != null && goal.id == selectedId;
        final isGoalInProgress = goal != null && goal.status == 'in_progress';

        Color borderColor = AppTheme.border;
        if (isGoalSelected) {
          borderColor = AppTheme.accent;
        } else if (goal != null) {
          borderColor = AppTheme.dagStatusColor(goal.status).withValues(alpha: goal.status == 'done' ? 0.45 : 0.65);
        }

        final laneCard = Container(
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: isGoalInProgress
                ? null
                : Border.all(
                    color: borderColor,
                    width: isGoalSelected ? 2.2 : 1.2,
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Goal / Standalone header bar
              InkWell(
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(12),
                  bottom: collapsed ? const Radius.circular(12) : Radius.zero,
                ),
                onTap: goal != null ? () => onSelect(goal.id) : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: goal == null
                        ? AppTheme.card.withValues(alpha: 0.45)
                        : (goal.status == 'done'
                            ? const Color(0xFF10B981).withValues(alpha: 0.08)
                            : AppTheme.card.withValues(alpha: 0.75)),
                    borderRadius: BorderRadius.vertical(
                      top: const Radius.circular(12),
                      bottom: collapsed ? const Radius.circular(12) : Radius.zero,
                    ),
                  ),
                  child: Row(
                    children: [
                      if (goal != null)
                        IconButton(
                          tooltip: collapsed ? 'Expand goal' : 'Collapse goal',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          icon: Icon(collapsed ? Icons.chevron_right : Icons.expand_more, size: 20),
                          onPressed: () => onToggleGoal(goal),
                        )
                      else
                        const Padding(
                          padding: EdgeInsets.only(right: 8),
                          child: Icon(Icons.layers_outlined, size: 18, color: Colors.white60),
                        ),
                      if (goal != null) ...[
                        const SizedBox(width: 4),
                        const StatusBadge(label: 'GOAL', color: AppTheme.accent),
                        const SizedBox(width: 8),
                        StatusBadge(label: goal.status, color: AppTheme.dagStatusColor(goal.status)),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text(
                          goal?.title ?? 'Standalone Tasks',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: goal?.status == 'done' ? Colors.white70 : Colors.white,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (goal != null && goal.ownerRoleSlug.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text('@${goal.ownerRoleSlug}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                      ],
                      if (totalCount > 0) ...[
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 72,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: doneCount / totalCount,
                              minHeight: 6,
                              backgroundColor: AppTheme.border,
                              color: const Color(0xFF10B981),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$doneCount/$totalCount done',
                          style: const TextStyle(fontSize: 11, color: Colors.white60, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (!collapsed) ...[
                const Divider(height: 1),
                if (lane.tasks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                      'No tasks linked to this goal yet. Use "Add Edge" (parent_of) to attach tasks.',
                      style: TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                  )
                else
                  _LaneGraphCanvas(
                    tasks: lane.tasks,
                    edges: lane.internalEdges,
                    selectedId: selectedId,
                    onSelect: onSelect,
                  ),
              ],
            ],
          ),
        );

        return _AnimatedDashedBorder(
          active: isGoalInProgress,
          color: isGoalSelected ? AppTheme.accent : AppTheme.dagStatusColor('in_progress'),
          selected: isGoalSelected,
          borderRadius: 12,
          child: laneCard,
        );
      },
    );
  }
}

class _LaneGraphCanvas extends StatefulWidget {
  final List<DAGNode> tasks;
  final List<DAGEdge> edges;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _LaneGraphCanvas({
    required this.tasks,
    required this.edges,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  State<_LaneGraphCanvas> createState() => _LaneGraphCanvasState();
}

class _LaneGraphCanvasState extends State<_LaneGraphCanvas> with SingleTickerProviderStateMixin {
  static const double _cardW = 228.0;
  static const double _cardH = 98.0;
  static const double _colGap = 72.0;
  static const double _colStep = _cardW + _colGap;
  static const double _rowGap = 44.0;
  static const double _rowStep = _cardH + _rowGap;
  static const double _padLeft = 28.0;
  static const double _padRight = 28.0;
  static const double _padTop = 36.0;
  static const double _padBottom = 36.0;

  AnimationController? _dotCtrl;

  bool _hasActiveDependencyEdges() {
    final nodeById = {for (final t in widget.tasks) t.id: t};
    for (final e in widget.edges) {
      final endId = e.relation == 'depends_on' ? e.fromNodeId : e.toNodeId;
      if (nodeById[endId]?.status == 'in_progress') {
        return true;
      }
    }
    return false;
  }

  void _syncDotAnimation() {
    final active = _hasActiveDependencyEdges();
    if (active && _dotCtrl == null) {
      _dotCtrl = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      )..repeat();
    } else if (!active && _dotCtrl != null) {
      _dotCtrl!.dispose();
      _dotCtrl = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _syncDotAnimation();
  }

  @override
  void didUpdateWidget(covariant _LaneGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDotAnimation();
  }

  @override
  void dispose() {
    _dotCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = _computeLayers(widget.tasks, widget.edges);
    final positions = layout.positions;
    final width = math.max(
      580.0,
      _padLeft + layout.cols * _cardW + math.max(0, layout.cols - 1) * _colGap + _padRight,
    );
    final height = math.max(
      170.0,
      _padTop + layout.rows * _cardH + math.max(0, layout.rows - 1) * _rowGap + _padBottom,
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: width,
        height: height,
        child: DotGridBackground(
          dotColor: Colors.white.withValues(alpha: 0.04),
          child: Stack(
            children: [
              CustomPaint(
                size: Size(width, height),
                painter: _LaneEdgePainter(
                  tasks: widget.tasks,
                  edges: widget.edges,
                  positions: positions,
                  gridCoords: layout.gridCoords,
                  rows: layout.rows,
                  cardW: _cardW,
                  cardH: _cardH,
                  colGap: _colGap,
                  rowGap: _rowGap,
                  padTop: _padTop,
                  padBottom: _padBottom,
                  dotAnimation: _dotCtrl,
                ),
              ),
              for (final n in widget.tasks)
                Positioned(
                  left: positions[n.id]?.dx ?? _padLeft,
                  top: positions[n.id]?.dy ?? _padTop,
                  child: GestureDetector(
                    onTap: () => widget.onSelect(n.id),
                    child: _AnimatedDashedBorder(
                      active: n.status == 'in_progress',
                      color: n.id == widget.selectedId ? AppTheme.accent : AppTheme.dagStatusColor(n.status),
                      selected: n.id == widget.selectedId,
                      borderRadius: 12,
                      child: Container(
                        width: _cardW,
                        height: _cardH,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: n.status == 'in_progress'
                                ? [
                                    AppTheme.amber.withValues(alpha: 0.13),
                                    AppTheme.surfaceElevated,
                                  ]
                                : const [
                                    Color(0xFF161F33),
                                    AppTheme.surfaceElevated,
                                  ],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: n.status == 'in_progress'
                              ? null
                              : Border.all(
                                  color: n.id == widget.selectedId
                                      ? AppTheme.accent
                                      : AppTheme.dagStatusColor(n.status).withValues(alpha: 0.65),
                                  width: n.id == widget.selectedId ? 2.4 : 1.2,
                                ),
                          boxShadow: [
                            if (n.id == widget.selectedId)
                              BoxShadow(
                                color: AppTheme.accent.withValues(alpha: 0.25),
                                blurRadius: 16,
                              ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 4,
                              decoration: BoxDecoration(
                                color: AppTheme.dagStatusColor(n.status),
                                borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        StatusBadge(label: n.kind.toUpperCase(), color: const Color(0xFF94A3B8)),
                                        const Spacer(),
                                        StatusBadge(label: n.status, color: AppTheme.dagStatusColor(n.status)),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Expanded(
                                      child: Text(
                                        n.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, height: 1.22),
                                      ),
                                    ),
                                    Row(
                                      children: [
                                        if (n.ownerRoleSlug.isNotEmpty) ...[
                                          RoleAvatar(slug: n.ownerRoleSlug, size: 16),
                                          const SizedBox(width: 5),
                                        ],
                                        Text(
                                          '@${n.ownerRoleSlug.isEmpty ? "unassigned" : n.ownerRoleSlug}',
                                          style: const TextStyle(fontSize: 11, color: Colors.white60),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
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
      ),
    );
  }

  ({
    Map<String, Offset> positions,
    Map<String, ({int col, int row})> gridCoords,
    int cols,
    int rows,
  }) _computeLayers(List<DAGNode> nodes, List<DAGEdge> edges) {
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
    final gridCoords = <String, ({int col, int row})>{};
    final layers = byLayer.keys.toList()..sort();
    int maxRow = 1;
    for (final l in layers) {
      final row = byLayer[l]!;
      maxRow = math.max(maxRow, row.length);
      for (var i = 0; i < row.length; i++) {
        result[row[i].id] = Offset(_padLeft + l * _colStep, _padTop + i * _rowStep);
        gridCoords[row[i].id] = (col: l, row: i);
      }
    }
    final maxCol = layers.isEmpty ? 1 : (layers.last + 1);
    return (positions: result, gridCoords: gridCoords, cols: maxCol, rows: maxRow);
  }
}

class _LaneEdgePainter extends CustomPainter {
  final List<DAGNode> tasks;
  final List<DAGEdge> edges;
  final Map<String, Offset> positions;
  final Map<String, ({int col, int row})> gridCoords;
  final int rows;
  final double cardW;
  final double cardH;
  final double colGap;
  final double rowGap;
  final double padTop;
  final double padBottom;
  final Animation<double>? dotAnimation;

  _LaneEdgePainter({
    required this.tasks,
    required this.edges,
    required this.positions,
    required this.gridCoords,
    required this.rows,
    required this.cardW,
    required this.cardH,
    required this.colGap,
    required this.rowGap,
    required this.padTop,
    required this.padBottom,
    this.dotAnimation,
  }) : super(repaint: dotAnimation);

  double _slotOffset(int slot, double step, double maxAbs) {
    if (slot == 0) return 0.0;
    final mag = ((slot + 1) ~/ 2) * step;
    final signed = slot.isOdd ? mag : -mag;
    return signed.clamp(-maxAbs, maxAbs);
  }

  double _distributePortY(double cardTop, int index, int total) {
    if (total <= 1) return cardTop + cardH * 0.5;
    const margin = 20.0;
    final usable = cardH - margin * 2;
    return cardTop + margin + (usable * index) / (total - 1);
  }

  Path _buildRoundedPolylinePath(List<Offset> points, {double radius = 12.0}) {
    final path = Path();
    if (points.isEmpty) return path;
    if (points.length == 1) {
      path.moveTo(points.first.dx, points.first.dy);
      return path;
    }

    // Deduplicate consecutive near-identical points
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
      // Skip collinear points
      if ((u1.dx + u2.dx).abs() < 0.01 && (u1.dy + u2.dy).abs() < 0.01) {
        continue;
      }

      final r = math.min(radius, math.min(d1, d2) * 0.45);
      final pIn = curr + u1 * r;
      final pOut = curr + u2 * r;
      path.lineTo(pIn.dx, pIn.dy);
      path.quadraticBezierTo(curr.dx, curr.dy, pOut.dx, pOut.dy);
    }
    path.lineTo(clean.last.dx, clean.last.dy);
    return path;
  }

  void _drawArrowHead(Canvas canvas, Offset tip, Color color) {
    const len = 8.0;
    const halfH = 4.2;
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - len, tip.dy - halfH)
      ..lineTo(tip.dx - len, tip.dy + halfH)
      ..close();
    canvas.drawPath(
      arrow,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
  }

  void _drawFlowingDots(Canvas canvas, Path path) {
    const dotSpacing = 11.0;
    final shift = (dotAnimation?.value ?? 0.0) * dotSpacing;
    final glowPaint = Paint()
      ..color = AppTheme.amber.withValues(alpha: 0.28)
      ..style = PaintingStyle.fill;
    final corePaint = Paint()
      ..color = const Color(0xFFFBBF24)
      ..style = PaintingStyle.fill;

    for (final metric in path.computeMetrics()) {
      final total = metric.length;
      for (double d = shift; d <= total - 4.0; d += dotSpacing) {
        final tan = metric.getTangentForOffset(d);
        if (tan == null) continue;
        canvas.drawCircle(tan.position, 4.4, glowPaint);
        canvas.drawCircle(tan.position, 2.2, corePaint);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final nodeById = {for (final t in tasks) t.id: t};
    final cardRects = [
      for (final pos in positions.values) Rect.fromLTWH(pos.dx, pos.dy, cardW, cardH).inflate(8.0),
    ];

    bool horizontalClear(double x1, double x2, double y) {
      final minX = math.min(x1, x2) + 2.0;
      final maxX = math.max(x1, x2) - 2.0;
      for (final rect in cardRects) {
        if (rect.left < maxX && rect.right > minX && y >= rect.top && y <= rect.bottom) {
          return false;
        }
      }
      return true;
    }

    // Build candidate corridors in top/inter-row/bottom whitespace
    final corridors = <double>[
      padTop * 0.5,
      for (var r = 0; r < rows - 1; r++) padTop + r * (cardH + rowGap) + cardH + rowGap * 0.5,
      padTop + math.max(0, rows - 1) * (cardH + rowGap) + cardH + padBottom * 0.5,
    ];

    // Collect valid directed edges
    final directed = <({
      DAGEdge edge,
      String startId,
      String endId,
      Offset startPos,
      Offset endPos,
      int startCol,
      int endCol,
      bool isActiveDep,
    })>[];
    for (final e in edges) {
      final startId = e.relation == 'depends_on' ? e.toNodeId : e.fromNodeId;
      final endId = e.relation == 'depends_on' ? e.fromNodeId : e.toNodeId;
      final startPos = positions[startId];
      final endPos = positions[endId];
      final startCoord = gridCoords[startId];
      final endCoord = gridCoords[endId];
      if (startPos == null || endPos == null || startCoord == null || endCoord == null) continue;
      directed.add((
        edge: e,
        startId: startId,
        endId: endId,
        startPos: startPos,
        endPos: endPos,
        startCol: startCoord.col,
        endCol: endCoord.col,
        isActiveDep: nodeById[endId]?.status == 'in_progress',
      ));
    }

    // Distribute outgoing and incoming port Y positions cleanly
    final outGroups = <String, List<int>>{};
    final inGroups = <String, List<int>>{};
    for (var i = 0; i < directed.length; i++) {
      outGroups.putIfAbsent(directed[i].startId, () => []).add(i);
      inGroups.putIfAbsent(directed[i].endId, () => []).add(i);
    }
    for (final list in outGroups.values) {
      list.sort((a, b) => directed[a].endPos.dy.compareTo(directed[b].endPos.dy));
    }
    for (final list in inGroups.values) {
      list.sort((a, b) => directed[a].startPos.dy.compareTo(directed[b].startPos.dy));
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

    final gutterSlots = <int, int>{};
    final corridorSlots = <int, int>{};

    final normalEdges = <({Path path, Offset p1, Offset p2})>[];
    final activeEdges = <({Path path, Offset p1, Offset p2})>[];

    for (var i = 0; i < directed.length; i++) {
      final d = directed[i];
      final (outIdx, outTotal) = outPortIndex[i]!;
      final (inIdx, inTotal) = inPortIndex[i]!;

      final startY = _distributePortY(d.startPos.dy, outIdx, outTotal);
      final endY = _distributePortY(d.endPos.dy, inIdx, inTotal);
      final p1 = Offset(d.startPos.dx + cardW, startY);
      final p2 = Offset(d.endPos.dx, endY);

      final waypoints = <Offset>[p1];
      if (d.endCol == d.startCol + 1) {
        if ((startY - endY).abs() >= 1.5) {
          final slot = gutterSlots[d.startCol] ?? 0;
          gutterSlots[d.startCol] = slot + 1;
          final minX = d.startPos.dx + cardW + 16.0;
          final maxX = d.endPos.dx - 16.0;
          final midX = ((p1.dx + p2.dx) * 0.5 + _slotOffset(slot, 7.0, 18.0)).clamp(minX, maxX);
          waypoints.addAll([Offset(midX, startY), Offset(midX, endY)]);
        }
      } else if (d.endCol > d.startCol + 1 && (startY - endY).abs() < 1.5 && horizontalClear(p1.dx, p2.dx, startY)) {
        // Straight horizontal corridor clear of intermediate cards
      } else {
        // Route strictly through open vertical gutters + horizontal row corridors (never touching cards)
        final exitSlot = gutterSlots[d.startCol] ?? 0;
        gutterSlots[d.startCol] = exitSlot + 1;
        final exitMin = d.startPos.dx + cardW + 16.0;
        final exitMax = d.startPos.dx + cardW + colGap - 16.0;
        final exitX = ((exitMin + exitMax) * 0.5 + _slotOffset(exitSlot, 7.0, 16.0)).clamp(exitMin, exitMax);

        final entryKey = d.endCol - 1;
        final entrySlot = gutterSlots[entryKey] ?? 0;
        gutterSlots[entryKey] = entrySlot + 1;
        final entryMin = math.max(10.0, d.endPos.dx - colGap + 16.0);
        final entryMax = math.max(entryMin, d.endPos.dx - 16.0);
        final entryX = ((entryMin + entryMax) * 0.5 + _slotOffset(entrySlot, 7.0, 16.0)).clamp(entryMin, entryMax);

        // Pick closest horizontal corridor
        final targetMidY = (startY + endY) * 0.5;
        var bestCorridorIdx = 0;
        var bestDist = double.infinity;
        for (var cIdx = 0; cIdx < corridors.length; cIdx++) {
          final dist = (corridors[cIdx] - targetMidY).abs();
          if (dist < bestDist) {
            bestDist = dist;
            bestCorridorIdx = cIdx;
          }
        }
        final cSlot = corridorSlots[bestCorridorIdx] ?? 0;
        corridorSlots[bestCorridorIdx] = cSlot + 1;
        final corridorY = corridors[bestCorridorIdx] + _slotOffset(cSlot, 6.0, 11.0);

        waypoints.addAll([
          Offset(exitX, startY),
          Offset(exitX, corridorY),
          Offset(entryX, corridorY),
          Offset(entryX, endY),
        ]);
      }
      waypoints.add(p2);

      final path = _buildRoundedPolylinePath(waypoints);
      if (d.isActiveDep) {
        activeEdges.add((path: path, p1: p1, p2: p2));
      } else {
        normalEdges.add((path: path, p1: p1, p2: p2));
      }
    }

    // Pass 1: Normal edges
    final glowPaint = Paint()
      ..color = AppTheme.accent.withValues(alpha: 0.14)
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final linePaint = Paint()
      ..color = AppTheme.cyan.withValues(alpha: 0.52)
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final portPaint = Paint()
      ..color = AppTheme.cyan.withValues(alpha: 0.78)
      ..style = PaintingStyle.fill;

    for (final item in normalEdges) {
      canvas.drawPath(item.path, glowPaint);
      canvas.drawPath(item.path, linePaint);
      canvas.drawCircle(item.p1, 2.5, portPaint);
      _drawArrowHead(canvas, item.p2, AppTheme.cyan.withValues(alpha: 0.85));
    }

    // Pass 2: Active in_progress dependency edges (animated circular dots)
    final activeGuidePaint = Paint()
      ..color = AppTheme.amber.withValues(alpha: 0.18)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final activePortPaint = Paint()
      ..color = AppTheme.amber
      ..style = PaintingStyle.fill;

    for (final item in activeEdges) {
      canvas.drawPath(item.path, activeGuidePaint);
      _drawFlowingDots(canvas, item.path);
      canvas.drawCircle(item.p1, 3.0, activePortPaint);
      _drawArrowHead(canvas, item.p2, AppTheme.amber);
    }
  }

  @override
  bool shouldRepaint(covariant _LaneEdgePainter oldDelegate) =>
      oldDelegate.edges != edges ||
      oldDelegate.tasks != tasks ||
      oldDelegate.positions != positions ||
      oldDelegate.dotAnimation != dotAnimation;
}

class _DagKanbanBoard extends StatelessWidget {
  final List<DAGNode> nodes;
  final Map<String, String> taskGoalTitles;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _DagKanbanBoard({
    required this.nodes,
    required this.taskGoalTitles,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    const columns = ['todo', 'ready', 'in_progress', 'blocked', 'done'];
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(16),
      children: [
        for (final col in columns)
          Builder(
            builder: (context) {
              final colColor = AppTheme.dagStatusColor(col);
              final colNodes = nodes.where((x) => x.kind != 'goal' && x.status == col).toList();
              return Container(
                width: 266,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: colColor,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                      child: Row(
                        children: [
                          StatusBadge(label: col.toUpperCase(), color: colColor, dot: true),
                          const Spacer(),
                          Text(
                            '${colNodes.length}',
                            style: AppTheme.monoStyle.copyWith(fontSize: 11, color: Colors.white54),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(10),
                        children: [
                          for (final n in colNodes)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _AnimatedDashedBorder(
                                active: n.status == 'in_progress',
                                color: n.id == selectedId ? AppTheme.accent : colColor,
                                selected: n.id == selectedId,
                                borderRadius: 12,
                                child: HoverCard(
                                  accentColor: colColor,
                                  highlighted: n.id == selectedId,
                                  borderRadius: 12,
                                  padding: const EdgeInsets.all(11),
                                  onTap: () => onSelect(n.id),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (taskGoalTitles[n.id] != null) ...[
                                        StatusBadge(
                                          label: taskGoalTitles[n.id]!,
                                          color: AppTheme.gold,
                                          icon: Icons.flag_outlined,
                                        ),
                                        const SizedBox(height: 6),
                                      ],
                                      Text(n.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                      const SizedBox(height: 6),
                                      Row(
                                        children: [
                                          if (n.ownerRoleSlug.isNotEmpty) ...[
                                            RoleAvatar(slug: n.ownerRoleSlug, size: 16),
                                            const SizedBox(width: 5),
                                          ],
                                          Text(
                                            '${n.kind} · @${n.ownerRoleSlug.isEmpty ? "none" : n.ownerRoleSlug}',
                                            style: const TextStyle(fontSize: 11, color: Colors.white54),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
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
