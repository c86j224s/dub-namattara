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
      return const Center(child: Text('Select or create a project to manage roles & agents.'));
    }
    final rolesAsync = ref.watch(rolesProvider);
    final projectsAsync = ref.watch(projectsProvider);
    final currentProject = projectsAsync.asData?.value.where((p) => p.id == projectId).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Roles & Attached Agents', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  SizedBox(height: 2),
                  Text('Soft-ownership domains with 1:N attachable LLM sessions', style: TextStyle(fontSize: 12, color: Colors.white60)),
                ],
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _showRoleDialog(context, ref, projectId),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Role'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: rolesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (roles) => GridView.builder(
              padding: const EdgeInsets.all(20),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 430,
                mainAxisExtent: 280,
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
            ),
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
          width: 420,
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

    final tabs = {
      'Claude Code': '{\n  "mcpServers": {\n    "dub-namattara": {\n      "type": "http",\n      "url": "${urlFor('claude-code')}"\n    }\n  }\n}',
      'Codex': '[mcp_servers.dub_namattara]\nurl = "${urlFor('codex')}"',
      'Grok Build': '{\n  "mcpServers": {\n    "dub-namattara": {\n      "transport": "streamable-http",\n      "url": "${urlFor('grok-build')}"\n    }\n  }\n}',
      'Antigravity': '{\n  "mcpServers": {\n    "dub-namattara": {\n      "serverUrl": "${urlFor('antigravity')}"\n    }\n  }\n}',
    };

    await showDialog<void>(
      context: context,
      builder: (ctx) => DefaultTabController(
        length: tabs.length,
        child: AlertDialog(
          title: Text('Connect Agent to @$roleSlug'),
          content: SizedBox(
            width: 560,
            height: 260,
            child: Column(
              children: [
                TabBar(
                  isScrollable: true,
                  tabs: [for (final k in tabs.keys) Tab(text: k)],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final entry in tabs.entries)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppTheme.bg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: AppTheme.border),
                                ),
                                child: SelectableText(
                                  entry.value,
                                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: entry.value));
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(content: Text('Copied ${entry.key} config')),
                                  );
                                },
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('Copy Config'),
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
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: role.isHuman ? AppTheme.clientColor('human').withValues(alpha: 0.2) : AppTheme.accent.withValues(alpha: 0.2),
                  child: Icon(role.isHuman ? Icons.person : Icons.smart_toy_outlined, size: 18, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('@${role.slug}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      Text(role.name, style: const TextStyle(fontSize: 12, color: Colors.white60)),
                    ],
                  ),
                ),
                IconButton(tooltip: 'MCP Config', onPressed: onConfig, icon: const Icon(Icons.link, size: 18)),
                IconButton(tooltip: 'Edit Role', onPressed: onEdit, icon: const Icon(Icons.edit_outlined, size: 18)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              role.description.isEmpty ? 'No description' : role.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 8),
            if (role.scope.paths.isNotEmpty || role.scope.tags.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final p in role.scope.paths) StatusBadge(label: p, color: const Color(0xFF38BDF8)),
                  for (final t in role.scope.tags) StatusBadge(label: '#$t', color: const Color(0xFF94A3B8)),
                ],
              ),
            const Spacer(),
            const Divider(height: 16),
            Text('Attached Sessions (${role.sessions.length})', style: const TextStyle(fontSize: 11, color: Colors.white60)),
            const SizedBox(height: 6),
            if (role.sessions.isEmpty)
              const Text('No active agents attached', style: TextStyle(fontSize: 12, color: Colors.white38))
            else
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: role.sessions.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final s = role.sessions[idx];
                    final col = AppTheme.clientColor(s.clientType);
                    return Chip(
                      backgroundColor: col.withValues(alpha: 0.14),
                      side: BorderSide(color: col.withValues(alpha: 0.5)),
                      label: Text('${s.clientLabel} (${s.clientType})', style: TextStyle(fontSize: 11, color: col)),
                      deleteIcon: const Icon(Icons.link_off, size: 14),
                      onDeleted: () => onDetachSession(s.id),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
