import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/model_catalog.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class RolesView extends ConsumerStatefulWidget {
  const RolesView({super.key});

  @override
  ConsumerState<RolesView> createState() => _RolesViewState();
}

class _RolesViewState extends ConsumerState<RolesView> {
  bool _resumeOnStartAll = true;
  bool _tmuxBusy = false;

  Future<void> _runTmuxAction(Future<void> Function() action) async {
    if (_tmuxBusy) return;
    setState(() => _tmuxBusy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('tmux error: $e')));
      }
    } finally {
      if (mounted) setState(() => _tmuxBusy = false);
    }
  }

  Future<void> _startAll(String projectId) => _runTmuxAction(() async {
        final st = await ref.read(apiClientProvider).startTmux(projectId, resume: _resumeOnStartAll);
        invalidateProjectData(ref);
        if (mounted) {
          final running = st.windows.where((w) => w.running).length;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('tmux ${st.sessionName}: $running / ${st.windows.length} worker(s) running'),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      });

  Future<void> _stopAll(String projectId, {bool force = false}) => _runTmuxAction(() async {
        final res = await ref.read(apiClientProvider).stopTmux(projectId, force: force);
        invalidateProjectData(ref);
        if (mounted) {
          final msg = res.stillRunning.isNotEmpty
              ? 'Still running (${res.stillRunning.join(", ")}). Use Kill All to force terminate.'
              : (force ? 'Force killed tmux session ${res.status.sessionName}' : 'Stopped tmux session ${res.status.sessionName}');
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
        }
      });

  Future<void> _startRole(String projectId, Role role, {required bool resume}) => _runTmuxAction(() async {
        await ref.read(apiClientProvider).startTmux(projectId, role: role.slug, resume: resume);
        invalidateProjectData(ref);
      });

  Future<void> _stopRole(String projectId, Role role, {bool force = false}) => _runTmuxAction(() async {
        final res = await ref.read(apiClientProvider).stopTmux(projectId, role: role.slug, force: force);
        invalidateProjectData(ref);
        if (mounted && res.stillRunning.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('@${role.slug} ignored graceful stop — click Kill to force terminate.'),
              duration: const Duration(seconds: 3),
            ),
          );
        }
      });

  Future<void> _openLogsDialog(String projectId, String sessionName, Role role) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _TmuxLogsDialog(
        projectId: projectId,
        sessionName: sessionName,
        role: role,
      ),
    );
  }

  Future<void> _updateRoleLauncher(
    String projectId,
    Role role,
    RoleLauncher nextLauncher, {
    required bool isTmuxRunning,
  }) async {
    try {
      await ref.read(apiClientProvider).upsertRole(
            projectId,
            roleId: role.id,
            slug: role.slug,
            name: role.name,
            description: role.description,
            scope: role.scope,
            launcher: nextLauncher,
          );
      invalidateProjectData(ref);
      if (isTmuxRunning && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved @${role.slug} launcher — restart tmux window to apply'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to update launcher: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const EmptyStatePanel(
        icon: Icons.groups_outlined,
        title: 'No Project Selected',
        subtitle: 'Select or create a project to manage roles & attached agents.',
      );
    }
    final rolesAsync = ref.watch(rolesProvider);
    final tmuxAsync = ref.watch(tmuxStatusProvider);
    final projectsAsync = ref.watch(projectsProvider);
    final currentProject = projectsAsync.asData?.value.where((p) => p.id == projectId).firstOrNull;
    final rolesList = rolesAsync.asData?.value ?? const <Role>[];
    final totalSessions = rolesList.fold<int>(0, (sum, r) => sum + r.sessions.length);
    final activeClients = rolesList.expand((r) => r.sessions.map((s) => s.clientType)).toSet().length;
    final launchableCount = rolesList.where((r) => r.isLaunchable).length;
    final tmuxStatus = tmuxAsync.asData?.value;
    final tmuxByRoleId = {
      for (final w in tmuxStatus?.windows ?? const <TmuxWindowStatus>[]) w.roleId: w,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ViewHeader(
          icon: Icons.groups,
          iconColor: AppTheme.gold,
          title: 'Roles & Attached Agents',
          subtitle: 'Soft-ownership domains with exclusive 1:1 attached heterogeneous LLM sessions',
          metrics: [
            MetricPill(label: 'roles', value: '${rolesList.length}', color: AppTheme.accent),
            MetricPill(
              label: 'sessions',
              value: '$totalSessions',
              color: totalSessions > 0 ? AppTheme.emerald : const Color(0xFF94A3B8),
              pulse: totalSessions > 0,
            ),
            if (activeClients > 0)
              MetricPill(label: 'clients', value: '$activeClients', color: AppTheme.cyan),
          ],
          actions: [
            OutlinedButton.icon(
              onPressed: () => _showTeamPresetsDialog(context, projectId),
              icon: const Icon(Icons.groups_2_outlined, size: 17),
              label: const Text('Presets'),
            ),
            FilledButton.icon(
              onPressed: () => _showRoleDialog(context, ref, projectId, project: currentProject),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('New Role'),
            ),
          ],
        ),
        if (launchableCount > 0)
          _TmuxFleetBar(
            projectSlug: currentProject?.slug ?? projectId,
            status: tmuxStatus,
            launchableCount: launchableCount,
            busy: _tmuxBusy,
            resumeOnStartAll: _resumeOnStartAll,
            onToggleResume: (v) => setState(() => _resumeOnStartAll = v),
            onStartAll: () => _startAll(projectId),
            onStopAll: () => _stopAll(projectId, force: false),
            onKillAll: () => _stopAll(projectId, force: true),
            onCopyAttach: () {
              final cmd = tmuxStatus?.attachCommand.isNotEmpty == true
                  ? tmuxStatus!.attachCommand
                  : 'tmux attach -t dub-${currentProject?.slug ?? projectId}';
              Clipboard.setData(ClipboardData(text: cmd));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Copied: $cmd'), duration: const Duration(seconds: 2)),
              );
            },
          ),
        Expanded(
          child: rolesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (roles) {
              if (roles.isEmpty) {
                return EmptyStatePanel(
                  icon: Icons.smart_toy_outlined,
                  title: 'No roles configured yet.',
                  subtitle: 'Create agent roles like @architect, @backend, @frontend, or @qa.',
                  action: FilledButton.icon(
                    onPressed: () => _showRoleDialog(context, ref, projectId, project: currentProject),
                    icon: const Icon(Icons.add),
                    label: const Text('New Role'),
                  ),
                );
              }
              final isMobile = AppLayout.isMobile(context);
              return GridView.builder(
                padding: EdgeInsets.all(isMobile ? 12 : 20),
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 440,
                  mainAxisExtent: isMobile ? 468 : 424,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                itemCount: roles.length,
                itemBuilder: (context, idx) {
                  final role = roles[idx];
                  final tWin = tmuxByRoleId[role.id];
                  return _RoleCard(
                    role: role,
                    projectSlug: currentProject?.slug ?? projectId,
                    tmuxWindow: tWin,
                    tmuxBusy: _tmuxBusy,
                    tmuxAvailable: tmuxStatus?.tmuxAvailable ?? true,
                    onEdit: () => _showRoleDialog(context, ref, projectId, existing: role, project: currentProject),
                    onConfig: () => _showMcpConfigDialog(context, ref, currentProject?.slug ?? projectId, role.slug),
                    onDetachSession: (sid) async {
                      try {
                        await ref.read(apiClientProvider).detachSession(projectId, sid);
                        invalidateProjectData(ref);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Detached session from @${role.slug}'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed to detach @${role.slug}: $e')),
                          );
                        }
                      }
                    },
                    onUpdateLauncher: role.isLaunchable
                        ? (next) => _updateRoleLauncher(
                              projectId,
                              role,
                              next,
                              isTmuxRunning: tWin?.running ?? false,
                            )
                        : null,
                    onStartTmux: role.isLaunchable
                        ? (resume) => _startRole(projectId, role, resume: resume)
                        : null,
                    onStopTmux: role.isLaunchable
                        ? (force) => _stopRole(projectId, role, force: force)
                        : null,
                    onViewLogs: role.isLaunchable
                        ? () => _openLogsDialog(
                              projectId,
                              tmuxStatus?.sessionName ?? 'dub-${currentProject?.slug ?? projectId}',
                              role,
                            )
                        : null,
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showRoleDialog(
    BuildContext context,
    WidgetRef ref,
    String projectId, {
    Role? existing,
    Project? project,
  }) async {
    final result = await showDialog<_RoleFormData>(
      context: context,
      builder: (ctx) => _RoleEditorDialog(
        projectId: projectId,
        existing: existing,
        initialProjectRoot: project?.rootPath ?? '',
      ),
    );
    if (result != null) {
      await ref.read(apiClientProvider).upsertRole(
            projectId,
            roleId: existing?.id,
            slug: result.slug,
            name: result.name,
            description: result.description,
            scope: RoleScope(paths: result.paths, tags: result.tags),
            launcher: result.launcher,
          );
      invalidateProjectData(ref);
    }
  }

  Future<void> _showMcpConfigDialog(BuildContext context, WidgetRef ref, String projectSlug, String roleSlug) async {
    final mcpUrl = ref.read(apiClientProvider).mcpBaseUrl;
    String urlFor(String client) => '$mcpUrl?project=$projectSlug&role=$roleSlug&client=$client';

    final tabs = [
      (
        name: 'Claude Code',
        color: AppTheme.clientColor('claude-code'),
        config: '{\n  "mcpServers": {\n    "dub-namattara": {\n      "type": "http",\n      "url": "${urlFor('claude-code')}"\n    }\n  }\n}',
      ),
      (
        name: 'Codex',
        color: AppTheme.clientColor('codex'),
        config: '[mcp_servers.dub_namattara]\nurl = "${urlFor('codex')}"',
      ),
      (
        name: 'Grok Build',
        color: AppTheme.clientColor('grok-build'),
        config: '{\n  "mcpServers": {\n    "dub-namattara": {\n      "transport": "streamable-http",\n      "url": "${urlFor('grok-build')}"\n    }\n  }\n}',
      ),
      (
        name: 'Antigravity',
        color: AppTheme.clientColor('antigravity'),
        config: '{\n  "mcpServers": {\n    "dub-namattara": {\n      "serverUrl": "${urlFor('antigravity')}"\n    }\n  }\n}',
      ),
    ];

    await showDialog<void>(
      context: context,
      builder: (ctx) => DefaultTabController(
        length: tabs.length,
        child: AlertDialog(
          title: Row(
            children: [
              RoleAvatar(slug: roleSlug, size: 28),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Connect Agent to @$roleSlug',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: AppLayout.dialogWidth(ctx, 580),
            height: 270,
            child: Column(
              children: [
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  indicatorColor: AppTheme.gold,
                  tabs: [
                    for (final t in tabs)
                      Tab(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(color: t.color, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 6),
                            Text(t.name),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final t in tabs)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: AppTheme.bg,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: t.color.withValues(alpha: 0.35)),
                                ),
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    t.config,
                                    style: AppTheme.monoStyle.copyWith(fontSize: 12.5, height: 1.45),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: t.config));
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(content: Text('Copied ${t.name} config for @$roleSlug')),
                                  );
                                },
                                icon: const Icon(Icons.copy, size: 15),
                                label: Text('Copy ${t.name} Config'),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Optional URL params: &model=claude-opus-5-5&effort=high',
                    style: TextStyle(fontSize: 11, color: Colors.white54),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  final Role role;
  final String projectSlug;
  final TmuxWindowStatus? tmuxWindow;
  final bool tmuxBusy;
  final bool tmuxAvailable;
  final VoidCallback onEdit;
  final VoidCallback onConfig;
  final Future<void> Function(String sessionId) onDetachSession;
  final Future<void> Function(RoleLauncher next)? onUpdateLauncher;
  final Future<void> Function(bool resume)? onStartTmux;
  final Future<void> Function(bool force)? onStopTmux;
  final VoidCallback? onViewLogs;

  const _RoleCard({
    required this.role,
    required this.projectSlug,
    this.tmuxWindow,
    this.tmuxBusy = false,
    this.tmuxAvailable = true,
    required this.onEdit,
    required this.onConfig,
    required this.onDetachSession,
    this.onUpdateLauncher,
    this.onStartTmux,
    this.onStopTmux,
    this.onViewLogs,
  });

  String _agentClientKey(String agent) {
    switch (agent) {
      case 'claude':
        return 'claude-code';
      case 'codex':
        return 'codex';
      case 'antigravity':
        return 'antigravity';
      case 'grok-build':
      case 'grok':
        return 'grok-build';
      default:
        return 'custom';
    }
  }

  Future<void> _promptCustomModel(BuildContext context, String currentModel) async {
    final ctrl = TextEditingController(text: currentModel);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Model for @${role.slug}'),
        content: SizedBox(
          width: AppLayout.dialogWidth(ctx, 360),
          child: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Model ID (leave blank for CLI default)',
              hintText: 'e.g. claude-opus-5-5, gpt-6-luna, gemini-4-neon-high, grok-4.6',
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Apply')),
        ],
      ),
    );
    ctrl.dispose();
    if (res != null && onUpdateLauncher != null) {
      await onUpdateLauncher!(role.launcher.copyWith(model: res));
    }
  }

  @override
  Widget build(BuildContext context) {
    final roleCol = AppTheme.roleColor(role.slug);
    final isOnline = role.sessions.isNotEmpty;
    final tRunning = tmuxWindow?.running ?? false;
    final tDead = tmuxWindow?.dead ?? false;
    final canResume = tmuxWindow?.canResume ?? role.launcher.lastSessionId.isNotEmpty;
    final agentName = role.launcher.agent.isEmpty ? 'claude' : role.launcher.agent;
    final permMode = role.launcher.permissionMode.isEmpty ? 'unattended' : role.launcher.permissionMode;
    final agentCol = AppTheme.clientColor(_agentClientKey(agentName));

    return HoverCard(
      accentColor: isOnline ? roleCol : AppTheme.borderBright,
      highlighted: isOnline,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top color bar
          Container(
            height: 3,
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
              gradient: LinearGradient(
                colors: [
                  roleCol.withValues(alpha: isOnline ? 0.95 : 0.45),
                  roleCol.withValues(alpha: 0.1),
                ],
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      RoleAvatar(slug: role.slug, isHuman: role.isHuman, size: 34),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    '@${role.slug}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (role.isHuman)
                                  const StatusBadge(label: 'HUMAN', color: Color(0xFFEC4899))
                                else if (isOnline)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppTheme.emerald.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.5)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const PulsingDot(color: AppTheme.emerald, size: 6, animate: true),
                                        const SizedBox(width: 5),
                                        Text(
                                          role.sessions.length == 1 ? 'ONLINE' : 'ONLINE · ${role.sessions.length}',
                                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.emerald),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  const StatusBadge(label: 'IDLE', color: Color(0xFF64748B)),
                              ],
                            ),
                            Text(
                              role.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: Colors.white54),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    role.description.isEmpty ? 'No description provided.' : role.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Colors.white70, height: 1.35),
                  ),
                  if (role.isLaunchable) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        PopupMenuButton<String>(
                          tooltip: 'Select CLI agent',
                          enabled: !tmuxBusy && onUpdateLauncher != null,
                          color: AppTheme.surfaceElevated,
                          onSelected: (nextAgent) {
                            final oldPresetIds = modelPresetIdsForAgent(agentName);
                            final nextPerm = (nextAgent != 'codex' && permMode == 'full-danger')
                                ? 'unattended'
                                : role.launcher.permissionMode;
                            final nextModel = oldPresetIds.contains(role.launcher.model) ? '' : role.launcher.model;
                            final nextEffort = (nextAgent != 'codex' && role.launcher.effort == 'ultra')
                                ? ''
                                : role.launcher.effort;
                            onUpdateLauncher?.call(
                              role.launcher.copyWith(
                                agent: nextAgent,
                                permissionMode: nextPerm,
                                model: nextModel,
                                effort: nextEffort,
                              ),
                            );
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'claude', child: Text('claude (Claude Code)')),
                            PopupMenuItem(value: 'codex', child: Text('codex (Codex CLI)')),
                            PopupMenuItem(value: 'antigravity', child: Text('antigravity (agy)')),
                            PopupMenuItem(value: 'grok-build', child: Text('grok-build (grok)')),
                          ],
                          child: _InlineLauncherChip(
                            label: agentName,
                            color: agentCol,
                            highlighted: true,
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: role.launcher.model.isEmpty
                              ? 'Select model'
                              : 'Model: ${modelDisplayLabel(agentName, role.launcher.model)} (${role.launcher.model})',
                          enabled: !tmuxBusy && onUpdateLauncher != null,
                          color: AppTheme.surfaceElevated,
                          onSelected: (val) {
                            if (val == '__custom__') {
                              _promptCustomModel(context, role.launcher.model);
                            } else {
                              onUpdateLauncher?.call(role.launcher.copyWith(model: val));
                            }
                          },
                          itemBuilder: (_) {
                            final presets = modelPresetsForAgent(agentName);
                            final presetIds = modelPresetIdsForAgent(agentName);
                            final cur = role.launcher.model;
                            return [
                              PopupMenuItem(
                                value: '',
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      cur.isEmpty ? Icons.check : Icons.circle_outlined,
                                      size: 14,
                                      color: cur.isEmpty ? AppTheme.cyan : Colors.white24,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Default (CLI)',
                                      style: TextStyle(fontWeight: cur.isEmpty ? FontWeight.w700 : FontWeight.w400),
                                    ),
                                  ],
                                ),
                              ),
                              for (final m in presets)
                                PopupMenuItem(
                                  value: m.id,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        cur == m.id ? Icons.check : Icons.circle_outlined,
                                        size: 14,
                                        color: cur == m.id ? AppTheme.cyan : Colors.white24,
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              m.label,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: cur == m.id ? FontWeight.w700 : FontWeight.w500,
                                              ),
                                            ),
                                            if (m.label != m.id)
                                              Text(
                                                m.id,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTheme.monoStyle.copyWith(fontSize: 10.5, color: Colors.white54),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              if (cur.isNotEmpty && !presetIds.contains(cur))
                                PopupMenuItem(
                                  value: cur,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.check, size: 14, color: AppTheme.cyan),
                                      const SizedBox(width: 8),
                                      Text('$cur (custom)', style: const TextStyle(fontWeight: FontWeight.w700)),
                                    ],
                                  ),
                                ),
                              const PopupMenuDivider(),
                              const PopupMenuItem(value: '__custom__', child: Text('Custom model...')),
                            ];
                          },
                          child: _InlineLauncherChip(
                            label: role.launcher.model.isEmpty ? 'model: default' : role.launcher.model,
                            color: role.launcher.model.isEmpty ? Colors.white60 : AppTheme.cyan,
                            maxWidth: 168,
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Select reasoning effort',
                          enabled: !tmuxBusy && onUpdateLauncher != null,
                          color: AppTheme.surfaceElevated,
                          onSelected: (val) => onUpdateLauncher?.call(role.launcher.copyWith(effort: val)),
                          itemBuilder: (_) {
                            final curEffort = role.launcher.effort;
                            return [
                              for (final e in effortOptionsForAgent(agentName))
                                PopupMenuItem(
                                  value: e,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        curEffort == e ? Icons.check : Icons.circle_outlined,
                                        size: 14,
                                        color: curEffort == e ? AppTheme.gold : Colors.white24,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        e.isEmpty ? 'effort: default' : e,
                                        style: TextStyle(fontWeight: curEffort == e ? FontWeight.w700 : FontWeight.w400),
                                      ),
                                    ],
                                  ),
                                ),
                            ];
                          },
                          child: _InlineLauncherChip(
                            label: role.launcher.effort.isEmpty ? 'effort: default' : 'effort: ${role.launcher.effort}',
                            color: role.launcher.effort.isEmpty ? Colors.white60 : AppTheme.gold,
                          ),
                        ),
                        if (tRunning)
                          const StatusBadge(label: 'TMUX LIVE', color: AppTheme.emerald, dot: true)
                        else if (tDead)
                          StatusBadge(label: 'EXITED (${tmuxWindow?.exitCode ?? 0})', color: AppTheme.rose)
                        else if (canResume)
                          const StatusBadge(label: 'RESUMABLE', color: AppTheme.cyan),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  if (role.scope.paths.isNotEmpty || role.scope.tags.isNotEmpty)
                    SizedBox(
                      height: 26,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final p in role.scope.paths)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppTheme.bg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.35)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.folder_outlined, size: 11, color: AppTheme.cyan),
                                    const SizedBox(width: 4),
                                    Text(
                                      p,
                                      style: AppTheme.monoStyle.copyWith(fontSize: 10.5, color: AppTheme.cyan),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          for (final t in role.scope.tags)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: StatusBadge(label: '#$t', color: const Color(0xFF94A3B8)),
                            ),
                        ],
                      ),
                    ),
                  const Spacer(),
                  const Divider(),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 82,
                    child: role.sessions.isEmpty
                        ? const Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'No active agent sessions attached',
                              style: TextStyle(fontSize: 11.5, color: Colors.white38),
                            ),
                          )
                        : ListView.separated(
                            itemCount: role.sessions.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 6),
                            itemBuilder: (context, idx) => _SessionTelemetryTile(
                              session: role.sessions[idx],
                              onDetach: () => onDetachSession(role.sessions[idx].id),
                            ),
                          ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (role.isLaunchable) ...[
                        if (tRunning) ...[
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.amber.withValues(alpha: 0.18),
                              foregroundColor: AppTheme.amber,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            ),
                            onPressed: tmuxBusy || !tmuxAvailable ? null : () => onStopTmux?.call(false),
                            icon: const Icon(Icons.stop_circle_outlined, size: 15),
                            label: const Text('Stop', style: TextStyle(fontSize: 11.5)),
                          ),
                          const SizedBox(width: 4),
                          Tooltip(
                            message: 'Force kill tmux window',
                            child: IconButton.outlined(
                              visualDensity: VisualDensity.compact,
                              style: IconButton.styleFrom(
                                foregroundColor: AppTheme.rose,
                                side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.45)),
                              ),
                              onPressed: tmuxBusy || !tmuxAvailable ? null : () => onStopTmux?.call(true),
                              icon: const Icon(Icons.power_settings_new, size: 16),
                            ),
                          ),
                        ] else ...[
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.emerald.withValues(alpha: 0.18),
                              foregroundColor: AppTheme.emerald,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            ),
                            onPressed: tmuxBusy || !tmuxAvailable ? null : () => onStartTmux?.call(canResume),
                            icon: Icon(canResume ? Icons.play_circle_outline : Icons.play_arrow, size: 15),
                            label: Text(canResume ? 'Resume' : 'Start', style: const TextStyle(fontSize: 11.5)),
                          ),
                          if (canResume) ...[
                            const SizedBox(width: 4),
                            Tooltip(
                              message: 'Start fresh session (ignore previous)',
                              child: IconButton.outlined(
                                visualDensity: VisualDensity.compact,
                                onPressed: tmuxBusy || !tmuxAvailable ? null : () => onStartTmux?.call(false),
                                icon: const Icon(Icons.restart_alt, size: 16),
                              ),
                            ),
                          ],
                          if (tDead) ...[
                            const SizedBox(width: 4),
                            Tooltip(
                              message: 'Close exited tmux window',
                              child: IconButton.outlined(
                                visualDensity: VisualDensity.compact,
                                style: IconButton.styleFrom(
                                  foregroundColor: AppTheme.rose,
                                  side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.45)),
                                ),
                                onPressed: tmuxBusy || !tmuxAvailable ? null : () => onStopTmux?.call(true),
                                icon: const Icon(Icons.close, size: 15),
                              ),
                            ),
                          ],
                        ],
                        if (tRunning || tDead) ...[
                          const SizedBox(width: 4),
                          Tooltip(
                            message: 'View tmux pane logs',
                            child: IconButton.outlined(
                              visualDensity: VisualDensity.compact,
                              onPressed: onViewLogs,
                              icon: const Icon(Icons.terminal, size: 15),
                            ),
                          ),
                        ],
                        const Spacer(),
                        Tooltip(
                          message: 'MCP Config',
                          child: IconButton.filledTonal(
                            visualDensity: VisualDensity.compact,
                            style: IconButton.styleFrom(
                              backgroundColor: roleCol.withValues(alpha: 0.14),
                              foregroundColor: roleCol,
                            ),
                            onPressed: onConfig,
                            icon: const Icon(Icons.hub_outlined, size: 16),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: 'Edit role & launcher',
                          child: IconButton.outlined(
                            visualDensity: VisualDensity.compact,
                            onPressed: onEdit,
                            icon: const Icon(Icons.tune, size: 16),
                          ),
                        ),
                      ] else ...[
                        Expanded(
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: roleCol.withValues(alpha: 0.14),
                              foregroundColor: roleCol,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                            onPressed: onConfig,
                            icon: const Icon(Icons.hub_outlined, size: 15),
                            label: const Text('MCP Config', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          onPressed: onEdit,
                          icon: const Icon(Icons.tune, size: 15),
                          label: const Text('Edit', style: TextStyle(fontSize: 12)),
                        ),
                      ],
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

class _SessionTelemetryTile extends StatelessWidget {
  final AgentSession session;
  final VoidCallback onDetach;

  const _SessionTelemetryTile({
    required this.session,
    required this.onDetach,
  });

  String _identityTitle() {
    final s = session;
    final modelEffort = [
      if (s.model.isNotEmpty) s.model,
      if (s.reasoningEffort.isNotEmpty) s.reasoningEffort,
    ].join(' · ');

    final meta = <String>[
      if (s.clientType.isNotEmpty) s.clientType,
      if (modelEffort.isNotEmpty) modelEffort,
    ];
    final label = s.clientLabel.isEmpty ? s.clientType : s.clientLabel;
    if (meta.isEmpty || (meta.length == 1 && meta.first == label)) {
      return label;
    }
    return '$label (${meta.join(' / ')})';
  }

  @override
  Widget build(BuildContext context) {
    final col = AppTheme.clientColor(session.clientType);
    final actTime = session.lastActionAt ?? session.lastSeenAt;
    final age = DateTime.now().difference(actTime.toLocal());
    final isStandby = session.lastTool == 'inbox_wait';

    late final Color dotColor;
    var animateDot = false;
    if (age.inMinutes < 3) {
      dotColor = isStandby ? const Color(0xFF38BDF8) : AppTheme.emerald;
      animateDot = !isStandby;
    } else if (age.inMinutes < 10) {
      dotColor = AppTheme.amber;
    } else {
      dotColor = const Color(0xFF64748B);
    }

    final connTime = session.attachedAt.toLocal().toString().substring(11, 16);
    final relAct = AppTheme.relativeTime(actTime);
    final activityLabel = isStandby
        ? 'standby (inbox_wait) · $relAct'
        : (session.lastTool.isNotEmpty ? '⚡ ${session.lastTool} · $relAct' : 'seen $relAct');

    return Container(
      padding: const EdgeInsets.fromLTRB(9, 6, 5, 6),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: col.withValues(alpha: 0.42)),
      ),
      child: Row(
        children: [
          PulsingDot(color: dotColor, size: 7, animate: animateDot),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _identityTitle(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: col),
                ),
                const SizedBox(height: 2),
                Text(
                  'conn $connTime · $activityLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 10,
                    color: (!isStandby && age.inMinutes < 3 && session.lastTool.isNotEmpty)
                        ? AppTheme.emerald
                        : Colors.white60,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: 'Detach this session from role',
            child: InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: onDetach,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.rose.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: AppTheme.rose.withValues(alpha: 0.5)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link_off, size: 12, color: AppTheme.rose),
                    SizedBox(width: 4),
                    Text(
                      'Detach',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.rose),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TmuxFleetBar extends StatelessWidget {
  final String projectSlug;
  final TmuxProjectStatus? status;
  final int launchableCount;
  final bool busy;
  final bool resumeOnStartAll;
  final ValueChanged<bool> onToggleResume;
  final VoidCallback onStartAll;
  final VoidCallback onStopAll;
  final VoidCallback onKillAll;
  final VoidCallback onCopyAttach;

  const _TmuxFleetBar({
    required this.projectSlug,
    required this.status,
    required this.launchableCount,
    required this.busy,
    required this.resumeOnStartAll,
    required this.onToggleResume,
    required this.onStartAll,
    required this.onStopAll,
    required this.onKillAll,
    required this.onCopyAttach,
  });

  @override
  Widget build(BuildContext context) {
    final available = status?.tmuxAvailable ?? true;
    final runningCount = status?.windows.where((w) => w.running).length ?? 0;
    final sessName = status?.sessionName.isNotEmpty == true ? status!.sessionName : 'dub-$projectSlug';
    final sessRunning = status?.sessionRunning ?? false;

    final isMobile = AppLayout.isMobile(context);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20, vertical: isMobile ? 8 : 10),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: (sessRunning ? AppTheme.emerald : AppTheme.bg).withValues(alpha: sessRunning ? 0.14 : 0.8),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: sessRunning ? AppTheme.emerald.withValues(alpha: 0.45) : AppTheme.borderBright,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.terminal, size: 14, color: sessRunning ? AppTheme.emerald : Colors.white60),
                const SizedBox(width: 6),
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isMobile ? 190 : 320),
                    child: Text(
                      'tmux: $sessName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: sessRunning ? AppTheme.emerald : Colors.white70,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$runningCount / $launchableCount active',
                  style: AppTheme.monoStyle.copyWith(fontSize: 11, color: Colors.white54),
                ),
              ],
            ),
          ),
          if (!available)
            const StatusBadge(label: 'tmux not installed', color: AppTheme.rose),
          FilterChip(
            label: const Text('Resume prev', style: TextStyle(fontSize: 11.5)),
            selected: resumeOnStartAll,
            visualDensity: VisualDensity.compact,
            onSelected: busy ? null : onToggleResume,
          ),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.emerald.withValues(alpha: 0.16),
              foregroundColor: AppTheme.emerald,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: busy || !available ? null : onStartAll,
            icon: const Icon(Icons.play_arrow, size: 16),
            label: Text(busy ? 'Working...' : 'Start All', style: const TextStyle(fontSize: 12)),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.amber,
              side: BorderSide(color: AppTheme.amber.withValues(alpha: 0.45)),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: busy || !available || !sessRunning ? null : onStopAll,
            icon: const Icon(Icons.stop_circle_outlined, size: 15),
            label: const Text('Stop All', style: TextStyle(fontSize: 12)),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.rose,
              side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.45)),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: busy || !available || !sessRunning ? null : onKillAll,
            icon: const Icon(Icons.power_settings_new, size: 15),
            label: const Text('Kill All', style: TextStyle(fontSize: 12)),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: onCopyAttach,
            icon: const Icon(Icons.copy, size: 14),
            label: const Text('Copy attach', style: TextStyle(fontSize: 12)),
          ),
          const Text(
            'Excludes @human & @chief',
            style: TextStyle(fontSize: 11, color: Colors.white38),
          ),
        ],
      ),
    );
  }
}

class _TmuxLogsDialog extends ConsumerStatefulWidget {
  final String projectId;
  final String sessionName;
  final Role role;

  const _TmuxLogsDialog({
    required this.projectId,
    required this.sessionName,
    required this.role,
  });

  @override
  ConsumerState<_TmuxLogsDialog> createState() => _TmuxLogsDialogState();
}

class _TmuxLogsDialogState extends ConsumerState<_TmuxLogsDialog> {
  final TextEditingController _inputCtrl = TextEditingController();
  Timer? _pollTimer;
  String _logs = '';
  bool _loading = true;
  bool _autoFollow = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
    _syncTimer();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _syncTimer() {
    _pollTimer?.cancel();
    if (_autoFollow) {
      _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (mounted && !_loading && !_sending) {
          _refresh(silent: true);
        }
      });
    }
  }

  Future<void> _refresh({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final text = await ref.read(apiClientProvider).getTmuxLogs(widget.projectId, widget.role.slug, lines: 150);
      if (!mounted) return;
      setState(() {
        _logs = text;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _sendKeys({String text = '', String key = '', bool enter = false, bool clearInput = false}) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final nextLogs = await ref.read(apiClientProvider).sendTmuxKeys(
            widget.projectId,
            widget.role.slug,
            text: text,
            key: key,
            enter: enter,
            lines: 150,
          );
      if (!mounted) return;
      if (clearInput) {
        _inputCtrl.clear();
      }
      setState(() {
        if (nextLogs.isNotEmpty) {
          _logs = nextLogs;
        }
        _error = null;
      });
      if (nextLogs.isEmpty) {
        await _refresh(silent: true);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send keys: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  void _submitInput() {
    final text = _inputCtrl.text;
    if (text.trim().isEmpty) {
      _sendKeys(key: 'Enter');
      return;
    }
    _sendKeys(text: text, enter: true, clearInput: true);
  }

  @override
  Widget build(BuildContext context) {
    final attachCmd = 'tmux attach -t ${widget.sessionName}:${widget.role.slug}';
    final hasTrustPrompt = _logs.toLowerCase().contains('trust this folder');
    final isMobile = AppLayout.isMobile(context);

    Widget quickKeyChip(String label, {String? keyName, String? literal, bool enter = false, Color? color}) {
      final fg = color ?? Colors.white70;
      return ActionChip(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: fg.withValues(alpha: 0.1),
        side: BorderSide(color: fg.withValues(alpha: 0.38)),
        label: Text(
          label,
          style: AppTheme.monoStyle.copyWith(fontSize: 11, fontWeight: FontWeight.w700, color: fg),
        ),
        onPressed: _sending
            ? null
            : () {
                if (keyName != null) {
                  _sendKeys(key: keyName);
                } else {
                  _sendKeys(text: literal ?? '', enter: enter);
                }
              },
      );
    }

    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 24, vertical: isMobile ? 16 : 24),
      title: Row(
        children: [
          const Icon(Icons.terminal, size: 20, color: AppTheme.cyan),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isMobile ? '@${widget.role.slug}' : 'tmux @${widget.role.slug} (${widget.sessionName})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 6),
          FilterChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            avatar: PulsingDot(
              color: _autoFollow ? AppTheme.emerald : Colors.white38,
              size: 6,
              animate: _autoFollow,
            ),
            label: Text(_autoFollow ? 'Live' : 'Paused', style: const TextStyle(fontSize: 11)),
            selected: _autoFollow,
            selectedColor: AppTheme.emerald.withValues(alpha: 0.16),
            onSelected: (v) {
              setState(() => _autoFollow = v);
              _syncTimer();
            },
          ),
          IconButton(
            tooltip: 'Refresh pane output',
            onPressed: _loading ? null : () => _refresh(),
            icon: const Icon(Icons.refresh, size: 18),
          ),
        ],
      ),
      content: SizedBox(
        width: AppLayout.dialogWidth(context, 720),
        height: math.min(480.0, MediaQuery.sizeOf(context).height * 0.68),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasTrustPrompt) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.amber.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.amber.withValues(alpha: 0.5)),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Icon(Icons.security_outlined, size: 16, color: AppTheme.amber),
                    const Text(
                      'Workspace trust prompt detected.',
                      style: TextStyle(fontSize: 12, color: AppTheme.amber),
                    ),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.amber.withValues(alpha: 0.22),
                        foregroundColor: AppTheme.amber,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _sending ? null : () => _sendKeys(key: 'Enter'),
                      icon: const Icon(Icons.keyboard_return, size: 14),
                      label: const Text('Approve (Enter)', style: TextStyle(fontSize: 11.5)),
                    ),
                  ],
                ),
              ),
            ],
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.border),
                ),
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(child: Text(_error!, style: const TextStyle(color: AppTheme.rose)))
                        : SingleChildScrollView(
                            reverse: true,
                            child: SelectableText(
                              _logs.trim().isEmpty ? '(pane output is empty)' : _logs,
                              style: AppTheme.monoStyle.copyWith(fontSize: 12, height: 1.4, color: Colors.white70),
                            ),
                          ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                quickKeyChip('Enter', keyName: 'Enter', color: AppTheme.emerald),
                quickKeyChip('y', literal: 'y', enter: true, color: AppTheme.cyan),
                quickKeyChip('n', literal: 'n', enter: true, color: AppTheme.amber),
                quickKeyChip('Ctrl+C', keyName: 'C-c', color: AppTheme.rose),
                quickKeyChip('Esc', keyName: 'Escape', color: Colors.white60),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    enabled: !_sending,
                    style: AppTheme.monoStyle.copyWith(fontSize: 12.5),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Send input to tmux pane...',
                    ),
                    onSubmitted: (_) => _submitInput(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Send input + Enter',
                  onPressed: _sending ? null : _submitInput,
                  icon: _sending
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.send, size: 17),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: attachCmd));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Copied: $attachCmd'), duration: const Duration(seconds: 2)),
            );
          },
          icon: const Icon(Icons.copy, size: 15),
          label: const Text('Copy attach'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}

Future<void> _showTeamPresetsDialog(BuildContext context, String projectId) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _TeamPresetsDialog(projectId: projectId),
  );
}

class _TeamPresetsDialog extends ConsumerStatefulWidget {
  final String projectId;

  const _TeamPresetsDialog({required this.projectId});

  @override
  ConsumerState<_TeamPresetsDialog> createState() => _TeamPresetsDialogState();
}

class _TeamPresetsDialogState extends ConsumerState<_TeamPresetsDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  bool _overwrite = false;
  bool _busy = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveCurrentTeam() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a preset name first.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).saveTeamPresetFromProject(
            widget.projectId,
            name: name,
            description: _descCtrl.text.trim(),
          );
      _nameCtrl.clear();
      _descCtrl.clear();
      ref.invalidate(teamPresetsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved preset "$name"'), duration: const Duration(seconds: 2)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save preset: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applyPreset(TeamPreset preset) async {
    setState(() => _busy = true);
    try {
      final res = await ref.read(apiClientProvider).applyTeamPreset(
            widget.projectId,
            preset.id,
            overwrite: _overwrite,
          );
      ref.invalidate(rolesProvider);
      ref.invalidate(tmuxStatusProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Applied "${res.presetName}": +${res.created.length} created, ${res.updated.length} updated, ${res.skipped.length} skipped',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to apply preset: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deletePreset(TeamPreset preset) async {
    setState(() => _busy = true);
    try {
      await ref.read(apiClientProvider).deleteTeamPreset(preset.id);
      ref.invalidate(teamPresetsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted preset "${preset.name}"'), duration: const Duration(seconds: 2)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to delete preset: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final presetsAsync = ref.watch(teamPresetsProvider);
    final isMobile = AppLayout.isMobile(context);

    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 24, vertical: isMobile ? 16 : 24),
      title: Row(
        children: [
          const Icon(Icons.groups_2_outlined, size: 20, color: AppTheme.gold),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Team Presets', overflow: TextOverflow.ellipsis),
          ),
          IconButton(
            tooltip: 'Refresh presets',
            onPressed: _busy ? null : () => ref.invalidate(teamPresetsProvider),
            icon: const Icon(Icons.refresh, size: 18),
          ),
        ],
      ),
      content: SizedBox(
        width: AppLayout.dialogWidth(context, 640),
        height: math.min(540.0, MediaQuery.sizeOf(context).height * 0.72),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderBright),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Save Current Project Team',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.gold),
                  ),
                  const SizedBox(height: 8),
                  if (isMobile) ...[
                    TextField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(isDense: true, hintText: 'Preset name'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _descCtrl,
                      decoration: const InputDecoration(isDense: true, hintText: 'Description (optional)'),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _saveCurrentTeam,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        label: const Text('Save Preset'),
                      ),
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _nameCtrl,
                            decoration: const InputDecoration(isDense: true, hintText: 'Preset name'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _descCtrl,
                            decoration: const InputDecoration(isDense: true, hintText: 'Description (optional)'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _busy ? null : _saveCurrentTeam,
                          icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                          label: const Text('Save'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Switch(
                  value: _overwrite,
                  onChanged: _busy ? null : (v) => setState(() => _overwrite = v),
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Overwrite existing roles (preserves saved session ID)',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: presetsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('Error: $e', style: const TextStyle(color: AppTheme.rose))),
                data: (presets) {
                  if (presets.isEmpty) {
                    return const Center(
                      child: Text('No presets saved yet.', style: TextStyle(color: Colors.white54)),
                    );
                  }
                  return ListView.separated(
                    itemCount: presets.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final p = presets[idx];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.card,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.builtin ? AppTheme.borderBright : AppTheme.gold.withValues(alpha: 0.4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    p.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                StatusBadge(
                                  label: p.builtin ? 'BUILT-IN' : 'CUSTOM',
                                  color: p.builtin ? AppTheme.cyan : AppTheme.gold,
                                ),
                              ],
                            ),
                            if (p.description.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                p.description,
                                style: const TextStyle(fontSize: 12, color: Colors.white60),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 5,
                              children: [
                                for (final r in p.roles)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTheme.bg,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: AppTheme.roleColor(r.slug).withValues(alpha: 0.45)),
                                    ),
                                    child: Text(
                                      r.launcher.agent.isNotEmpty ? '@${r.slug} · ${r.launcher.agent}' : '@${r.slug}',
                                      style: AppTheme.monoStyle.copyWith(
                                        fontSize: 10.5,
                                        color: AppTheme.roleColor(r.slug),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                FilledButton.tonalIcon(
                                  style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                                  onPressed: _busy ? null : () => _applyPreset(p),
                                  icon: const Icon(Icons.play_for_work, size: 16),
                                  label: const Text('Apply', style: TextStyle(fontSize: 12)),
                                ),
                                if (!p.builtin)
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.rose,
                                      side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.45)),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: _busy ? null : () => _deletePreset(p),
                                    icon: const Icon(Icons.delete_outline, size: 15),
                                    label: const Text('Delete', style: TextStyle(fontSize: 12)),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}

class _RoleFormData {
  final String slug;
  final String name;
  final String description;
  final List<String> paths;
  final List<String> tags;
  final RoleLauncher? launcher;

  const _RoleFormData({
    required this.slug,
    required this.name,
    required this.description,
    required this.paths,
    required this.tags,
    this.launcher,
  });
}

class _RoleEditorDialog extends StatefulWidget {
  final String projectId;
  final Role? existing;
  final String initialProjectRoot;

  const _RoleEditorDialog({
    required this.projectId,
    this.existing,
    required this.initialProjectRoot,
  });

  @override
  State<_RoleEditorDialog> createState() => _RoleEditorDialogState();
}

class _RoleEditorDialogState extends State<_RoleEditorDialog> {
  late final TextEditingController _slugCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _pathsCtrl;
  late final TextEditingController _tagsCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _workdirCtrl;
  late final TextEditingController _lastSessCtrl;
  late String _projectRoot;
  late String _agent;
  late String _permissionMode;
  late String _effort;
  late String _selectedModel;
  bool _customModelMode = false;

  static const _agents = ['claude', 'codex', 'antigravity', 'grok-build'];

  @override
  void initState() {
    super.initState();
    final l = widget.existing?.launcher ?? const RoleLauncher();
    _slugCtrl = TextEditingController(text: widget.existing?.slug ?? '');
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _descCtrl = TextEditingController(text: widget.existing?.description ?? '');
    _pathsCtrl = TextEditingController(text: widget.existing?.scope.paths.join(', ') ?? '');
    _tagsCtrl = TextEditingController(text: widget.existing?.scope.tags.join(', ') ?? '');
    _modelCtrl = TextEditingController(text: l.model);
    _workdirCtrl = TextEditingController(text: l.workdir);
    _lastSessCtrl = TextEditingController(text: l.lastSessionId);
    _projectRoot = widget.initialProjectRoot;
    _agent = _agents.contains(l.agent) ? l.agent : 'claude';
    _permissionMode = l.permissionMode.isEmpty ? 'unattended' : l.permissionMode;
    final efforts = effortOptionsForAgent(_agent);
    _effort = efforts.contains(l.effort) ? l.effort : '';
    final presetIds = modelPresetIdsForAgent(_agent);
    if (l.model.isNotEmpty && !presetIds.contains(l.model)) {
      _customModelMode = true;
      _selectedModel = '__custom__';
    } else {
      _customModelMode = false;
      _selectedModel = l.model;
    }
    _pathsCtrl.addListener(_onFieldChanged);
    _slugCtrl.addListener(_onFieldChanged);
    _lastSessCtrl.addListener(_onFieldChanged);
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pathsCtrl.removeListener(_onFieldChanged);
    _slugCtrl.removeListener(_onFieldChanged);
    _lastSessCtrl.removeListener(_onFieldChanged);
    _slugCtrl.dispose();
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _pathsCtrl.dispose();
    _tagsCtrl.dispose();
    _modelCtrl.dispose();
    _workdirCtrl.dispose();
    _lastSessCtrl.dispose();
    super.dispose();
  }

  bool get _showLauncherSection {
    if (widget.existing != null) {
      return widget.existing!.isLaunchable;
    }
    final s = _slugCtrl.text.trim().toLowerCase();
    return s != 'human' && s != 'chief';
  }

  List<String> _splitCsv(String raw) =>
      raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  void _removePath(String target) {
    final next = _splitCsv(_pathsCtrl.text).where((p) => p != target).toList();
    _pathsCtrl.text = next.join(', ');
  }

  Future<void> _openBrowser() async {
    final result = await showDialog<({List<String> paths, String projectRoot})>(
      context: context,
      builder: (ctx) => _PathBrowserDialog(
        projectId: widget.projectId,
        initialPaths: _splitCsv(_pathsCtrl.text),
        initialProjectRoot: _projectRoot,
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _projectRoot = result.projectRoot;
        _pathsCtrl.text = result.paths.join(', ');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentPaths = _splitCsv(_pathsCtrl.text);
    final permOptions = <String>[
      'unattended',
      'safe',
      'auto',
      if (_agent == 'codex') 'full-danger',
    ];
    final effectivePerm = permOptions.contains(_permissionMode) ? _permissionMode : 'unattended';

    return AlertDialog(
      title: Text(widget.existing == null ? 'Create Role' : 'Edit Role @${widget.existing!.slug}'),
      content: SizedBox(
        width: AppLayout.dialogWidth(context, 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _slugCtrl,
                enabled: widget.existing == null,
                decoration: const InputDecoration(labelText: 'Slug (e.g. backend, frontend, qa)'),
              ),
              const SizedBox(height: 10),
              TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Display Name')),
              const SizedBox(height: 10),
              TextField(controller: _descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Responsibilities')),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pathsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Owned Paths (comma separated)',
                        hintText: 'e.g. server/, app/lib/',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                        foregroundColor: AppTheme.cyan,
                        side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.45)),
                      ),
                      onPressed: _openBrowser,
                      icon: const Icon(Icons.folder_open_outlined, size: 17),
                      label: const Text('Browse'),
                    ),
                  ),
                ],
              ),
              if (currentPaths.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in currentPaths)
                      InputChip(
                        avatar: const Icon(Icons.folder_outlined, size: 14, color: AppTheme.cyan),
                        label: Text(p, style: AppTheme.monoStyle.copyWith(fontSize: 11.5)),
                        backgroundColor: AppTheme.bg,
                        side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.35)),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => _removePath(p),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              TextField(controller: _tagsCtrl, decoration: const InputDecoration(labelText: 'Domain Tags (comma separated)')),
              if (_showLauncherSection) ...[
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 10),
                const Row(
                  children: [
                    Icon(Icons.terminal, size: 16, color: AppTheme.gold),
                    SizedBox(width: 6),
                    Text('Tmux Agent Launcher', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.gold)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _agent,
                        decoration: const InputDecoration(labelText: 'CLI Agent'),
                        dropdownColor: AppTheme.surfaceElevated,
                        items: const [
                          DropdownMenuItem(value: 'claude', child: Text('Claude Code (claude)')),
                          DropdownMenuItem(value: 'codex', child: Text('Codex (codex)')),
                          DropdownMenuItem(value: 'antigravity', child: Text('Antigravity (agy)')),
                          DropdownMenuItem(value: 'grok-build', child: Text('Grok Build (grok)')),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _agent = v;
                            if (_agent != 'codex' && _permissionMode == 'full-danger') {
                              _permissionMode = 'unattended';
                            }
                            if (!_customModelMode &&
                                _selectedModel.isNotEmpty &&
                                !modelPresetIdsForAgent(v).contains(_selectedModel)) {
                              _selectedModel = '';
                              _modelCtrl.text = '';
                            }
                            if (v != 'codex' && _effort == 'ultra') {
                              _effort = '';
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: effectivePerm,
                        decoration: const InputDecoration(labelText: 'Permission Mode'),
                        dropdownColor: AppTheme.surfaceElevated,
                        items: [
                          const DropdownMenuItem(value: 'unattended', child: Text('Unattended (default)')),
                          const DropdownMenuItem(value: 'safe', child: Text('Safe (confirm)')),
                          const DropdownMenuItem(value: 'auto', child: Text('Auto')),
                          if (_agent == 'codex')
                            const DropdownMenuItem(value: 'full-danger', child: Text('Full Danger (Codex)')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _permissionMode = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('model_dd_${_agent}_$_selectedModel'),
                        initialValue: _selectedModel,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Model'),
                        dropdownColor: AppTheme.surfaceElevated,
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Default (CLI)', overflow: TextOverflow.ellipsis),
                          ),
                          for (final m in modelPresetsForAgent(_agent))
                            DropdownMenuItem(
                              value: m.id,
                              child: Text(
                                m.label == m.id ? m.id : '${m.label} (${m.id})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          const DropdownMenuItem(
                            value: '__custom__',
                            child: Text('Custom model ID...', overflow: TextOverflow.ellipsis),
                          ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            if (v == '__custom__') {
                              _customModelMode = true;
                              _selectedModel = '__custom__';
                            } else {
                              _customModelMode = false;
                              _selectedModel = v;
                              _modelCtrl.text = v;
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 150,
                      child: Builder(builder: (context) {
                        final effortOpts = effortOptionsForAgent(_agent);
                        final effectiveEffort = effortOpts.contains(_effort) ? _effort : '';
                        return DropdownButtonFormField<String>(
                          key: ValueKey('effort_dd_${_agent}_$effectiveEffort'),
                          initialValue: effectiveEffort,
                          decoration: const InputDecoration(labelText: 'Effort'),
                          dropdownColor: AppTheme.surfaceElevated,
                          items: [
                            for (final e in effortOpts)
                              DropdownMenuItem(
                                value: e,
                                child: Text(e.isEmpty ? 'Default' : e),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _effort = v);
                          },
                        );
                      }),
                    ),
                  ],
                ),
                if (_customModelMode) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _modelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Custom Model ID',
                      hintText: 'e.g. claude-opus-5-5, gpt-6-luna, gemini-4-neon-high, grok-4.6',
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _workdirCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Workdir override (optional)',
                    hintText: 'Default: project root or first owned path',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _lastSessCtrl,
                  style: AppTheme.monoStyle.copyWith(fontSize: 12),
                  decoration: InputDecoration(
                    labelText: 'Resume Session / Conversation ID (optional)',
                    hintText: 'Auto-saved for Claude, Grok, Codex & Antigravity (or paste ID)',
                    suffixIcon: _lastSessCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear saved session ID',
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () => setState(() => _lastSessCtrl.clear()),
                          ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _RoleFormData(
              slug: _slugCtrl.text.trim(),
              name: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim(),
              paths: _splitCsv(_pathsCtrl.text),
              tags: _splitCsv(_tagsCtrl.text),
              launcher: _showLauncherSection
                  ? RoleLauncher(
                      agent: _agent,
                      model: _customModelMode ? _modelCtrl.text.trim() : _selectedModel,
                      effort: _effort,
                      permissionMode: effectivePerm,
                      workdir: _workdirCtrl.text.trim(),
                      lastSessionId: _lastSessCtrl.text.trim(),
                    )
                  : null,
            ),
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _PathBrowserDialog extends ConsumerStatefulWidget {
  final String projectId;
  final List<String> initialPaths;
  final String initialProjectRoot;

  const _PathBrowserDialog({
    required this.projectId,
    required this.initialPaths,
    required this.initialProjectRoot,
  });

  @override
  ConsumerState<_PathBrowserDialog> createState() => _PathBrowserDialogState();
}

class _PathBrowserDialogState extends ConsumerState<_PathBrowserDialog> {
  final _pathCtrl = TextEditingController();
  final _filterCtrl = TextEditingController();

  late final List<String> _selected;
  late String _projectRoot;
  late bool _useRelative;

  FsBrowseResult? _browse;
  bool _loading = true;
  String? _error;
  bool _showHidden = false;
  bool _dirsOnly = false;
  bool _savingRoot = false;

  @override
  void initState() {
    super.initState();
    _selected = [];
    for (final p in widget.initialPaths) {
      if (!_selected.contains(p)) _selected.add(p);
    }
    _projectRoot = widget.initialProjectRoot.trim();
    _useRelative = _projectRoot.isNotEmpty;
    _filterCtrl.addListener(_onFilterChanged);
    _loadDir(_projectRoot.isNotEmpty ? _projectRoot : null);
  }

  void _onFilterChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _filterCtrl.removeListener(_onFilterChanged);
    _pathCtrl.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDir(String? targetPath) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).browseFilesystem(
            path: targetPath,
            showHidden: _showHidden,
          );
      if (!mounted) return;
      setState(() {
        _browse = res;
        _pathCtrl.text = res.currentPath;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _cleanRoot() {
    if (_projectRoot.length > 1 && _projectRoot.endsWith('/')) {
      return _projectRoot.substring(0, _projectRoot.length - 1);
    }
    return _projectRoot;
  }

  String _formatCandidate(String absPath) {
    final root = _cleanRoot();
    if (!_useRelative || root.isEmpty) return absPath;
    if (absPath == root) return '.';
    if (absPath.startsWith('$root/')) {
      return absPath.substring(root.length + 1);
    }
    return absPath;
  }

  bool _isEntrySelected(FsEntry entry) {
    final formatted = _formatCandidate(entry.path);
    return _selected.contains(formatted) || _selected.contains(entry.path);
  }

  void _togglePath(String absPath) {
    final formatted = _formatCandidate(absPath);
    setState(() {
      if (_selected.contains(formatted)) {
        _selected.remove(formatted);
      } else if (_selected.contains(absPath)) {
        _selected.remove(absPath);
      } else {
        _selected.add(formatted);
      }
    });
  }

  Future<void> _setAsProjectRoot() async {
    final current = _browse?.currentPath ?? '';
    if (current.isEmpty) return;
    setState(() => _savingRoot = true);
    try {
      final updated = await ref.read(apiClientProvider).setProjectRootPath(widget.projectId, current);
      ref.invalidate(projectsProvider);
      if (!mounted) return;
      setState(() {
        _projectRoot = updated.rootPath;
        _useRelative = _projectRoot.isNotEmpty;
        _savingRoot = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingRoot = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to set project root: $e')),
      );
    }
  }

  List<({String label, String path})> _breadcrumbs(String fullPath) {
    if (fullPath.isEmpty) return const [];
    if (fullPath == '/') return const [(label: '/', path: '/')];
    final isPosix = fullPath.startsWith('/');
    final parts = fullPath.split('/').where((s) => s.isNotEmpty).toList();
    final out = <({String label, String path})>[];
    if (isPosix) out.add((label: '/', path: '/'));
    var acc = isPosix ? '' : '';
    for (final part in parts) {
      acc = acc.isEmpty ? (isPosix ? '/$part' : part) : '$acc/$part';
      out.add((label: part, path: acc));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final b = _browse;
    final query = _filterCtrl.text.trim().toLowerCase();
    final visibleEntries = (b?.entries ?? const <FsEntry>[]).where((e) {
      if (_dirsOnly && !e.isDir) return false;
      if (query.isNotEmpty && !e.name.toLowerCase().contains(query)) return false;
      return true;
    }).toList();
    final crumbs = _breadcrumbs(b?.currentPath ?? '');

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.folder_open_outlined, size: 22, color: AppTheme.cyan),
          const SizedBox(width: 10),
          const Expanded(child: Text('Browse Owned Paths')),
          if (_projectRoot.isNotEmpty)
            StatusBadge(
              label: 'root set',
              color: AppTheme.gold,
              icon: Icons.home_work_outlined,
            ),
        ],
      ),
      content: SizedBox(
        width: AppLayout.dialogWidth(context, 700),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Navigation bar
            Row(
              children: [
                IconButton(
                  tooltip: 'Parent folder (..)',
                  onPressed: (b == null || b.parentPath.isEmpty || _loading)
                      ? null
                      : () => _loadDir(b.parentPath),
                  icon: const Icon(Icons.arrow_upward, size: 18),
                ),
                IconButton(
                  tooltip: 'Home (~)',
                  onPressed: (b == null || b.homePath.isEmpty || _loading)
                      ? null
                      : () => _loadDir(b.homePath),
                  icon: const Icon(Icons.home_outlined, size: 18),
                ),
                if (_projectRoot.isNotEmpty)
                  IconButton(
                    tooltip: 'Project root: $_projectRoot',
                    onPressed: _loading ? null : () => _loadDir(_projectRoot),
                    icon: const Icon(Icons.work_outline, size: 18, color: AppTheme.gold),
                  ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    controller: _pathCtrl,
                    style: AppTheme.monoStyle.copyWith(fontSize: 12),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: '/path/to/directory or ~/workspace',
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    ),
                    onSubmitted: (v) => _loadDir(v.trim()),
                  ),
                ),
                const SizedBox(width: 6),
                OutlinedButton(
                  onPressed: _loading ? null : () => _loadDir(_pathCtrl.text.trim()),
                  child: const Text('Go'),
                ),
              ],
            ),
            if (crumbs.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 28,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: crumbs.length,
                  separatorBuilder: (_, _) => const Icon(Icons.chevron_right, size: 14, color: Colors.white38),
                  itemBuilder: (_, idx) {
                    final c = crumbs[idx];
                    final isCurrent = idx == crumbs.length - 1;
                    return InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: isCurrent || _loading ? null : () => _loadDir(c.path),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: isCurrent ? AppTheme.cyan.withValues(alpha: 0.14) : AppTheme.bg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isCurrent ? AppTheme.cyan.withValues(alpha: 0.45) : AppTheme.border,
                          ),
                        ),
                        child: Text(
                          c.label,
                          style: AppTheme.monoStyle.copyWith(
                            fontSize: 11,
                            color: isCurrent ? AppTheme.cyan : Colors.white70,
                            fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 8),
            // Toolbar: filter + toggles + current folder actions
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 190,
                  child: TextField(
                    controller: _filterCtrl,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 16),
                      hintText: 'Filter in folder...',
                      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    ),
                  ),
                ),
                FilterChip(
                  label: const Text('Folders only', style: TextStyle(fontSize: 11.5)),
                  selected: _dirsOnly,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => setState(() => _dirsOnly = v),
                ),
                FilterChip(
                  label: const Text('Hidden', style: TextStyle(fontSize: 11.5)),
                  selected: _showHidden,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) {
                    setState(() => _showHidden = v);
                    _loadDir(b?.currentPath);
                  },
                ),
                if (_projectRoot.isNotEmpty)
                  FilterChip(
                    label: const Text('Relative to root', style: TextStyle(fontSize: 11.5)),
                    selected: _useRelative,
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) => setState(() => _useRelative = v),
                  ),
                if (b != null)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      foregroundColor: AppTheme.emerald,
                      side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.45)),
                    ),
                    onPressed: () {
                      final formatted = _formatCandidate(b.currentPath);
                      if (!_selected.contains(formatted)) {
                        setState(() => _selected.add(formatted));
                      }
                    },
                    icon: const Icon(Icons.add, size: 14),
                    label: const Text('Current folder', style: TextStyle(fontSize: 11.5)),
                  ),
                if (b != null && b.currentPath != _projectRoot)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      foregroundColor: AppTheme.gold,
                      side: BorderSide(color: AppTheme.gold.withValues(alpha: 0.45)),
                    ),
                    onPressed: _savingRoot ? null : _setAsProjectRoot,
                    icon: const Icon(Icons.push_pin_outlined, size: 14),
                    label: Text(_savingRoot ? 'Saving...' : 'Set Root', style: const TextStyle(fontSize: 11.5)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            // Directory entries list
            Container(
              height: 290,
              decoration: BoxDecoration(
                color: AppTheme.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.border),
              ),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.error_outline, color: AppTheme.rose, size: 28),
                              const SizedBox(height: 8),
                              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () => _loadDir(b?.homePath),
                                icon: const Icon(Icons.home_outlined, size: 16),
                                label: const Text('Go Home'),
                              ),
                            ],
                          ),
                        )
                      : visibleEntries.isEmpty
                          ? const Center(
                              child: Text('No matching entries', style: TextStyle(fontSize: 12.5, color: Colors.white54)),
                            )
                          : ListView.separated(
                              itemCount: visibleEntries.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (context, idx) {
                                final entry = visibleEntries[idx];
                                final checked = _isEntrySelected(entry);
                                return InkWell(
                                  onTap: entry.isDir ? () => _loadDir(entry.path) : () => _togglePath(entry.path),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    child: Row(
                                      children: [
                                        Checkbox(
                                          value: checked,
                                          visualDensity: VisualDensity.compact,
                                          onChanged: (_) => _togglePath(entry.path),
                                        ),
                                        Icon(
                                          entry.isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                                          size: 17,
                                          color: entry.isDir ? AppTheme.gold : Colors.white54,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            entry.isDir ? '${entry.name}/' : entry.name,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTheme.monoStyle.copyWith(
                                              fontSize: 12.5,
                                              color: entry.isDir ? Colors.white : Colors.white70,
                                              fontWeight: entry.isDir ? FontWeight.w600 : FontWeight.w400,
                                            ),
                                          ),
                                        ),
                                        if (entry.isDir)
                                          const Icon(Icons.chevron_right, size: 16, color: Colors.white38),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
            if (b != null && b.truncated)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Showing first ${b.entries.length} of ${b.total} entries. Use the filter box to narrow results.',
                  style: const TextStyle(fontSize: 11, color: AppTheme.amber),
                ),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  'Selected (${_selected.length})',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white70),
                ),
                const Spacer(),
                if (_selected.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _selected.clear()),
                    child: const Text('Clear all', style: TextStyle(fontSize: 11.5)),
                  ),
              ],
            ),
            if (_selected.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 82),
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in _selected)
                        InputChip(
                          label: Text(p, style: AppTheme.monoStyle.copyWith(fontSize: 11)),
                          backgroundColor: AppTheme.surface,
                          side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.4)),
                          visualDensity: VisualDensity.compact,
                          onDeleted: () => setState(() => _selected.remove(p)),
                        ),
                    ],
                  ),
                ),
              )
            else
              const Text(
                'Check folders or files above, or click "+ Current folder".',
                style: TextStyle(fontSize: 11.5, color: Colors.white38),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, (paths: List<String>.from(_selected), projectRoot: _projectRoot)),
          icon: const Icon(Icons.check, size: 16),
          label: Text('Apply (${_selected.length})'),
        ),
      ],
    );
  }
}

class _InlineLauncherChip extends StatelessWidget {
  final String label;
  final Color color;
  final bool highlighted;
  final double? maxWidth;

  const _InlineLauncherChip({
    required this.label,
    required this.color,
    this.highlighted = false,
    this.maxWidth,
  });

  @override
  Widget build(BuildContext context) {
    final textWidget = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTheme.monoStyle.copyWith(
        fontSize: 10,
        fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
        color: color,
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: highlighted ? color.withValues(alpha: 0.14) : AppTheme.bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: highlighted ? color.withValues(alpha: 0.45) : AppTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (maxWidth != null)
            ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth!), child: textWidget)
          else
            textWidget,
          const SizedBox(width: 2),
          Icon(Icons.arrow_drop_down, size: 13, color: color),
        ],
      ),
    );
  }
}
