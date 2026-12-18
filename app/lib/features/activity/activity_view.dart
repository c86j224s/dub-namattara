import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class ActivityView extends ConsumerWidget {
  const ActivityView({super.key});

  String _displayText(ActivityEvent ev) {
    if (ev.action == 'mention.created') {
      final fullMsg = ev.payload['message'];
      if (fullMsg is String && fullMsg.isNotEmpty) {
        final colonIdx = ev.summary.indexOf(': ');
        if (colonIdx > 0) {
          return '${ev.summary.substring(0, colonIdx + 2)}$fullMsg';
        }
        return fullMsg;
      }
    }
    return ev.summary;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const EmptyStatePanel(
        icon: Icons.bolt,
        title: 'No Project Selected',
        subtitle: 'Select a project to inspect the live activity timeline.',
      );
    }
    final crossOnly = ref.watch(crossDomainOnlyProvider);
    final activityAsync = ref.watch(activityProvider);
    final eventsList = activityAsync.asData?.value ?? const [];
    final crossCount = eventsList.where((e) => e.crossDomain).length;

    final isMobile = AppLayout.isMobile(context);

    return Column(
      children: [
        ViewHeader(
          icon: Icons.bolt,
          iconColor: AppTheme.cyan,
          title: 'Live Activity Feed',
          subtitle: 'Real-time SSE event timeline across attached agents & human decisions',
          metrics: [
            MetricPill(label: 'events', value: '${eventsList.length}', color: AppTheme.cyan),
            if (crossCount > 0)
              MetricPill(label: 'cross-domain', value: '$crossCount', color: AppTheme.amber),
          ],
          actions: [
            FilterChip(
              avatar: Icon(
                Icons.warning_amber_rounded,
                size: 15,
                color: crossOnly ? AppTheme.amber : Colors.white54,
              ),
              label: const Text('Cross-domain only', style: TextStyle(fontSize: 12)),
              selected: crossOnly,
              selectedColor: AppTheme.amber.withValues(alpha: 0.18),
              side: BorderSide(
                color: crossOnly ? AppTheme.amber.withValues(alpha: 0.65) : AppTheme.borderBright,
              ),
              onSelected: (v) => ref.read(crossDomainOnlyProvider.notifier).toggle(v),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: () => ref.invalidate(activityProvider),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        Expanded(
          child: activityAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (events) {
              if (events.isEmpty) {
                return const EmptyStatePanel(
                  icon: Icons.bolt_outlined,
                  title: 'No activity events yet.',
                  subtitle: 'Agent actions, DAG transitions, and cross-domain warnings appear here live.',
                );
              }
              return ListView.builder(
                padding: EdgeInsets.all(isMobile ? 12 : 20),
                itemCount: events.length,
                itemBuilder: (context, idx) {
                  final ev = events[idx];
                  final clientCol = AppTheme.clientColor(ev.clientType);
                  final isRejected = ev.action == 'session.attach_rejected';
                  final nodeCol = isRejected
                      ? AppTheme.rose
                      : (ev.crossDomain ? AppTheme.amber : clientCol);
                  final isFirst = idx == 0;
                  final isLast = idx == events.length - 1;

                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Timeline rail & glowing node dot
                        SizedBox(
                          width: isMobile ? 22 : 32,
                          child: Column(
                            children: [
                              Expanded(
                                flex: 1,
                                child: Container(
                                  width: 2,
                                  color: isFirst ? Colors.transparent : AppTheme.border,
                                ),
                              ),
                              Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: nodeCol.withValues(alpha: 0.22),
                                  border: Border.all(color: nodeCol, width: 2),
                                  boxShadow: [
                                    BoxShadow(
                                      color: nodeCol.withValues(alpha: 0.35),
                                      blurRadius: 8,
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                flex: 3,
                                child: Container(
                                  width: 2,
                                  color: isLast ? Colors.transparent : AppTheme.border,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
                            child: HoverCard(
                              accentColor: isRejected ? AppTheme.rose : (ev.crossDomain ? AppTheme.amber : nodeCol),
                              highlighted: isRejected || ev.crossDomain,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: SelectableText(
                                          _displayText(ev),
                                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.4),
                                        ),
                                      ),
                                      if (isRejected) ...[
                                        const SizedBox(width: 8),
                                        const StatusBadge(
                                          label: 'BLOCKED',
                                          color: AppTheme.rose,
                                          icon: Icons.block,
                                        ),
                                      ] else if (ev.crossDomain) ...[
                                        const SizedBox(width: 8),
                                        const StatusBadge(
                                          label: 'CROSS-DOMAIN',
                                          color: AppTheme.amber,
                                          icon: Icons.warning_amber_rounded,
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppTheme.bg,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: AppTheme.border),
                                        ),
                                        child: Text(
                                          ev.action,
                                          style: AppTheme.monoStyle.copyWith(fontSize: 10.5, color: Colors.white70),
                                        ),
                                      ),
                                      if (ev.actorRoleSlug.isNotEmpty)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            RoleAvatar(
                                              slug: ev.actorRoleSlug,
                                              isHuman: ev.actorRoleSlug == 'human',
                                              size: 18,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              '@${ev.actorRoleSlug}',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppTheme.roleColor(ev.actorRoleSlug),
                                              ),
                                            ),
                                          ],
                                        ),
                                      if (ev.clientType.isNotEmpty)
                                        StatusBadge(label: ev.clientType, color: clientCol, dot: true),
                                      Text(
                                        '${AppTheme.relativeTime(ev.createdAt)} · ${ev.createdAt.toLocal().toString().substring(11, 19)}',
                                        style: AppTheme.monoStyle.copyWith(fontSize: 10.5, color: Colors.white38),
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
