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

class _KnowledgeGraphCanvas extends StatelessWidget {
  final KnowledgeGraphData data;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  const _KnowledgeGraphCanvas({required this.data, required this.selectedId, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final positions = <String, Offset>{};
    final count = data.nodes.length;
    final cols = math.max(2, math.sqrt(count).ceil());
    for (var i = 0; i < count; i++) {
      final row = i ~/ cols;
      final col = i % cols;
      final offsetShift = (row % 2 == 1) ? 90.0 : 0.0;
      positions[data.nodes[i].id] = Offset(60.0 + col * 260.0 + offsetShift, 60.0 + row * 170.0);
    }
    final width = math.max(900.0, cols * 280.0 + 180.0);
    final height = math.max(600.0, ((count / cols).ceil()) * 190.0 + 120.0);

    return InteractiveViewer(
      constrained: false,
      boundaryMargin: const EdgeInsets.all(200),
      minScale: 0.4,
      maxScale: 2.0,
      child: SizedBox(
        width: width,
        height: height,
        child: DotGridBackground(
          dotColor: Colors.white.withValues(alpha: 0.045),
          child: Stack(
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  size: Size(width, height),
                  painter: _KnowledgeEdgePainter(edges: data.edges, positions: positions),
                ),
              ),
              for (final n in data.nodes)
                Positioned(
                  left: positions[n.id]!.dx,
                  top: positions[n.id]!.dy,
                  child: GestureDetector(
                    onTap: () => onSelect(n.id),
                    child: Opacity(
                      opacity: n.status == 'superseded' ? 0.55 : 1.0,
                      child: Container(
                        width: 222,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF161F33), AppTheme.surfaceElevated],
                          ),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: n.id == selectedId
                                ? AppTheme.gold
                                : AppTheme.knowledgeStatusColor(n.status).withValues(alpha: 0.7),
                            width: n.id == selectedId ? 2.2 : 1.2,
                          ),
                          boxShadow: [
                            if (n.id == selectedId)
                              BoxShadow(
                                color: AppTheme.gold.withValues(alpha: 0.22),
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
                                color: n.scope == 'project' ? AppTheme.cyan : const Color(0xFFA855F7),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(11),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      StatusBadge(
                                        label: n.kind,
                                        color: n.scope == 'project' ? AppTheme.cyan : const Color(0xFFA855F7),
                                      ),
                                      const Spacer(),
                                      StatusBadge(label: n.status, color: AppTheme.knowledgeStatusColor(n.status)),
                                    ],
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    n.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, height: 1.25),
                                  ),
                                  const SizedBox(height: 6),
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
                                          'v${n.revision}',
                                          style: AppTheme.monoStyle.copyWith(fontSize: 10, color: AppTheme.gold),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          '@${n.ownerRoleSlug.isEmpty ? "project" : n.ownerRoleSlug}',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 11, color: Colors.white54),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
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
}

class _KnowledgeEdgePainter extends CustomPainter {
  final List<KnowledgeEdge> edges;
  final Map<String, Offset> positions;
  _KnowledgeEdgePainter({required this.edges, required this.positions});

  @override
  void paint(Canvas canvas, Size size) {
    final glowPaint = Paint()
      ..color = AppTheme.accent.withValues(alpha: 0.16)
      ..strokeWidth = 5.0
      ..style = PaintingStyle.stroke;

    final paint = Paint()
      ..color = AppTheme.accent.withValues(alpha: 0.58)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;

    for (final e in edges) {
      final a = positions[e.fromId];
      final b = positions[e.toId];
      if (a == null || b == null) continue;
      final p1 = a + const Offset(111, 52);
      final p2 = b + const Offset(111, 52);
      canvas.drawLine(p1, p2, glowPaint);
      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _KnowledgeEdgePainter oldDelegate) =>
      oldDelegate.edges != edges || oldDelegate.positions != positions;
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
