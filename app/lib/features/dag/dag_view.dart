import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class _HorizontalDragScrollBehavior extends MaterialScrollBehavior {
  const _HorizontalDragScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };
}

class _TouchTrackpadScrollBehavior extends MaterialScrollBehavior {
  const _TouchTrackpadScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };
}

class DagView extends ConsumerStatefulWidget {
  const DagView({super.key});

  @override
  ConsumerState<DagView> createState() => _DagViewState();
}

class _DagViewState extends ConsumerState<DagView> {
  bool _graphMode = true;
  bool _hideDoneGoalsInKanban = true;
  String? _selectedNodeId;
  final Map<String, bool> _collapsedOverrides = <String, bool>{};
  final _workLogCtrl = TextEditingController();
  String _workLogKind = 'progress';

  bool _isGoalCollapsed(DAGNode goal) {
    return _collapsedOverrides[goal.id] ?? (goal.status == 'done' || goal.status == 'cancelled');
  }

  Set<String> _doneGoalTaskIds(List<_GoalLane> lanes) {
    return {
      for (final lane in lanes)
        if (lane.goal != null && (lane.goal!.status == 'done' || lane.goal!.status == 'cancelled'))
          for (final t in lane.tasks) t.id,
    };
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
    final dagData = dagAsync.asData?.value;
    final allNodes = dagData?.nodes ?? const <DAGNode>[];
    final lanes = dagData == null ? const <_GoalLane>[] : _partitionGoalLanes(dagData);
    final doneGoalTaskIds = _doneGoalTaskIds(lanes);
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
              onPressed: () => _showNodeDialog(context, projectId, roles, existingNodes: allNodes),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('New Goal/Task'),
            ),
          ],
        ),
        if (_graphMode)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
            decoration: const BoxDecoration(
              color: AppTheme.surface,
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: const Wrap(
              spacing: 18,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _DagLegendItem(
                  relation: 'depends_on',
                  detail: 'depends_on · blocks until done',
                ),
                _DagLegendItem(
                  relation: 'spawned_from',
                  detail: 'spawned_from · derived (parallel)',
                ),
                _DagLegendItem(
                  relation: 'handoff',
                  detail: 'handoff · artifact handoff (parallel)',
                ),
              ],
            ),
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            decoration: const BoxDecoration(
              color: AppTheme.surface,
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  avatar: Icon(
                    _hideDoneGoalsInKanban ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    size: 15,
                    color: _hideDoneGoalsInKanban ? AppTheme.emerald : Colors.white54,
                  ),
                  label: Text(
                    _hideDoneGoalsInKanban && doneGoalTaskIds.isNotEmpty
                        ? 'Hide Done Goals (${doneGoalTaskIds.length})'
                        : 'Hide Done Goals',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: _hideDoneGoalsInKanban,
                  selectedColor: AppTheme.emerald.withValues(alpha: 0.16),
                  side: BorderSide(
                    color: _hideDoneGoalsInKanban ? AppTheme.emerald.withValues(alpha: 0.6) : AppTheme.borderBright,
                  ),
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => setState(() => _hideDoneGoalsInKanban = v),
                ),
                if (doneGoalTaskIds.isNotEmpty)
                  Text(
                    _hideDoneGoalsInKanban
                        ? 'Hiding ${doneGoalTaskIds.length} task(s) from completed/cancelled goals'
                        : 'Showing all tasks including ${doneGoalTaskIds.length} from completed/cancelled goals',
                    style: const TextStyle(fontSize: 11.5, color: Colors.white54),
                  ),
              ],
            ),
          ),
        Expanded(
          child: dagAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (data) {
              final selected = data.nodes.where((n) => n.id == _selectedNodeId).firstOrNull;
              final taskGoalTitles = <String, String>{
                for (final lane in lanes)
                  if (lane.goal != null)
                    for (final t in lane.tasks) t.id: lane.goal!.title,
              };
              final kanbanNodes = _hideDoneGoalsInKanban && doneGoalTaskIds.isNotEmpty
                  ? data.nodes.where((n) => !doneGoalTaskIds.contains(n.id)).toList()
                  : data.nodes;
              final allKanbanHiddenByFilter = !_graphMode &&
                  _hideDoneGoalsInKanban &&
                  doneGoalTaskIds.isNotEmpty &&
                  kanbanNodes.where((n) => n.kind != 'goal').isEmpty;

              final isCompact = AppLayout.isCompact(context);
              final boardArea = data.nodes.isEmpty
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
                      : (allKanbanHiddenByFilter
                          ? EmptyStatePanel(
                              icon: Icons.check_circle_outline,
                              title: 'All tasks belong to completed goals.',
                              subtitle: '${doneGoalTaskIds.length} task(s) hidden by the Hide Done Goals filter.',
                              action: OutlinedButton.icon(
                                onPressed: () => setState(() => _hideDoneGoalsInKanban = false),
                                icon: const Icon(Icons.visibility_outlined, size: 16),
                                label: const Text('Show Completed Goals'),
                              ),
                            )
                          : _DagKanbanBoard(
                              nodes: kanbanNodes,
                              taskGoalTitles: taskGoalTitles,
                              selectedId: _selectedNodeId,
                              onSelect: (id) => setState(() => _selectedNodeId = id),
                            )));

              final drawerPanel = selected == null
                  ? null
                  : _DagDetailDrawer(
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
                    );

              if (isCompact) {
                final sheetHeight = math.min(540.0, MediaQuery.sizeOf(context).height * 0.72);
                return Stack(
                  children: [
                    Positioned.fill(child: boardArea),
                    if (drawerPanel != null) ...[
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _selectedNodeId = null),
                          child: Container(color: Colors.black.withValues(alpha: 0.45)),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: sheetHeight,
                          width: double.infinity,
                          decoration: const BoxDecoration(
                            color: AppTheme.surface,
                            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                            border: Border(top: BorderSide(color: AppTheme.borderBright)),
                          ),
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 8, bottom: 2),
                                child: Container(
                                  width: 36,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                              Expanded(child: drawerPanel),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: boardArea),
                  if (drawerPanel != null) ...[
                    const VerticalDivider(width: 1),
                    SizedBox(width: 370, child: drawerPanel),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showNodeDialog(
    BuildContext context,
    String projectId,
    List<Role> roles, {
    DAGNode? existing,
    List<DAGNode> existingNodes = const [],
  }) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    String kind = existing?.kind ?? 'task';
    String owner = existing?.ownerRoleSlug ?? (roles.firstOrNull?.slug ?? 'human');
    String selectedGoalId = '';
    String selectedPriorTaskId = '';
    String linkRel = 'depends_on';

    final goalNodes = existingNodes.where((n) => n.kind == 'goal').toList();
    final taskNodes = existingNodes.where((n) => n.kind != 'goal').toList();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'New Goal / Task' : 'Edit Node'),
          content: SizedBox(
            width: AppLayout.dialogWidth(ctx, 440),
            child: SingleChildScrollView(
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
                  if (existing == null && kind == 'task') ...[
                    if (goalNodes.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: selectedGoalId,
                        decoration: const InputDecoration(labelText: 'Goal (optional)'),
                        items: [
                          const DropdownMenuItem(value: '', child: Text('None (Standalone)')),
                          for (final g in goalNodes)
                            DropdownMenuItem(value: g.id, child: Text(g.title, overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setS(() => selectedGoalId = v ?? ''),
                      ),
                    ],
                    if (taskNodes.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: selectedPriorTaskId,
                        decoration: const InputDecoration(labelText: 'Follow / Depend on Task (optional)'),
                        items: [
                          const DropdownMenuItem(value: '', child: Text('None (Independent)')),
                          for (final t in taskNodes)
                            DropdownMenuItem(value: t.id, child: Text('[${t.status}] ${t.title}', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => setS(() => selectedPriorTaskId = v ?? ''),
                      ),
                      if (selectedPriorTaskId.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          initialValue: linkRel,
                          decoration: const InputDecoration(labelText: 'Link Type'),
                          items: const [
                            DropdownMenuItem(value: 'depends_on', child: Text('depends_on (Blocks until prior task is done)')),
                            DropdownMenuItem(value: 'spawned_from', child: Text('spawned_from (Derived / follow-up, parallel)')),
                            DropdownMenuItem(value: 'handoff', child: Text('handoff (Intermediate artifact handoff, parallel)')),
                          ],
                          onChanged: (v) => setS(() => linkRel = v ?? 'depends_on'),
                        ),
                      ],
                    ],
                  ],
                ],
              ),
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
            goalId: (existing == null && kind == 'task' && selectedGoalId.isNotEmpty) ? selectedGoalId : null,
            dependsOn: (existing == null && kind == 'task' && selectedPriorTaskId.isNotEmpty && linkRel == 'depends_on')
                ? [selectedPriorTaskId]
                : null,
            spawnedFrom: (existing == null && kind == 'task' && selectedPriorTaskId.isNotEmpty && linkRel == 'spawned_from')
                ? [selectedPriorTaskId]
                : null,
            handoffFrom: (existing == null && kind == 'task' && selectedPriorTaskId.isNotEmpty && linkRel == 'handoff')
                ? [selectedPriorTaskId]
                : null,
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
            width: AppLayout.dialogWidth(ctx, 440),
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
                    DropdownMenuItem(value: 'spawned_from', child: Text('spawned_from (From derived from To, parallel)')),
                    DropdownMenuItem(value: 'handoff', child: Text('handoff (From receives artifact from To, parallel)')),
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
    } else if (e.relation == 'depends_on' || e.relation == 'spawned_from' || e.relation == 'handoff') {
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
                  child: AppLayout.isMobile(context)
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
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
                                Expanded(
                                  child: Text(
                                    goal?.title ?? 'Standalone Tasks',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: goal?.status == 'done' ? Colors.white70 : Colors.white,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (totalCount > 0) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    '$doneCount/$totalCount',
                                    style: const TextStyle(fontSize: 11, color: Colors.white60, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ],
                            ),
                            if (goal != null || totalCount > 0) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (goal != null) ...[
                                    const StatusBadge(label: 'GOAL', color: AppTheme.accent),
                                    StatusBadge(label: goal.status, color: AppTheme.dagStatusColor(goal.status)),
                                    if (goal.ownerRoleSlug.isNotEmpty)
                                      Text('@${goal.ownerRoleSlug}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                                  ],
                                  if (totalCount > 0)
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
                                ],
                              ),
                            ],
                          ],
                        )
                      : Row(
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
                      'No tasks linked to this goal yet. Use "Add Edge" (parent_of) or New Goal/Task to attach tasks.',
                      style: TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                  )
                else
                  Builder(
                    builder: (context) {
                      final connectedIds = <String>{
                        for (final e in lane.internalEdges) ...[e.fromNodeId, e.toNodeId],
                      };
                      final connectedTasks = lane.tasks.where((t) => connectedIds.contains(t.id)).toList();
                      final unlinkedTasks = lane.tasks.where((t) => !connectedIds.contains(t.id)).toList();

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (connectedTasks.isNotEmpty)
                            _LaneGraphCanvas(
                              tasks: connectedTasks,
                              edges: lane.internalEdges,
                              selectedId: selectedId,
                              onSelect: onSelect,
                            ),
                          if (unlinkedTasks.isNotEmpty) ...[
                            if (connectedTasks.isNotEmpty) const Divider(height: 1),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.grid_view_rounded, size: 13, color: Colors.white38),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'PARALLEL / INDEPENDENT TASKS (${unlinkedTasks.length})',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.6,
                                            color: Colors.white54,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 14,
                                    runSpacing: 12,
                                    children: [
                                      for (final n in unlinkedTasks)
                                        _DagTaskCard(
                                          node: n,
                                          selected: n.id == selectedId,
                                          onTap: () => onSelect(n.id),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      );
                    },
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

bool _isBackPointerRelation(String rel) => rel == 'depends_on' || rel == 'spawned_from' || rel == 'handoff';

class _DagEdgeStyle {
  final String label;
  final Color color;
  final Color pillColor;
  final Color activeColor;

  const _DagEdgeStyle({
    required this.label,
    required this.color,
    required this.pillColor,
    required this.activeColor,
  });
}

_DagEdgeStyle _dagEdgeStyle(String relation) {
  switch (relation) {
    case 'spawned_from':
      return const _DagEdgeStyle(
        label: 'derived',
        color: Color(0xFFA855F7),
        pillColor: Color(0xFFD8B4FE),
        activeColor: Color(0xFFD8B4FE),
      );
    case 'handoff':
      return const _DagEdgeStyle(
        label: 'handoff',
        color: Color(0xFF14B8A6),
        pillColor: Color(0xFF5EEAD4),
        activeColor: Color(0xFF2DD4BF),
      );
    case 'parent_of':
      return const _DagEdgeStyle(
        label: 'parent',
        color: AppTheme.accent,
        pillColor: Color(0xFFC7D2FE),
        activeColor: AppTheme.accent,
      );
    case 'depends_on':
    default:
      return const _DagEdgeStyle(
        label: 'waits',
        color: AppTheme.cyan,
        pillColor: Color(0xFF67E8F9),
        activeColor: Color(0xFFFBBF24),
      );
  }
}

class _DagLegendItem extends StatelessWidget {
  final String relation;
  final String detail;

  const _DagLegendItem({
    required this.relation,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    final style = _dagEdgeStyle(relation);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 24,
          height: 10,
          child: CustomPaint(painter: _LegendSwatchPainter(relation: relation, color: style.color)),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          decoration: BoxDecoration(
            color: style.color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: style.color.withValues(alpha: 0.65)),
          ),
          child: Text(
            style.label,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: style.pillColor),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            detail,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white60),
          ),
        ),
      ],
    );
  }
}

class _LegendSwatchPainter extends CustomPainter {
  final String relation;
  final Color color;

  const _LegendSwatchPainter({required this.relation, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * 0.5;
    if (relation == 'spawned_from') {
      final dotPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      for (double x = 2; x <= size.width - 7; x += 6) {
        canvas.drawCircle(Offset(x, y), 1.6, dotPaint);
      }
    } else if (relation == 'handoff') {
      final p = Paint()
        ..color = color
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(1, y), Offset(7, y), p);
      canvas.drawLine(Offset(11, y), Offset(16, y), p);
    } else {
      final p = Paint()
        ..color = color
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(1, y), Offset(size.width - 5, y), p);
    }
    _drawDagArrowHead(canvas, Offset(size.width, y), color);
  }

  @override
  bool shouldRepaint(covariant _LegendSwatchPainter oldDelegate) =>
      oldDelegate.relation != relation || oldDelegate.color != color;
}

class _DagTaskCard extends StatelessWidget {
  final DAGNode node;
  final bool selected;
  final bool hovered;
  final VoidCallback onTap;
  final double width;
  final double height;

  const _DagTaskCard({
    required this.node,
    required this.selected,
    this.hovered = false,
    required this.onTap,
    this.width = 228.0,
    this.height = 98.0,
  });

  @override
  Widget build(BuildContext context) {
    final statusCol = AppTheme.dagStatusColor(node.status);
    return GestureDetector(
      onTap: onTap,
      child: _AnimatedDashedBorder(
        active: node.status == 'in_progress',
        color: selected ? AppTheme.accent : statusCol,
        selected: selected,
        borderRadius: 12,
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: node.status == 'in_progress'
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
            border: node.status == 'in_progress'
                ? null
                : Border.all(
                    color: selected
                        ? AppTheme.accent
                        : (hovered ? statusCol.withValues(alpha: 0.95) : statusCol.withValues(alpha: 0.65)),
                    width: selected ? 2.4 : (hovered ? 1.8 : 1.2),
                  ),
            boxShadow: [
              if (selected || hovered)
                BoxShadow(
                  color: (selected ? AppTheme.accent : statusCol).withValues(alpha: selected ? 0.25 : 0.24),
                  blurRadius: 16,
                ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 4,
                decoration: BoxDecoration(
                  color: statusCol,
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
                          StatusBadge(label: node.kind.toUpperCase(), color: const Color(0xFF94A3B8)),
                          const Spacer(),
                          StatusBadge(label: node.status, color: statusCol),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: Text(
                          node.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, height: 1.22),
                        ),
                      ),
                      Row(
                        children: [
                          if (node.ownerRoleSlug.isNotEmpty) ...[
                            RoleAvatar(slug: node.ownerRoleSlug, size: 16),
                            const SizedBox(width: 5),
                          ],
                          Text(
                            '@${node.ownerRoleSlug.isEmpty ? "unassigned" : node.ownerRoleSlug}',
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
    );
  }
}

class _StaticEdgeRender {
  final String startId;
  final String endId;
  final Path path;
  final Path? dashedPath;
  final Offset p1;
  final Offset p2;
  final String relation;
  final bool isActiveDep;
  final List<Offset> staticDots;
  final Offset labelPos;

  const _StaticEdgeRender({
    required this.startId,
    required this.endId,
    required this.path,
    this.dashedPath,
    required this.p1,
    required this.p2,
    required this.relation,
    required this.isActiveDep,
    this.staticDots = const [],
    required this.labelPos,
  });
}

class _ActiveDotTrack {
  final String startId;
  final String endId;
  final List<Offset> points;
  final List<double> cumLengths;
  final double totalLength;
  final Color color;

  const _ActiveDotTrack({
    required this.startId,
    required this.endId,
    required this.points,
    required this.cumLengths,
    required this.totalLength,
    required this.color,
  });
}

class _RoutedLaneGraph {
  final Map<String, Offset> positions;
  final Map<String, Set<String>> neighbors;
  final double width;
  final double height;
  final List<_StaticEdgeRender> staticEdges;
  final List<_ActiveDotTrack> activeTracks;

  const _RoutedLaneGraph({
    required this.positions,
    required this.neighbors,
    required this.width,
    required this.height,
    required this.staticEdges,
    required this.activeTracks,
  });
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
  static const double _colGap = 104.0;
  static const double _colStep = _cardW + _colGap;
  static const double _rowGap = 44.0;
  static const double _rowStep = _cardH + _rowGap;
  static const double _padLeft = 28.0;
  static const double _padRight = 28.0;
  static const double _padTop = 36.0;
  static const double _padBottom = 36.0;

  final ScrollController _hScrollCtrl = ScrollController();
  AnimationController? _dotCtrl;
  late _RoutedLaneGraph _routed;
  String? _hoveredNodeId;
  int? _activePanPointer;
  bool _isDraggingCanvas = false;
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  double _lastViewportWidth = -1;

  bool get _canPanHorizontally => _canScrollLeft || _canScrollRight;

  void _updateScrollFlags() {
    if (!mounted || !_hScrollCtrl.hasClients) return;
    final pos = _hScrollCtrl.position;
    final nextLeft = pos.pixels > 4.0;
    final nextRight = pos.maxScrollExtent > 4.0 && pos.pixels < pos.maxScrollExtent - 4.0;
    if (nextLeft != _canScrollLeft || nextRight != _canScrollRight) {
      setState(() {
        _canScrollLeft = nextLeft;
        _canScrollRight = nextRight;
      });
    }
  }

  void _scheduleScrollFlagSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollFlags());
  }

  Future<void> _scrollBy(double delta) async {
    if (!_hScrollCtrl.hasClients) return;
    final pos = _hScrollCtrl.position;
    final target = (pos.pixels + delta).clamp(0.0, pos.maxScrollExtent);
    await _hScrollCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _rebuildGraph() {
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
    final computed = _computeRoutedEdges(
      tasks: widget.tasks,
      edges: widget.edges,
      positions: positions,
      gridCoords: layout.gridCoords,
      rows: layout.rows,
    );
    final neighbors = <String, Set<String>>{};
    for (final e in widget.edges) {
      if (positions.containsKey(e.fromNodeId) && positions.containsKey(e.toNodeId)) {
        neighbors.putIfAbsent(e.fromNodeId, () => <String>{}).add(e.toNodeId);
        neighbors.putIfAbsent(e.toNodeId, () => <String>{}).add(e.fromNodeId);
      }
    }
    _routed = _RoutedLaneGraph(
      positions: positions,
      neighbors: neighbors,
      width: width,
      height: height,
      staticEdges: computed.staticEdges,
      activeTracks: computed.activeTracks,
    );
  }

  void _syncDotAnimation() {
    final active = _routed.activeTracks.isNotEmpty;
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
    _hScrollCtrl.addListener(_updateScrollFlags);
    _rebuildGraph();
    _syncDotAnimation();
    _scheduleScrollFlagSync();
  }

  @override
  void didUpdateWidget(covariant _LaneGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tasks, widget.tasks) || !identical(oldWidget.edges, widget.edges)) {
      if (_hoveredNodeId != null && !widget.tasks.any((t) => t.id == _hoveredNodeId)) {
        _hoveredNodeId = null;
      }
      _rebuildGraph();
      _scheduleScrollFlagSync();
    }
    _syncDotAnimation();
  }

  @override
  void dispose() {
    _hScrollCtrl.removeListener(_updateScrollFlags);
    _hScrollCtrl.dispose();
    _dotCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focusedIds = _hoveredNodeId == null ? null : <String>{_hoveredNodeId!, ...?_routed.neighbors[_hoveredNodeId!]};
    return LayoutBuilder(
      builder: (context, constraints) {
        if ((constraints.maxWidth - _lastViewportWidth).abs() > 1.0) {
          _lastViewportWidth = constraints.maxWidth;
          _scheduleScrollFlagSync();
        }
        return Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent &&
                HardwareKeyboard.instance.isShiftPressed &&
                event.scrollDelta.dy != 0 &&
                _hScrollCtrl.hasClients) {
              final pos = _hScrollCtrl.position;
              if (pos.maxScrollExtent > 0) {
                final next = (pos.pixels + event.scrollDelta.dy).clamp(0.0, pos.maxScrollExtent);
                _hScrollCtrl.jumpTo(next);
              }
            }
          },
          child: MouseRegion(
            cursor: _isDraggingCanvas ? SystemMouseCursors.grabbing : MouseCursor.defer,
            child: Stack(
              children: [
                ScrollConfiguration(
                  behavior: const _TouchTrackpadScrollBehavior(),
                  child: Scrollbar(
                    controller: _hScrollCtrl,
                    thumbVisibility: true,
                    trackVisibility: true,
                    interactive: true,
                    scrollbarOrientation: ScrollbarOrientation.bottom,
                    child: SingleChildScrollView(
                      controller: _hScrollCtrl,
                      primary: false,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SizedBox(
                        width: _routed.width,
                        height: _routed.height,
                        child: DotGridBackground(
                          dotColor: Colors.white.withValues(alpha: 0.04),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: MouseRegion(
                                  cursor: _isDraggingCanvas
                                      ? SystemMouseCursors.grabbing
                                      : (_canPanHorizontally ? SystemMouseCursors.grab : MouseCursor.defer),
                                  child: Listener(
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: (event) {
                                      if (event.kind == PointerDeviceKind.mouse &&
                                          (event.buttons & kPrimaryMouseButton) != 0 &&
                                          _hScrollCtrl.hasClients &&
                                          _hScrollCtrl.position.maxScrollExtent > 0) {
                                        setState(() {
                                          _activePanPointer = event.pointer;
                                          _isDraggingCanvas = true;
                                          _hoveredNodeId = null;
                                        });
                                      }
                                    },
                                    onPointerMove: (event) {
                                      if (event.pointer != _activePanPointer || !_hScrollCtrl.hasClients) return;
                                      final pos = _hScrollCtrl.position;
                                      final next = (pos.pixels - event.delta.dx).clamp(0.0, pos.maxScrollExtent);
                                      if (next != pos.pixels) {
                                        _hScrollCtrl.jumpTo(next);
                                      }
                                    },
                                    onPointerUp: (event) {
                                      if (event.pointer == _activePanPointer) {
                                        setState(() {
                                          _activePanPointer = null;
                                          _isDraggingCanvas = false;
                                        });
                                      }
                                    },
                                    onPointerCancel: (event) {
                                      if (event.pointer == _activePanPointer) {
                                        setState(() {
                                          _activePanPointer = null;
                                          _isDraggingCanvas = false;
                                        });
                                      }
                                    },
                                    child: const ColoredBox(color: Colors.transparent),
                                  ),
                                ),
                              ),
                              IgnorePointer(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    size: Size(_routed.width, _routed.height),
                                    painter: _StaticLaneEdgePainter(
                                      edges: _routed.staticEdges,
                                      focusedNodeId: _hoveredNodeId,
                                    ),
                                  ),
                                ),
                              ),
                              if (_dotCtrl != null && _routed.activeTracks.isNotEmpty)
                                IgnorePointer(
                                  child: RepaintBoundary(
                                    child: CustomPaint(
                                      size: Size(_routed.width, _routed.height),
                                      painter: _ActiveDotFlowPainter(
                                        tracks: _routed.activeTracks,
                                        animation: _dotCtrl!,
                                        focusedNodeId: _hoveredNodeId,
                                      ),
                                    ),
                                  ),
                                ),
                              IgnorePointer(
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    size: Size(_routed.width, _routed.height),
                                    painter: _EdgeLabelPainter(
                                      edges: _routed.staticEdges,
                                      focusedNodeId: _hoveredNodeId,
                                    ),
                                  ),
                                ),
                              ),
                              for (final n in widget.tasks)
                                Positioned(
                                  left: _routed.positions[n.id]?.dx ?? _padLeft,
                                  top: _routed.positions[n.id]?.dy ?? _padTop,
                                  child: MouseRegion(
                                    cursor: _isDraggingCanvas ? SystemMouseCursors.grabbing : SystemMouseCursors.click,
                                    onEnter: (_) {
                                      if (!_isDraggingCanvas && _hoveredNodeId != n.id) {
                                        setState(() => _hoveredNodeId = n.id);
                                      }
                                    },
                                    onExit: (_) {
                                      if (_hoveredNodeId == n.id) {
                                        setState(() => _hoveredNodeId = null);
                                      }
                                    },
                                    child: AnimatedOpacity(
                                      duration: const Duration(milliseconds: 140),
                                      curve: Curves.easeOut,
                                      opacity: (focusedIds != null && !focusedIds.contains(n.id)) ? 0.22 : 1.0,
                                      child: _DagTaskCard(
                                        node: n,
                                        selected: n.id == widget.selectedId,
                                        hovered: _hoveredNodeId == n.id,
                                        onTap: () => widget.onSelect(n.id),
                                        width: _cardW,
                                        height: _cardH,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_canScrollLeft)
                  Positioned(
                    left: 8,
                    top: (_routed.height / 2) - 18,
                    child: _EdgeScrollButton(
                      icon: Icons.chevron_left,
                      tooltip: 'Scroll left',
                      onTap: () => _scrollBy(-_colStep),
                    ),
                  ),
                if (_canScrollRight)
                  Positioned(
                    right: 8,
                    top: (_routed.height / 2) - 18,
                    child: _EdgeScrollButton(
                      icon: Icons.chevron_right,
                      tooltip: 'Scroll right',
                      onTap: () => _scrollBy(_colStep),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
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
        if (_isBackPointerRelation(e.relation)) {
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

  static double _slotOffset(int slot, double step, double maxAbs) {
    if (slot == 0) return 0.0;
    final mag = ((slot + 1) ~/ 2) * step;
    final signed = slot.isOdd ? mag : -mag;
    return signed.clamp(-maxAbs, maxAbs);
  }

  static double _distributePortY(double cardTop, int index, int total) {
    if (total <= 1) return cardTop + _cardH * 0.5;
    const margin = 20.0;
    const usable = _cardH - margin * 2;
    return cardTop + margin + (usable * index) / (total - 1);
  }

  static Path _buildRoundedPolylinePath(List<Offset> points, {double radius = 12.0}) {
    final path = Path();
    if (points.isEmpty) return path;
    if (points.length == 1) {
      path.moveTo(points.first.dx, points.first.dy);
      return path;
    }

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

  static List<Offset> _samplePathPoints(Path path, double spacing) {
    final out = <Offset>[];
    for (final metric in path.computeMetrics()) {
      final total = metric.length;
      for (double d = 0; d <= total - 4.0; d += spacing) {
        final tan = metric.getTangentForOffset(d);
        if (tan != null) out.add(tan.position);
      }
    }
    return out;
  }

  static _ActiveDotTrack? _buildTrack(Path path, Color color, String startId, String endId) {
    final pts = <Offset>[];
    final cum = <double>[];
    double baseOffset = 0.0;
    const sampleStep = 4.0;

    for (final metric in path.computeMetrics()) {
      final total = metric.length;
      if (total <= 0) continue;
      for (double d = 0.0; d < total; d += sampleStep) {
        final tan = metric.getTangentForOffset(d);
        if (tan != null) {
          pts.add(tan.position);
          cum.add(baseOffset + d);
        }
      }
      final endTan = metric.getTangentForOffset(total);
      if (endTan != null) {
        pts.add(endTan.position);
        cum.add(baseOffset + total);
      }
      baseOffset += total;
    }
    if (pts.length < 2 || baseOffset <= 4.0) return null;
    return _ActiveDotTrack(
      startId: startId,
      endId: endId,
      points: pts,
      cumLengths: cum,
      totalLength: baseOffset,
      color: color,
    );
  }

  ({List<_StaticEdgeRender> staticEdges, List<_ActiveDotTrack> activeTracks}) _computeRoutedEdges({
    required List<DAGNode> tasks,
    required List<DAGEdge> edges,
    required Map<String, Offset> positions,
    required Map<String, ({int col, int row})> gridCoords,
    required int rows,
  }) {
    final nodeById = {for (final t in tasks) t.id: t};
    final cardRects = [
      for (final pos in positions.values) Rect.fromLTWH(pos.dx, pos.dy, _cardW, _cardH).inflate(8.0),
    ];
    final labelGuardRects = [
      for (final pos in positions.values) Rect.fromLTWH(pos.dx, pos.dy, _cardW, _cardH).inflate(20.0),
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

    final corridors = <double>[
      _padTop * 0.5,
      for (var r = 0; r < rows - 1; r++) _padTop + r * (_cardH + _rowGap) + _cardH + _rowGap * 0.5,
      _padTop + math.max(0, rows - 1) * (_cardH + _rowGap) + _cardH + _padBottom * 0.5,
    ];

    final directed = <({
      String startId,
      String endId,
      Offset startPos,
      Offset endPos,
      int startCol,
      int endCol,
      bool isActiveDep,
      String relation,
    })>[];

    for (final e in edges) {
      final isBack = _isBackPointerRelation(e.relation);
      final startId = isBack ? e.toNodeId : e.fromNodeId;
      final endId = isBack ? e.fromNodeId : e.toNodeId;
      final startPos = positions[startId];
      final endPos = positions[endId];
      final startCoord = gridCoords[startId];
      final endCoord = gridCoords[endId];
      if (startPos == null || endPos == null || startCoord == null || endCoord == null) continue;
      directed.add((
        startId: startId,
        endId: endId,
        startPos: startPos,
        endPos: endPos,
        startCol: startCoord.col,
        endCol: endCoord.col,
        isActiveDep: nodeById[endId]?.status == 'in_progress',
        relation: e.relation,
      ));
    }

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
    final staticEdges = <_StaticEdgeRender>[];
    final activeTracks = <_ActiveDotTrack>[];
    final placedLabels = <Offset>[];

    bool hitsCardGuard(Offset pt) {
      for (final r in labelGuardRects) {
        if (r.contains(pt)) return true;
      }
      return false;
    }

    bool hitsPlacedLabel(Offset pt) {
      for (final other in placedLabels) {
        if ((other.dx - pt.dx).abs() < 56.0 && (other.dy - pt.dy).abs() < 19.0) {
          return true;
        }
      }
      return false;
    }

    for (var i = 0; i < directed.length; i++) {
      final d = directed[i];
      final (outIdx, outTotal) = outPortIndex[i]!;
      final (inIdx, inTotal) = inPortIndex[i]!;

      final startY = _distributePortY(d.startPos.dy, outIdx, outTotal);
      final endY = _distributePortY(d.endPos.dy, inIdx, inTotal);
      final p1 = Offset(d.startPos.dx + _cardW, startY);
      final p2 = Offset(d.endPos.dx, endY);

      final waypoints = <Offset>[p1];
      if (d.endCol == d.startCol + 1) {
        if ((startY - endY).abs() >= 1.5) {
          final slot = gutterSlots[d.startCol] ?? 0;
          gutterSlots[d.startCol] = slot + 1;
          final minX = d.startPos.dx + _cardW + 16.0;
          final maxX = d.endPos.dx - 16.0;
          final midX = ((p1.dx + p2.dx) * 0.5 + _slotOffset(slot, 7.0, 18.0)).clamp(minX, maxX);
          waypoints.addAll([Offset(midX, startY), Offset(midX, endY)]);
        }
      } else if (d.endCol > d.startCol + 1 && (startY - endY).abs() < 1.5 && horizontalClear(p1.dx, p2.dx, startY)) {
        // Straight horizontal corridor clear of intermediate cards
      } else {
        final exitSlot = gutterSlots[d.startCol] ?? 0;
        gutterSlots[d.startCol] = exitSlot + 1;
        final exitMin = d.startPos.dx + _cardW + 16.0;
        final exitMax = d.startPos.dx + _cardW + _colGap - 16.0;
        final exitX = ((exitMin + exitMax) * 0.5 + _slotOffset(exitSlot, 7.0, 16.0)).clamp(exitMin, exitMax);

        final entryKey = d.endCol - 1;
        final entrySlot = gutterSlots[entryKey] ?? 0;
        gutterSlots[entryKey] = entrySlot + 1;
        final entryMin = math.max(10.0, d.endPos.dx - _colGap + 16.0);
        final entryMax = math.max(entryMin, d.endPos.dx - 16.0);
        final entryX = ((entryMin + entryMax) * 0.5 + _slotOffset(entrySlot, 7.0, 16.0)).clamp(entryMin, entryMax);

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
      final staticDots = (!d.isActiveDep && d.relation == 'spawned_from') ? _samplePathPoints(path, 11.0) : const <Offset>[];
      final dashedPath = (!d.isActiveDep && d.relation == 'handoff') ? _buildDashedPath(path, 7.0, 5.0) : null;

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
        baseLabel.translate(0, -18),
        baseLabel.translate(0, 18),
      ];
      for (final cand in candidates) {
        if (!hitsCardGuard(cand) && !hitsPlacedLabel(cand)) {
          labelPos = cand;
          break;
        }
      }
      placedLabels.add(labelPos);

      staticEdges.add(_StaticEdgeRender(
        startId: d.startId,
        endId: d.endId,
        path: path,
        dashedPath: dashedPath,
        p1: p1,
        p2: p2,
        relation: d.relation,
        isActiveDep: d.isActiveDep,
        staticDots: staticDots,
        labelPos: labelPos,
      ));

      if (d.isActiveDep) {
        final dotCol = _dagEdgeStyle(d.relation).activeColor;
        final track = _buildTrack(path, dotCol, d.startId, d.endId);
        if (track != null) activeTracks.add(track);
      }
    }
    return (staticEdges: staticEdges, activeTracks: activeTracks);
  }
}

void _drawDagArrowHead(Canvas canvas, Offset tip, Color color) {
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

class _StaticLaneEdgePainter extends CustomPainter {
  final List<_StaticEdgeRender> edges;
  final String? focusedNodeId;

  const _StaticLaneEdgePainter({
    required this.edges,
    this.focusedNodeId,
  });

  bool _isConnected(_StaticEdgeRender e) =>
      focusedNodeId == null || e.startId == focusedNodeId || e.endId == focusedNodeId;

  void _paintEdge(Canvas canvas, _StaticEdgeRender item, {required bool dimmed, required bool emphasized}) {
    final alphaFactor = dimmed ? 0.16 : 1.0;
    final strokeBoost = emphasized ? 0.6 : 0.0;
    final portRadius = dimmed ? 2.0 : (emphasized ? 3.2 : 2.5);

    if (item.isActiveDep) {
      final activeCol = _dagEdgeStyle(item.relation).activeColor;
      final lineAlpha = dimmed ? 0.08 : (emphasized ? 0.34 : 0.2);
      canvas.drawPath(
        item.path,
        Paint()
          ..color = activeCol.withValues(alpha: lineAlpha)
          ..strokeWidth = 1.7 + strokeBoost
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
      canvas.drawCircle(
        item.p1,
        dimmed ? 2.0 : (emphasized ? 3.4 : 3.0),
        Paint()
          ..color = activeCol.withValues(alpha: alphaFactor)
          ..style = PaintingStyle.fill,
      );
      _drawDagArrowHead(canvas, item.p2, activeCol.withValues(alpha: alphaFactor));
      return;
    }

    if (item.relation == 'spawned_from') {
      const col = Color(0xFFA855F7);
      canvas.drawPath(
        item.path,
        Paint()
          ..color = col.withValues(alpha: (emphasized ? 0.34 : 0.22) * alphaFactor)
          ..strokeWidth = 1.4 + strokeBoost
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
      final dotPaint = Paint()
        ..color = col.withValues(alpha: (emphasized ? 0.95 : 0.75) * alphaFactor)
        ..style = PaintingStyle.fill;
      for (final pt in item.staticDots) {
        canvas.drawCircle(pt, emphasized ? 2.0 : 1.7, dotPaint);
      }
      canvas.drawCircle(
        item.p1,
        portRadius,
        Paint()
          ..color = col.withValues(alpha: 0.78 * alphaFactor)
          ..style = PaintingStyle.fill,
      );
      _drawDagArrowHead(canvas, item.p2, col.withValues(alpha: (emphasized ? 0.98 : 0.85) * alphaFactor));
      return;
    }

    if (item.relation == 'handoff') {
      const col = Color(0xFF14B8A6);
      const arrowCol = Color(0xFF2DD4BF);
      if (!dimmed) {
        canvas.drawPath(
          item.path,
          Paint()
            ..color = col.withValues(alpha: emphasized ? 0.24 : 0.14)
            ..strokeWidth = 4.2 + strokeBoost
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );
      }
      canvas.drawPath(
        item.dashedPath ?? item.path,
        Paint()
          ..color = col.withValues(alpha: (emphasized ? 0.95 : 0.72) * alphaFactor)
          ..strokeWidth = 1.8 + strokeBoost
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
      canvas.drawCircle(
        item.p1,
        dimmed ? 2.0 : (emphasized ? 3.2 : 2.6),
        Paint()
          ..color = col.withValues(alpha: 0.85 * alphaFactor)
          ..style = PaintingStyle.fill,
      );
      _drawDagArrowHead(canvas, item.p2, arrowCol.withValues(alpha: (emphasized ? 0.98 : 0.9) * alphaFactor));
      return;
    }

    if (!dimmed) {
      canvas.drawPath(
        item.path,
        Paint()
          ..color = AppTheme.accent.withValues(alpha: emphasized ? 0.22 : 0.14)
          ..strokeWidth = 4.5 + strokeBoost
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }
    canvas.drawPath(
      item.path,
      Paint()
        ..color = AppTheme.cyan.withValues(alpha: (emphasized ? 0.92 : 0.52) * alphaFactor)
        ..strokeWidth = 1.7 + strokeBoost
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawCircle(
      item.p1,
      portRadius,
      Paint()
        ..color = AppTheme.cyan.withValues(alpha: 0.78 * alphaFactor)
        ..style = PaintingStyle.fill,
    );
    _drawDagArrowHead(canvas, item.p2, AppTheme.cyan.withValues(alpha: (emphasized ? 0.98 : 0.85) * alphaFactor));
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
  bool shouldRepaint(covariant _StaticLaneEdgePainter oldDelegate) =>
      !identical(oldDelegate.edges, edges) || oldDelegate.focusedNodeId != focusedNodeId;
}

class _EdgeLabelPainter extends CustomPainter {
  final List<_StaticEdgeRender> edges;
  final String? focusedNodeId;

  const _EdgeLabelPainter({
    required this.edges,
    this.focusedNodeId,
  });

  bool _isConnected(_StaticEdgeRender e) =>
      focusedNodeId == null || e.startId == focusedNodeId || e.endId == focusedNodeId;

  void _paintLabel(Canvas canvas, Size size, _StaticEdgeRender item, {required bool dimmed, required bool emphasized}) {
    final style = _dagEdgeStyle(item.relation);
    final alphaFactor = dimmed ? 0.16 : 1.0;
    final col = item.isActiveDep ? style.activeColor : style.color;
    final textColor = (item.isActiveDep ? style.activeColor : style.pillColor).withValues(alpha: alphaFactor);

    final tp = TextPainter(
      text: TextSpan(
        text: style.label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.25,
          color: textColor,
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
        ..color = AppTheme.surface.withValues(alpha: dimmed ? 0.3 : 0.94)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = col.withValues(alpha: (emphasized ? 0.95 : (item.isActiveDep ? 0.9 : 0.72)) * alphaFactor)
        ..strokeWidth = emphasized ? 1.3 : 1.0
        ..style = PaintingStyle.stroke,
    );
    tp.paint(canvas, Offset(rect.left + padX, rect.top + padY));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (focusedNodeId == null) {
      for (final item in edges) {
        _paintLabel(canvas, size, item, dimmed: false, emphasized: false);
      }
      return;
    }
    for (final item in edges) {
      if (!_isConnected(item)) {
        _paintLabel(canvas, size, item, dimmed: true, emphasized: false);
      }
    }
    for (final item in edges) {
      if (_isConnected(item)) {
        _paintLabel(canvas, size, item, dimmed: false, emphasized: true);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EdgeLabelPainter oldDelegate) =>
      !identical(oldDelegate.edges, edges) || oldDelegate.focusedNodeId != focusedNodeId;
}

class _ActiveDotFlowPainter extends CustomPainter {
  final List<_ActiveDotTrack> tracks;
  final Animation<double> animation;
  final String? focusedNodeId;

  _ActiveDotFlowPainter({
    required this.tracks,
    required this.animation,
    this.focusedNodeId,
  }) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    const dotSpacing = 11.0;
    final shift = animation.value * dotSpacing;

    for (final track in tracks) {
      final dimmed = focusedNodeId != null && track.startId != focusedNodeId && track.endId != focusedNodeId;
      final glowPaint = Paint()
        ..color = track.color.withValues(alpha: dimmed ? 0.04 : 0.28)
        ..style = PaintingStyle.fill;
      final corePaint = Paint()
        ..color = track.color.withValues(alpha: dimmed ? 0.14 : 1.0)
        ..style = PaintingStyle.fill;

      var segIdx = 0;
      final maxD = track.totalLength - 4.0;
      for (double d = shift; d <= maxD; d += dotSpacing) {
        while (segIdx + 1 < track.cumLengths.length - 1 && track.cumLengths[segIdx + 1] < d) {
          segIdx++;
        }
        final d0 = track.cumLengths[segIdx];
        final d1 = track.cumLengths[segIdx + 1];
        final span = d1 - d0;
        final t = span > 0.0001 ? ((d - d0) / span).clamp(0.0, 1.0) : 0.0;
        final pos = Offset.lerp(track.points[segIdx], track.points[segIdx + 1], t)!;
        canvas.drawCircle(pos, 4.4, glowPaint);
        canvas.drawCircle(pos, 2.2, corePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ActiveDotFlowPainter oldDelegate) =>
      !identical(oldDelegate.tracks, tracks) ||
      oldDelegate.animation != animation ||
      oldDelegate.focusedNodeId != focusedNodeId;
}

class _EdgeScrollButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _EdgeScrollButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppTheme.surfaceElevated.withValues(alpha: 0.92),
        shape: CircleBorder(side: BorderSide(color: AppTheme.borderBright)),
        elevation: 6,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _DagKanbanBoard extends StatefulWidget {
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
  State<_DagKanbanBoard> createState() => _DagKanbanBoardState();
}

class _DagKanbanBoardState extends State<_DagKanbanBoard> {
  final ScrollController _hScrollCtrl = ScrollController();

  @override
  void dispose() {
    _hScrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const columns = ['todo', 'ready', 'in_progress', 'blocked', 'done'];
    return ScrollConfiguration(
      behavior: const _HorizontalDragScrollBehavior(),
      child: Scrollbar(
        controller: _hScrollCtrl,
        thumbVisibility: true,
        trackVisibility: true,
        interactive: true,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        child: ListView(
          controller: _hScrollCtrl,
          primary: false,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          children: [
            for (final col in columns)
              Builder(
                builder: (context) {
                  final colColor = AppTheme.dagStatusColor(col);
                  final colNodes = widget.nodes.where((x) => x.kind != 'goal' && x.status == col).toList();
                  final colW = math.min(266.0, math.max(220.0, MediaQuery.sizeOf(context).width - 44.0));
                  return Container(
                    width: colW,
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
                                    color: n.id == widget.selectedId ? AppTheme.accent : colColor,
                                    selected: n.id == widget.selectedId,
                                    borderRadius: 12,
                                    child: HoverCard(
                                      accentColor: colColor,
                                      highlighted: n.id == widget.selectedId,
                                      borderRadius: 12,
                                      padding: const EdgeInsets.all(11),
                                      onTap: () => widget.onSelect(n.id),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          if (widget.taskGoalTitles[n.id] != null) ...[
                                            StatusBadge(
                                              label: widget.taskGoalTitles[n.id]!,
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
        ),
      ),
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
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (node.description.isNotEmpty) ...[
                    Text(node.description, style: const TextStyle(fontSize: 13, color: Colors.white70)),
                    const SizedBox(height: 12),
                  ],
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
                      Builder(builder: (context) {
                        final style = _dagEdgeStyle(e.relation);
                        return Row(
                          children: [
                            StatusBadge(label: style.label, color: style.color),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                e.fromNodeId == node.id ? '-> ${titleOf(e.toNodeId)}' : '<- ${titleOf(e.fromNodeId)}',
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
                        );
                      }),
                    const Divider(height: 16),
                  ],
                  const Text('Work Logs', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  ref.watch(workLogsProvider((projectId: projectId, nodeId: node.id))).when(
                        loading: () => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        error: (e, _) => Text('Error: $e', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                        data: (logs) {
                          if (logs.isEmpty) {
                            return const Text('No work logs yet.', style: TextStyle(fontSize: 12, color: Colors.white38));
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var idx = 0; idx < logs.length; idx++) ...[
                                if (idx > 0) const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(8)),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${logs[idx].kind} · @${logs[idx].roleSlug.isEmpty ? "human" : logs[idx].roleSlug}', style: const TextStyle(fontSize: 11, color: Colors.white54)),
                                      const SizedBox(height: 4),
                                      Text(logs[idx].content, style: const TextStyle(fontSize: 12)),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                ],
              ),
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
      child: Stack(
        children: [
          RepaintBoundary(child: widget.child),
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _DashedRRectPainter(
                    animation: _controller!,
                    color: widget.color,
                    strokeWidth: widget.selected ? 2.6 : 2.1,
                    borderRadius: widget.borderRadius,
                  ),
                ),
              ),
            ),
          ),
        ],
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
    if (size.width <= strokeWidth || size.height <= strokeWidth) return;

    const dashLen = 8.0;
    const gapLen = 5.0;
    const period = dashLen + gapLen;

    final left = strokeWidth * 0.5;
    final top = strokeWidth * 0.5;
    final w = size.width - strokeWidth;
    final h = size.height - strokeWidth;
    final right = left + w;
    final bottom = top + h;
    final r = math.max(0.0, math.min(borderRadius - strokeWidth * 0.5, math.min(w, h) * 0.5));

    final topLen = math.max(0.0, w - 2 * r);
    final sideLen = math.max(0.0, h - 2 * r);
    final arcLen = r > 0 ? math.pi * 0.5 * r : 0.0;
    final totalLen = 2 * topLen + 2 * sideLen + 4 * arcLen;
    if (totalLen <= 0) return;

    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final shift = animation.value * period;

    void drawLineSeg(double segStart, double segLen, Offset a, Offset b) {
      if (segLen <= 0.0) return;
      final segEnd = segStart + segLen;
      final firstK = ((segStart - dashLen - shift) / period).floor();
      for (var k = firstK; ; k++) {
        final d0 = k * period + shift;
        if (d0 >= segEnd) break;
        final s = math.max(segStart, d0);
        final e = math.min(segEnd, d0 + dashLen);
        if (e > s) {
          final t0 = (s - segStart) / segLen;
          final t1 = (e - segStart) / segLen;
          canvas.drawLine(Offset.lerp(a, b, t0)!, Offset.lerp(a, b, t1)!, paint);
        }
      }
    }

    void drawArcSeg(double segStart, double segLen, Rect oval, double startAngle) {
      if (segLen <= 0.0 || r <= 0.0) return;
      final segEnd = segStart + segLen;
      final firstK = ((segStart - dashLen - shift) / period).floor();
      for (var k = firstK; ; k++) {
        final d0 = k * period + shift;
        if (d0 >= segEnd) break;
        final s = math.max(segStart, d0);
        final e = math.min(segEnd, d0 + dashLen);
        if (e > s) {
          final a0 = startAngle + (math.pi * 0.5) * ((s - segStart) / segLen);
          final sweep = (math.pi * 0.5) * ((e - s) / segLen);
          canvas.drawArc(oval, a0, sweep, false, paint);
        }
      }
    }

    var cursor = 0.0;
    // Top
    drawLineSeg(cursor, topLen, Offset(left + r, top), Offset(right - r, top));
    cursor += topLen;
    // Top-right corner
    drawArcSeg(cursor, arcLen, Rect.fromCircle(center: Offset(right - r, top + r), radius: r), -math.pi * 0.5);
    cursor += arcLen;
    // Right
    drawLineSeg(cursor, sideLen, Offset(right, top + r), Offset(right, bottom - r));
    cursor += sideLen;
    // Bottom-right corner
    drawArcSeg(cursor, arcLen, Rect.fromCircle(center: Offset(right - r, bottom - r), radius: r), 0.0);
    cursor += arcLen;
    // Bottom
    drawLineSeg(cursor, topLen, Offset(right - r, bottom), Offset(left + r, bottom));
    cursor += topLen;
    // Bottom-left corner
    drawArcSeg(cursor, arcLen, Rect.fromCircle(center: Offset(left + r, bottom - r), radius: r), math.pi * 0.5);
    cursor += arcLen;
    // Left
    drawLineSeg(cursor, sideLen, Offset(left, bottom - r), Offset(left, top + r));
    cursor += sideLen;
    // Top-left corner
    drawArcSeg(cursor, arcLen, Rect.fromCircle(center: Offset(left + r, top + r), radius: r), math.pi);
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth || oldDelegate.borderRadius != borderRadius;
}
