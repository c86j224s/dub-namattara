import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class ActivityView extends ConsumerWidget {
  const ActivityView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const Center(child: Text('Select a project first.'));
    }
    final crossOnly = ref.watch(crossDomainOnlyProvider);
    final activityAsync = ref.watch(activityProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Live Activity Feed', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  Text('Real-time SSE stream across all attached agents & human actions', style: TextStyle(fontSize: 12, color: Colors.white60)),
                ],
              ),
              const Spacer(),
              FilterChip(
                label: const Text('Cross-domain only'),
                selected: crossOnly,
                onSelected: (v) => ref.read(crossDomainOnlyProvider.notifier).toggle(v),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => ref.invalidate(activityProvider),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: activityAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (events) {
              if (events.isEmpty) {
                return const Center(child: Text('No activity events yet.', style: TextStyle(color: Colors.white54)));
              }
              return ListView.separated(
                padding: const EdgeInsets.all(20),
                itemCount: events.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, idx) {
                  final ev = events[idx];
                  final clientCol = AppTheme.clientColor(ev.clientType);
                  return Card(
                    color: ev.crossDomain ? const Color(0xFFF59E0B).withValues(alpha: 0.1) : AppTheme.card,
                    child: ListTile(
                      leading: Icon(
                        ev.crossDomain ? Icons.warning_amber_rounded : Icons.bolt,
                        color: ev.crossDomain ? const Color(0xFFF59E0B) : clientCol,
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              ev.summary,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (ev.crossDomain) ...[
                            const SizedBox(width: 8),
                            const StatusBadge(label: 'CROSS-DOMAIN', color: Color(0xFFF59E0B)),
                          ],
                        ],
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            Text(ev.action, style: const TextStyle(fontSize: 11, color: Colors.white54)),
                            if (ev.actorRoleSlug.isNotEmpty)
                              Text('@${ev.actorRoleSlug}', style: const TextStyle(fontSize: 11, color: Colors.white70)),
                            if (ev.clientType.isNotEmpty)
                              Text('[${ev.clientType}]', style: TextStyle(fontSize: 11, color: clientCol)),
                            Text(ev.createdAt.toLocal().toString().substring(11, 19), style: const TextStyle(fontSize: 11, color: Colors.white38)),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
