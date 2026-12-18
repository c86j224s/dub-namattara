import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class ProjectHubDialog extends ConsumerStatefulWidget {
  final String? selectedProjectId;
  final ValueChanged<String> onSelectProject;
  final VoidCallback onCreateProject;

  const ProjectHubDialog({
    super.key,
    required this.selectedProjectId,
    required this.onSelectProject,
    required this.onCreateProject,
  });

  @override
  ConsumerState<ProjectHubDialog> createState() => _ProjectHubDialogState();
}

class _ProjectHubDialogState extends ConsumerState<ProjectHubDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _connectedOnly = false;
  final Set<String> _busyProjectIds = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Project> _sortAndFilter(List<Project> all) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = all.where((p) {
      if (_connectedOnly && !p.isLive) return false;
      if (q.isEmpty) return true;
      if (p.name.toLowerCase().contains(q) ||
          p.slug.toLowerCase().contains(q) ||
          p.description.toLowerCase().contains(q) ||
          p.rootPath.toLowerCase().contains(q)) {
        return true;
      }
      return p.connectedRoleSlugs.any((slug) => slug.toLowerCase().contains(q));
    }).toList();

    int liveTier(Project p) {
      if (p.activeRoles > 0) return 2;
      if (p.tmuxRunning) return 1;
      return 0;
    }

    filtered.sort((a, b) {
      final tierCmp = liveTier(b).compareTo(liveTier(a));
      if (tierCmp != 0) return tierCmp;

      final roleCmp = b.activeRoles.compareTo(a.activeRoles);
      if (roleCmp != 0) return roleCmp;

      final sessCmp = b.activeSessions.compareTo(a.activeSessions);
      if (sessCmp != 0) return sessCmp;

      final aSelected = a.id == widget.selectedProjectId ? 1 : 0;
      final bSelected = b.id == widget.selectedProjectId ? 1 : 0;
      if (bSelected != aSelected) return bSelected.compareTo(aSelected);

      return b.updatedAt.compareTo(a.updatedAt);
    });
    return filtered;
  }

  Future<void> _disconnectProject(Project p, {required bool stopTmux, bool force = true}) async {
    setState(() => _busyProjectIds.add(p.id));
    try {
      final detached = await ref.read(apiClientProvider).detachAllProjectSessions(
            p.id,
            stopTmux: stopTmux,
            force: force,
          );
      ref.invalidate(projectsProvider);
      if (p.id == widget.selectedProjectId) {
        invalidateProjectData(ref);
      }
      if (mounted) {
        final tmuxNote = stopTmux ? (force ? ' & stopped tmux' : ' & signaled tmux') : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Disconnected @${p.slug} (detached $detached session(s)$tmuxNote)'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to disconnect @${p.slug}: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busyProjectIds.remove(p.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsProvider);
    final projects = projectsAsync.asData?.value ?? const <Project>[];

    final totalProjects = projects.length;
    final liveProjects = projects.where((p) => p.isLive).length;
    final totalActiveRoles = projects.fold<int>(0, (sum, p) => sum + p.activeRoles);
    final visible = _sortAndFilter(projects);

    final isMobile = AppLayout.isMobile(context);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 24, vertical: isMobile ? 16 : 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840, maxHeight: 680),
        child: Padding(
          padding: EdgeInsets.all(isMobile ? 14 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  const TabletEmblem(size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Project Hub',
                          style: TextStyle(fontSize: isMobile ? 16 : 18, fontWeight: FontWeight.w800, letterSpacing: -0.3),
                        ),
                        if (!isMobile) ...[
                          const SizedBox(height: 2),
                          const Text(
                            'Switch workspace & monitor connected roles across all projects',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: Colors.white54),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Refresh connection status',
                    child: IconButton(
                      onPressed: () => ref.invalidate(projectsProvider),
                      icon: const Icon(Icons.refresh, size: 19),
                    ),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onCreateProject();
                    },
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(isMobile ? 'New' : 'New Project', style: const TextStyle(fontSize: 12.5)),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 19),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Summary badges
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _SummaryBadge(
                    label: '$totalProjects projects',
                    color: const Color(0xFF94A3B8),
                    icon: Icons.layers_outlined,
                  ),
                  _SummaryBadge(
                    label: '$liveProjects live',
                    color: liveProjects > 0 ? AppTheme.emerald : const Color(0xFF94A3B8),
                    icon: Icons.sensors,
                  ),
                  _SummaryBadge(
                    label: '$totalActiveRoles roles connected',
                    color: totalActiveRoles > 0 ? AppTheme.cyan : const Color(0xFF94A3B8),
                    icon: Icons.groups_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Search & Filter Bar
              if (isMobile) ...[
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Filter by name, slug, path, or @role...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _searchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text('All ($totalProjects)', style: const TextStyle(fontSize: 12)),
                      selected: !_connectedOnly,
                      onSelected: (_) => setState(() => _connectedOnly = false),
                    ),
                    ChoiceChip(
                      label: Text('Connected only ($liveProjects)', style: const TextStyle(fontSize: 12)),
                      selected: _connectedOnly,
                      onSelected: (_) => setState(() => _connectedOnly = true),
                    ),
                  ],
                ),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(fontSize: 13),
                        decoration: InputDecoration(
                          hintText: 'Filter by name, slug, path, or @role...',
                          prefixIcon: const Icon(Icons.search, size: 18),
                          suffixIcon: _searchCtrl.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear, size: 16),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {});
                                  },
                                ),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ChoiceChip(
                      label: Text('All ($totalProjects)', style: const TextStyle(fontSize: 12)),
                      selected: !_connectedOnly,
                      onSelected: (_) => setState(() => _connectedOnly = false),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      label: Text('Connected only ($liveProjects)', style: const TextStyle(fontSize: 12)),
                      selected: _connectedOnly,
                      onSelected: (_) => setState(() => _connectedOnly = true),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              // Project List
              Expanded(
                child: projectsAsync.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => EmptyStatePanel(
                    icon: Icons.cloud_off_outlined,
                    title: 'Failed to load projects',
                    subtitle: '$e',
                  ),
                  data: (_) {
                    if (visible.isEmpty) {
                      return EmptyStatePanel(
                        icon: _connectedOnly ? Icons.link_off : Icons.search_off,
                        title: _connectedOnly ? 'No connected projects' : 'No matching projects',
                        subtitle: _connectedOnly
                            ? 'No projects currently have active role sessions or running tmux windows.'
                            : 'Try another search query or create a new project.',
                        action: _connectedOnly
                            ? OutlinedButton(
                                onPressed: () => setState(() => _connectedOnly = false),
                                child: const Text('Show All Projects'),
                              )
                            : null,
                      );
                    }
                    return ListView.separated(
                      itemCount: visible.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (ctx, i) {
                        final p = visible[i];
                        final isSelected = p.id == widget.selectedProjectId;
                        final isBusy = _busyProjectIds.contains(p.id);
                        return _ProjectHubCard(
                          project: p,
                          isSelected: isSelected,
                          isBusy: isBusy,
                          onSelect: () {
                            widget.onSelectProject(p.id);
                            Navigator.of(context).pop();
                          },
                          onDisconnect: (stopTmux, force) =>
                              _disconnectProject(p, stopTmux: stopTmux, force: force),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData icon;

  const _SummaryBadge({
    required this.label,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }
}

class _ProjectHubCard extends StatelessWidget {
  final Project project;
  final bool isSelected;
  final bool isBusy;
  final VoidCallback onSelect;
  final void Function(bool stopTmux, bool force) onDisconnect;

  const _ProjectHubCard({
    required this.project,
    required this.isSelected,
    required this.isBusy,
    required this.onSelect,
    required this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = isSelected
        ? AppTheme.gold.withValues(alpha: 0.75)
        : (project.activeRoles > 0
            ? AppTheme.emerald.withValues(alpha: 0.45)
            : (project.tmuxRunning ? AppTheme.cyan.withValues(alpha: 0.35) : AppTheme.border));

    final statusColor = project.activeRoles > 0
        ? AppTheme.emerald
        : (project.tmuxRunning ? AppTheme.cyan : const Color(0xFF94A3B8));

    final String statusLabel;
    if (project.activeRoles > 0) {
      final base = '${project.activeRoles} ${project.activeRoles == 1 ? 'role' : 'roles'} connected';
      statusLabel = project.activeSessions > project.activeRoles
          ? '$base · ${project.activeSessions} sess'
          : base;
    } else if (project.tmuxRunning) {
      statusLabel = 'tmux (${project.tmuxActiveWindows}w) · 0 attached';
    } else {
      statusLabel = '0 connected';
    }

    return Material(
      color: isSelected ? AppTheme.cardHover : AppTheme.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: borderColor, width: isSelected ? 1.4 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: Name + slug + badges + connection status pill
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 7,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          project.name,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.bg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppTheme.borderBright),
                          ),
                          child: Text(
                            '@${project.slug}',
                            style: AppTheme.monoStyle.copyWith(fontSize: 11, color: Colors.white70),
                          ),
                        ),
                        if (isSelected)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.gold.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppTheme.gold.withValues(alpha: 0.6)),
                            ),
                            child: const Text(
                              'CURRENT',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gold,
                              ),
                            ),
                          ),
                        if (project.autopilot)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppTheme.accent.withValues(alpha: 0.55)),
                            ),
                            child: const Text(
                              'AUTOPILOT',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (project.description.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  project.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white60),
                ),
              ],
              if (project.rootPath.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.folder_outlined, size: 13, color: Colors.white38),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        project.rootPath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.monoStyle.copyWith(fontSize: 11, color: Colors.white54),
                      ),
                    ),
                  ],
                ),
              ],
              if (project.connectedRoleSlugs.isNotEmpty ||
                  project.tmuxRunning ||
                  project.humanUnread > 0 ||
                  project.activeSessions > 0) ...[
                const SizedBox(height: 10),
                Builder(
                  builder: (context) {
                    final chipsWrap = Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final slug in project.connectedRoleSlugs)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.emerald.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.45)),
                            ),
                            child: Text(
                              '@$slug',
                              style: AppTheme.monoStyle.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.emerald,
                              ),
                            ),
                          ),
                        if (project.tmuxRunning)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.cyan.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.4)),
                            ),
                            child: Text(
                              'tmux · ${project.tmuxActiveWindows}w',
                              style: AppTheme.monoStyle.copyWith(fontSize: 11, color: AppTheme.cyan),
                            ),
                          ),
                        if (project.humanUnread > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEC4899).withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFEC4899).withValues(alpha: 0.5)),
                            ),
                            child: Text(
                              '@human (${project.humanUnread} unread)',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFF472B6),
                              ),
                            ),
                          ),
                      ],
                    );

                    final actionWidgets = <Widget>[
                      if (project.activeSessions > 0 || project.tmuxRunning) ...[
                        if (isBusy)
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else if (project.tmuxRunning) ...[
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.rose,
                              side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.6)),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => onDisconnect(true, true),
                            icon: const Icon(Icons.link_off, size: 14),
                            label: const Text('Stop & Disconnect', style: TextStyle(fontSize: 11.5)),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'More disconnect options',
                            padding: EdgeInsets.zero,
                            iconSize: 18,
                            icon: const Icon(Icons.more_vert, color: Colors.white60),
                            onSelected: (choice) {
                              if (choice == 'detach_only') {
                                onDisconnect(false, false);
                              } else if (choice == 'graceful_stop') {
                                onDisconnect(true, false);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'detach_only',
                                child: Text('Detach sessions only (keep tmux)'),
                              ),
                              PopupMenuItem(
                                value: 'graceful_stop',
                                child: Text('Graceful stop tmux & Detach'),
                              ),
                            ],
                          ),
                        ] else
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.rose,
                              side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.6)),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => onDisconnect(false, false),
                            icon: const Icon(Icons.link_off, size: 14),
                            label: const Text('Disconnect', style: TextStyle(fontSize: 11.5)),
                          ),
                      ],
                    ];

                    if (AppLayout.isMobile(context)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          chipsWrap,
                          if (actionWidgets.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: actionWidgets,
                            ),
                          ],
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(child: chipsWrap),
                        if (actionWidgets.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          ...actionWidgets,
                        ],
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
