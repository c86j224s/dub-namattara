import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class RolesView extends ConsumerWidget {
  const RolesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const EmptyStatePanel(
        icon: Icons.groups_outlined,
        title: 'No Project Selected',
        subtitle: 'Select or create a project to manage roles & attached agents.',
      );
    }
    final rolesAsync = ref.watch(rolesProvider);
    final projectsAsync = ref.watch(projectsProvider);
    final currentProject = projectsAsync.asData?.value.where((p) => p.id == projectId).firstOrNull;
    final rolesList = rolesAsync.asData?.value ?? const <Role>[];
    final totalSessions = rolesList.fold<int>(0, (sum, r) => sum + r.sessions.length);
    final activeClients = rolesList.expand((r) => r.sessions.map((s) => s.clientType)).toSet().length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ViewHeader(
          icon: Icons.groups,
          iconColor: AppTheme.gold,
          title: 'Roles & Attached Agents',
          subtitle: 'Soft-ownership domains with 1:N attachable heterogeneous LLM sessions',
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
            FilledButton.icon(
              onPressed: () => _showRoleDialog(context, ref, projectId),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('New Role'),
            ),
          ],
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
                    onPressed: () => _showRoleDialog(context, ref, projectId),
                    icon: const Icon(Icons.add),
                    label: const Text('New Role'),
                  ),
                );
              }
              return GridView.builder(
                padding: const EdgeInsets.all(20),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 440,
                  mainAxisExtent: 356,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                itemCount: roles.length,
                itemBuilder: (context, idx) {
                  final role = roles[idx];
                  return _RoleCard(
                    role: role,
                    projectSlug: currentProject?.slug ?? projectId,
                    onEdit: () => _showRoleDialog(context, ref, projectId, existing: role),
                    onConfig: () => _showMcpConfigDialog(context, ref, currentProject?.slug ?? projectId, role.slug),
                    onDetachSession: (sid) async {
                      await ref.read(apiClientProvider).detachSession(projectId, sid);
                      invalidateProjectData(ref);
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showRoleDialog(BuildContext context, WidgetRef ref, String projectId, {Role? existing}) async {
    final slugCtrl = TextEditingController(text: existing?.slug ?? '');
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final pathsCtrl = TextEditingController(text: existing?.scope.paths.join(', ') ?? '');
    final tagsCtrl = TextEditingController(text: existing?.scope.tags.join(', ') ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Create Role' : 'Edit Role @${existing.slug}'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: slugCtrl,
                enabled: existing == null,
                decoration: const InputDecoration(labelText: 'Slug (e.g. backend, frontend, qa)'),
              ),
              const SizedBox(height: 10),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Display Name')),
              const SizedBox(height: 10),
              TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Responsibilities')),
              const SizedBox(height: 10),
              TextField(controller: pathsCtrl, decoration: const InputDecoration(labelText: 'Owned Paths (comma separated)')),
              const SizedBox(height: 10),
              TextField(controller: tagsCtrl, decoration: const InputDecoration(labelText: 'Domain Tags (comma separated)')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      List<String> splitCsv(String s) => s.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      await ref.read(apiClientProvider).upsertRole(
            projectId,
            roleId: existing?.id,
            slug: slugCtrl.text.trim(),
            name: nameCtrl.text.trim(),
            description: descCtrl.text.trim(),
            scope: RoleScope(paths: splitCsv(pathsCtrl.text), tags: splitCsv(tagsCtrl.text)),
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
              Text('Connect Agent to @$roleSlug'),
            ],
          ),
          content: SizedBox(
            width: 580,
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
                    'Optional URL params: &model=claude-opus-4-6&effort=high',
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
  final VoidCallback onEdit;
  final VoidCallback onConfig;
  final Future<void> Function(String sessionId) onDetachSession;

  const _RoleCard({
    required this.role,
    required this.projectSlug,
    required this.onEdit,
    required this.onConfig,
    required this.onDetachSession,
  });

  @override
  Widget build(BuildContext context) {
    final roleCol = AppTheme.roleColor(role.slug);
    final isOnline = role.sessions.isNotEmpty;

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
                                          'ONLINE · ${role.sessions.length}',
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
                  const SizedBox(height: 10),
                  Text(
                    role.description.isEmpty ? 'No description provided.' : role.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Colors.white70, height: 1.35),
                  ),
                  const SizedBox(height: 10),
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
                    height: 86,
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
                  const SizedBox(height: 10),
                  Row(
                    children: [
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
          Tooltip(
            message: 'Detach session',
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: onDetach,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.close, size: 14, color: col),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
