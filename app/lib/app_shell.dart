import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/models.dart';
import 'core/providers.dart';
import 'core/sse_client.dart';
import 'core/theme.dart';
import 'features/activity/activity_view.dart';
import 'features/blackboard/blackboard_view.dart';
import 'features/dag/dag_view.dart';
import 'features/knowledge/knowledge_view.dart';
import 'features/roles/roles_view.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  int _tabIndex = 0;
  final ProjectEventStream _sse = ProjectEventStream();
  String? _connectedProjectId;
  Timer? _fallbackTimer;

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    _sse.dispose();
    super.dispose();
  }

  void _syncSSE(String? projectId) {
    if (projectId == _connectedProjectId) return;
    _connectedProjectId = projectId;
    _fallbackTimer?.cancel();
    _sse.dispose();
    if (projectId == null) {
      Future.microtask(() => ref.read(sseConnectedProvider.notifier).setConnected(false));
      return;
    }
    final base = ref.read(apiClientProvider).baseUrl;
    _sse.connect(
      '$base/api/v1/projects/$projectId/events',
      (eventName, data) => invalidateProjectData(ref),
      (connected) {
        Future.microtask(() {
          if (mounted) {
            ref.read(sseConnectedProvider.notifier).setConnected(connected);
          }
        });
      },
    );
    _fallbackTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (mounted && !ref.read(sseConnectedProvider)) {
        invalidateProjectData(ref);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsProvider);
    final selectedId = ref.watch(selectedProjectIdProvider);
    final sseConnected = ref.watch(sseConnectedProvider);
    final humanInbox = ref.watch(humanInboxProvider).asData?.value ?? [];
    final unreadCount = humanInbox.where((m) => m.status == 'unread').length;

    ref.listen<AsyncValue<List<Project>>>(projectsProvider, (_, next) {
      final list = next.asData?.value;
      if (list != null && list.isNotEmpty && ref.read(selectedProjectIdProvider) == null) {
        ref.read(selectedProjectIdProvider.notifier).select(list.first.id);
      }
    });

    final projects = projectsAsync.asData?.value ?? [];
    final activeProjectId = (selectedId != null && projects.any((p) => p.id == selectedId))
        ? selectedId
        : (projects.isNotEmpty ? projects.first.id : null);

    if (activeProjectId != null && activeProjectId != selectedId) {
      Future.microtask(() => ref.read(selectedProjectIdProvider.notifier).select(activeProjectId));
    }
    _syncSSE(activeProjectId);

    const views = [
      RolesView(),
      BlackboardView(),
      DagView(),
      KnowledgeView(),
      ActivityView(),
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        elevation: 0,
        titleSpacing: 16,
        title: Row(
          children: [
            const Icon(Icons.hub, color: AppTheme.accent),
            const SizedBox(width: 10),
            const Text('dub-namattara', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            const SizedBox(width: 20),
            if (projects.isNotEmpty)
              DropdownButton<String>(
                value: activeProjectId,
                underline: const SizedBox.shrink(),
                items: [
                  for (final p in projects) DropdownMenuItem(value: p.id, child: Text('${p.name} (${p.slug})')),
                ],
                onChanged: (v) {
                  if (v != null) {
                    ref.read(selectedProjectIdProvider.notifier).select(v);
                  }
                },
              ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () => _showCreateProjectDialog(context),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('New Project'),
            ),
            const Spacer(),
            StatusBadge(
              label: sseConnected ? 'LIVE SSE' : 'POLLING',
              color: sseConnected ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
            ),
            const SizedBox(width: 12),
            if (unreadCount > 0)
              ActionChip(
                avatar: const Icon(Icons.notifications_active, size: 16, color: Color(0xFFEC4899)),
                label: Text('@human ($unreadCount)'),
                onPressed: () => setState(() => _tabIndex = 1),
              ),
          ],
        ),
      ),
      body: Row(
        children: [
          NavigationRail(
            backgroundColor: AppTheme.surface,
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            labelType: NavigationRailLabelType.all,
            destinations: [
              const NavigationRailDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: Text('Roles')),
              NavigationRailDestination(
                icon: Badge(isLabelVisible: unreadCount > 0, label: Text('$unreadCount'), child: const Icon(Icons.forum_outlined)),
                selectedIcon: const Icon(Icons.forum),
                label: const Text('Blackboard'),
              ),
              const NavigationRailDestination(icon: Icon(Icons.account_tree_outlined), selectedIcon: Icon(Icons.account_tree), label: Text('DAG')),
              const NavigationRailDestination(icon: Icon(Icons.psychology_outlined), selectedIcon: Icon(Icons.psychology), label: Text('Knowledge')),
              const NavigationRailDestination(icon: Icon(Icons.bolt_outlined), selectedIcon: Icon(Icons.bolt), label: Text('Activity')),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: projectsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Failed to connect to server: $e')),
              data: (list) {
                if (list.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('No projects yet.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        const Text('Create your first multi-agent workspace to get started.', style: TextStyle(color: Colors.white60)),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => _showCreateProjectDialog(context),
                          icon: const Icon(Icons.add),
                          label: const Text('Create Project'),
                        ),
                      ],
                    ),
                  );
                }
                return views[_tabIndex];
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCreateProjectDialog(BuildContext context) async {
    final slugCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Project'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: slugCtrl, decoration: const InputDecoration(labelText: 'Slug (e.g. my-app)')),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 10),
              TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok == true && (slugCtrl.text.trim().isNotEmpty || nameCtrl.text.trim().isNotEmpty)) {
      final p = await ref.read(apiClientProvider).createProject(
            slugCtrl.text.trim(),
            nameCtrl.text.trim(),
            descCtrl.text.trim(),
          );
      ref.invalidate(projectsProvider);
      ref.read(selectedProjectIdProvider.notifier).select(p.id);
    }
  }
}
