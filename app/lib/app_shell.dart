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
import 'features/projects/project_hub_dialog.dart';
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
  Timer? _sseDebounceTimer;

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    _sseDebounceTimer?.cancel();
    _sse.dispose();
    super.dispose();
  }

  void _scheduleSSERefresh([String? eventName]) {
    if (_sseDebounceTimer?.isActive ?? false) return;
    _sseDebounceTimer = Timer(const Duration(milliseconds: 300), () {
      _sseDebounceTimer = null;
      if (mounted) {
        invalidateProjectData(ref);
      }
    });
  }

  void _syncSSE(String? projectId) {
    if (projectId == _connectedProjectId) return;
    _connectedProjectId = projectId;
    _fallbackTimer?.cancel();
    _sseDebounceTimer?.cancel();
    _sse.dispose();
    if (projectId == null) {
      Future.microtask(() => ref.read(sseConnectedProvider.notifier).setConnected(false));
      return;
    }
    final base = ref.read(apiClientProvider).baseUrl;
    _sse.connect(
      '$base/api/v1/projects/$projectId/events',
      (eventName, data) => _scheduleSSERefresh(eventName),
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
    final roles = ref.watch(rolesProvider).asData?.value ?? const <Role>[];
    final activeSessions = roles.fold<int>(0, (sum, r) => sum + r.sessions.length);
    final dagNodes = ref.watch(dagProvider).asData?.value.nodes ?? const <DAGNode>[];
    final activeTasks = dagNodes.where((n) => n.kind != 'goal' && (n.status == 'in_progress' || n.status == 'ready')).length;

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
    final activeProject = activeProjectId == null
        ? null
        : projects.cast<Project?>().firstWhere((p) => p?.id == activeProjectId, orElse: () => null);

    if (activeProjectId != null && activeProjectId != selectedId) {
      Future.microtask(() => ref.read(selectedProjectIdProvider.notifier).select(activeProjectId));
    }
    _syncSSE(activeProjectId);

    const views = [
      RolesView(key: ValueKey('view_roles')),
      BlackboardView(key: ValueKey('view_blackboard')),
      DagView(key: ValueKey('view_dag')),
      KnowledgeView(key: ValueKey('view_knowledge')),
      ActivityView(key: ValueKey('view_activity')),
    ];

    final isMobile = AppLayout.isMobile(context);

    Widget buildHumanUnreadPill({bool compact = false}) => InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: () => setState(() => _tabIndex = 1),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11, vertical: compact ? 4 : 5),
            decoration: BoxDecoration(
              color: const Color(0xFFEC4899).withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0xFFEC4899).withValues(alpha: 0.7)),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFEC4899).withValues(alpha: 0.2),
                  blurRadius: 12,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const PulsingDot(color: Color(0xFFEC4899), size: 7, animate: true),
                const SizedBox(width: 5),
                Text(
                  compact ? '@$unreadCount' : '@human ($unreadCount)',
                  style: TextStyle(
                    fontSize: compact ? 11 : 11.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFFF472B6),
                  ),
                ),
              ],
            ),
          ),
        );

    Widget buildSseBadge() => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: (sseConnected ? AppTheme.emerald : AppTheme.amber).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: (sseConnected ? AppTheme.emerald : AppTheme.amber).withValues(alpha: 0.45),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PulsingDot(
                color: sseConnected ? AppTheme.emerald : AppTheme.amber,
                size: 7,
                animate: sseConnected,
              ),
              const SizedBox(width: 6),
              Text(
                sseConnected ? 'LIVE SSE' : 'POLLING',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: sseConnected ? AppTheme.emerald : AppTheme.amber,
                ),
              ),
            ],
          ),
        );

    Future<void> toggleAutopilot() async {
      if (activeProject == null) return;
      final next = !activeProject.autopilot;
      try {
        await ref.read(apiClientProvider).setProjectAutopilot(activeProject.id, next);
        ref.invalidate(projectsProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                next
                    ? 'Autopilot ON — @chief also monitors @human inbox'
                    : 'Supervised mode — @chief acts on delegation only',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to toggle autopilot: $e')),
          );
        }
      }
    }

    Widget buildNavBadgeIcon(IconData icon, int count, Color color) {
      if (count <= 0) return Icon(icon);
      return Badge(
        backgroundColor: color,
        textColor: Colors.black,
        label: Text(
          count > 99 ? '99+' : '$count',
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700),
        ),
        child: Icon(icon),
      );
    }

    return Scaffold(
      bottomNavigationBar: isMobile
          ? SafeArea(
              top: false,
              child: Container(
                decoration: const BoxDecoration(
                  color: AppTheme.surface,
                  border: Border(top: BorderSide(color: AppTheme.border)),
                ),
                child: NavigationBar(
                  height: 62,
                  backgroundColor: AppTheme.surface,
                  indicatorColor: AppTheme.gold.withValues(alpha: 0.16),
                  selectedIndex: _tabIndex,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
                  destinations: [
                    NavigationDestination(
                      icon: buildNavBadgeIcon(Icons.groups_outlined, activeSessions, AppTheme.emerald),
                      selectedIcon: buildNavBadgeIcon(Icons.groups, activeSessions, AppTheme.emerald),
                      label: 'Roles',
                    ),
                    NavigationDestination(
                      icon: buildNavBadgeIcon(Icons.forum_outlined, unreadCount, const Color(0xFFEC4899)),
                      selectedIcon: buildNavBadgeIcon(Icons.forum, unreadCount, const Color(0xFFEC4899)),
                      label: 'Board',
                    ),
                    NavigationDestination(
                      icon: buildNavBadgeIcon(Icons.account_tree_outlined, activeTasks, AppTheme.cyan),
                      selectedIcon: buildNavBadgeIcon(Icons.account_tree, activeTasks, AppTheme.cyan),
                      label: 'DAG',
                    ),
                    const NavigationDestination(
                      icon: Icon(Icons.psychology_outlined),
                      selectedIcon: Icon(Icons.psychology),
                      label: 'Graph',
                    ),
                    const NavigationDestination(
                      icon: Icon(Icons.bolt_outlined),
                      selectedIcon: Icon(Icons.bolt),
                      label: 'Activity',
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: Column(
        children: [
          // Top Command Bar
          if (isMobile)
            SafeArea(
              bottom: false,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF101624), AppTheme.surface],
                  ),
                  border: Border(bottom: BorderSide(color: AppTheme.border)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                      child: Row(
                        children: [
                          const TabletEmblem(size: 26),
                          const SizedBox(width: 8),
                          Expanded(
                            child: activeProject != null
                                ? _ProjectSwitcherButton(
                                    activeProject: activeProject,
                                    projects: projects,
                                    compact: true,
                                    onTap: () => _showProjectHubDialog(context, activeProject.id),
                                  )
                                : const Text(
                                    'dub-namattara',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: -0.3),
                                  ),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 34,
                            height: 34,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                              ),
                              onPressed: () => _showCreateProjectDialog(context),
                              child: const Tooltip(
                                message: 'New Project',
                                child: Icon(Icons.add, size: 17),
                              ),
                            ),
                          ),
                          if (unreadCount > 0) ...[
                            const SizedBox(width: 6),
                            buildHumanUnreadPill(compact: true),
                          ],
                        ],
                      ),
                    ),
                    if (activeProject != null)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: Row(
                          children: [
                            _AutopilotTogglePill(
                              autopilot: activeProject.autopilot,
                              onToggle: toggleAutopilot,
                            ),
                            const SizedBox(width: 6),
                            MetricPill(
                              label: 'online',
                              value: '$activeSessions',
                              color: activeSessions > 0 ? AppTheme.emerald : const Color(0xFF94A3B8),
                              pulse: activeSessions > 0,
                            ),
                            const SizedBox(width: 6),
                            buildSseBadge(),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            )
          else
            Container(
              height: 60,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF101624), AppTheme.surface],
                ),
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: Row(
                children: [
                  const TabletEmblem(size: 32),
                  const SizedBox(width: 11),
                  const Text(
                    'dub-namattara',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: -0.3),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.gold.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.gold.withValues(alpha: 0.35)),
                    ),
                    child: const Text(
                      '운명의 서판',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppTheme.gold),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Text('/', style: TextStyle(color: Colors.white24, fontSize: 18)),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        if (activeProject != null) ...[
                          Flexible(
                            child: _ProjectSwitcherButton(
                              activeProject: activeProject,
                              projects: projects,
                              onTap: () => _showProjectHubDialog(context, activeProject.id),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        SizedBox(
                          height: 36,
                          child: OutlinedButton.icon(
                            onPressed: () => _showCreateProjectDialog(context),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('New Project', style: TextStyle(fontSize: 12.5)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (activeProject != null) ...[
                    _AutopilotTogglePill(
                      autopilot: activeProject.autopilot,
                      onToggle: toggleAutopilot,
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (activeProjectId != null) ...[
                    MetricPill(
                      label: 'online',
                      value: '$activeSessions',
                      color: activeSessions > 0 ? AppTheme.emerald : const Color(0xFF94A3B8),
                      pulse: activeSessions > 0,
                    ),
                    const SizedBox(width: 8),
                  ],
                  buildSseBadge(),
                  if (unreadCount > 0) ...[
                    const SizedBox(width: 10),
                    buildHumanUnreadPill(),
                  ],
                ],
              ),
            ),
          // Main Workspace
          Expanded(
            child: Row(
              children: [
                if (!isMobile)
                  // Custom Obsidian Navigation Sidebar
                  Container(
                    width: 92,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [AppTheme.surface, Color(0xFF0A0D15)],
                      ),
                      border: Border(right: BorderSide(color: AppTheme.border)),
                    ),
                    child: Column(
                      children: [
                        const SizedBox(height: 12),
                        _NavRailItem(
                          icon: Icons.groups_outlined,
                          selectedIcon: Icons.groups,
                          label: 'Roles',
                          selected: _tabIndex == 0,
                          badgeCount: activeSessions,
                          badgeColor: AppTheme.emerald,
                          onTap: () => setState(() => _tabIndex = 0),
                        ),
                        _NavRailItem(
                          icon: Icons.forum_outlined,
                          selectedIcon: Icons.forum,
                          label: 'Blackboard',
                          selected: _tabIndex == 1,
                          badgeCount: unreadCount,
                          badgeColor: const Color(0xFFEC4899),
                          onTap: () => setState(() => _tabIndex = 1),
                        ),
                        _NavRailItem(
                          icon: Icons.account_tree_outlined,
                          selectedIcon: Icons.account_tree,
                          label: 'DAG',
                          selected: _tabIndex == 2,
                          badgeCount: activeTasks,
                          badgeColor: AppTheme.cyan,
                          onTap: () => setState(() => _tabIndex = 2),
                        ),
                        _NavRailItem(
                          icon: Icons.psychology_outlined,
                          selectedIcon: Icons.psychology,
                          label: 'Knowledge',
                          selected: _tabIndex == 3,
                          onTap: () => setState(() => _tabIndex = 3),
                        ),
                        _NavRailItem(
                          icon: Icons.bolt_outlined,
                          selectedIcon: Icons.bolt,
                          label: 'Activity',
                          selected: _tabIndex == 4,
                          onTap: () => setState(() => _tabIndex = 4),
                        ),
                        const Spacer(),
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceElevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Text(
                            'MCP v1',
                            style: AppTheme.monoStyle.copyWith(fontSize: 10, color: Colors.white38),
                          ),
                        ),
                      ],
                    ),
                  ),
                // Ambient Stage
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: const Alignment(-0.85, -0.9),
                              radius: 1.2,
                              colors: [
                                AppTheme.gold.withValues(alpha: 0.045),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: const Alignment(0.9, 0.9),
                              radius: 1.1,
                              colors: [
                                AppTheme.accent.withValues(alpha: 0.055),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                      projectsAsync.when(
                        loading: () => const Center(child: CircularProgressIndicator()),
                        error: (e, _) => EmptyStatePanel(
                          icon: Icons.cloud_off_outlined,
                          title: 'Server Connection Failed',
                          subtitle: '$e',
                        ),
                        data: (list) {
                          if (list.isEmpty) {
                            return EmptyStatePanel(
                              icon: Icons.auto_awesome,
                              title: 'No projects yet.',
                              subtitle: 'Create your first multi-agent workspace on the Tablet of Destinies.',
                              action: FilledButton.icon(
                                onPressed: () => _showCreateProjectDialog(context),
                                icon: const Icon(Icons.add),
                                label: const Text('Create Project'),
                              ),
                            );
                          }
                          return AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeIn,
                            child: views[_tabIndex],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showProjectHubDialog(BuildContext context, String? selectedProjectId) async {
    ref.invalidate(projectsProvider);
    await showDialog<void>(
      context: context,
      builder: (_) => ProjectHubDialog(
        selectedProjectId: selectedProjectId,
        onSelectProject: (id) => ref.read(selectedProjectIdProvider.notifier).select(id),
        onCreateProject: () => _showCreateProjectDialog(context),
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
        title: const Row(
          children: [
            TabletEmblem(size: 24),
            SizedBox(width: 10),
            Text('New Project'),
          ],
        ),
        content: SizedBox(
          width: AppLayout.dialogWidth(ctx, 400),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: slugCtrl, decoration: const InputDecoration(labelText: 'Slug (e.g. my-app)')),
                const SizedBox(height: 12),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Name')),
                const SizedBox(height: 12),
                TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description')),
              ],
            ),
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

class _ProjectSwitcherButton extends StatelessWidget {
  final Project activeProject;
  final List<Project> projects;
  final VoidCallback onTap;
  final bool compact;

  const _ProjectSwitcherButton({
    required this.activeProject,
    required this.projects,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final otherLiveProjects = projects.where((p) => p.id != activeProject.id && p.isLive).toList();
    final otherActiveRoles = otherLiveProjects.fold<int>(0, (sum, p) => sum + p.activeRoles);
    final otherTooltip = otherLiveProjects
        .map((p) => '@${p.slug}: ${p.activeRoles > 0 ? '${p.activeRoles} role(s)' : 'tmux'}')
        .join('\n');

    final nameText = Text(
      compact ? activeProject.name : '${activeProject.name} (${activeProject.slug})',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: compact ? 12.5 : 13, fontWeight: FontWeight.w600, color: Colors.white),
    );

    return Tooltip(
      message: otherLiveProjects.isEmpty
          ? 'Open Project Hub to switch workspace & view connected roles'
          : 'Open Project Hub — other live projects:\n$otherTooltip',
      child: Material(
        color: AppTheme.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppTheme.borderBright),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 11),
            child: Row(
              mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
              children: [
                const Icon(Icons.layers_outlined, size: 15, color: AppTheme.cyan),
                const SizedBox(width: 7),
                if (compact)
                  Expanded(child: nameText)
                else
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 230),
                      child: nameText,
                    ),
                  ),
                if (activeProject.activeRoles > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.emerald.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(color: AppTheme.emerald, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${activeProject.activeRoles}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.emerald,
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else if (activeProject.tmuxRunning) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.cyan.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.45)),
                    ),
                    child: const Text(
                      'tmux',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.cyan),
                    ),
                  ),
                ],
                if (!compact && otherLiveProjects.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.cyan.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      otherActiveRoles > 0 ? '+$otherActiveRoles active' : '+${otherLiveProjects.length} tmux',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.cyan),
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                const Icon(Icons.unfold_more, size: 16, color: Colors.white54),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AutopilotTogglePill extends StatelessWidget {
  final bool autopilot;
  final VoidCallback onToggle;

  const _AutopilotTogglePill({required this.autopilot, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final color = autopilot ? AppTheme.gold : const Color(0xFF94A3B8);
    return Tooltip(
      message: autopilot
          ? 'Autopilot ON: @chief monitors @human inbox too. Click for Supervised mode.'
          : 'Supervised mode: @chief acts on delegation. Click to enable Autopilot.',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onToggle,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: autopilot ? AppTheme.gold.withValues(alpha: 0.16) : AppTheme.bg.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: autopilot ? AppTheme.gold.withValues(alpha: 0.65) : AppTheme.borderBright,
            ),
            boxShadow: [
              if (autopilot)
                BoxShadow(
                  color: AppTheme.gold.withValues(alpha: 0.16),
                  blurRadius: 10,
                ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (autopilot)
                const PulsingDot(color: AppTheme.gold, size: 7, animate: true)
              else
                Icon(Icons.shield_outlined, size: 13, color: color),
              const SizedBox(width: 6),
              Text(
                autopilot ? 'AUTOPILOT' : 'SUPERVISED',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavRailItem extends StatefulWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final int badgeCount;
  final Color? badgeColor;
  final VoidCallback onTap;

  const _NavRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    this.badgeCount = 0,
    this.badgeColor,
    required this.onTap,
  });

  @override
  State<_NavRailItem> createState() => _NavRailItemState();
}

class _NavRailItemState extends State<_NavRailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final badgeCol = widget.badgeColor ?? AppTheme.accent;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: widget.selected
                  ? AppTheme.accent.withValues(alpha: 0.16)
                  : (_hovered ? Colors.white.withValues(alpha: 0.04) : Colors.transparent),
              border: Border.all(
                color: widget.selected
                    ? AppTheme.accent.withValues(alpha: 0.45)
                    : Colors.transparent,
              ),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (widget.selected)
                  Positioned(
                    left: 0,
                    top: 6,
                    bottom: 6,
                    child: Container(
                      width: 3,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [AppTheme.gold, AppTheme.accent],
                        ),
                      ),
                    ),
                  ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            widget.selected ? widget.selectedIcon : widget.icon,
                            size: 22,
                            color: widget.selected
                                ? Colors.white
                                : (_hovered ? Colors.white70 : Colors.white54),
                          ),
                          if (widget.badgeCount > 0)
                            Positioned(
                              right: -10,
                              top: -5,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: badgeCol,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: AppTheme.surface, width: 1.5),
                                ),
                                child: Text(
                                  '${widget.badgeCount}',
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                          color: widget.selected ? Colors.white : Colors.white60,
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
}
