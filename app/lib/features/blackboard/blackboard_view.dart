import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';

class BlackboardView extends ConsumerStatefulWidget {
  const BlackboardView({super.key});

  @override
  ConsumerState<BlackboardView> createState() => _BlackboardViewState();
}

class _BlackboardViewState extends ConsumerState<BlackboardView> {
  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  bool _pinned = false;
  String _inboxFilter = 'unread';
  String _mentionTarget = 'all';
  final _mentionMsgCtrl = TextEditingController();

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _mentionMsgCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const Center(child: Text('Select a project first.'));
    }
    final postsAsync = ref.watch(blackboardProvider);
    final rolesAsync = ref.watch(rolesProvider);
    final inboxAsync = ref.watch(humanInboxProvider);
    final roles = rolesAsync.asData?.value ?? [];

    return Row(
      children: [
        // Left: Shared Blackboard
        Expanded(
          flex: 3,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Shared Blackboard', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                        Text('Pinned rules, cross-agent announcements & threads', style: TextStyle(fontSize: 12, color: Colors.white60)),
                      ],
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => invalidateProjectData(ref),
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              // Composer
              Padding(
                padding: const EdgeInsets.all(16),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _titleCtrl,
                          decoration: const InputDecoration(labelText: 'Title (optional)'),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _contentCtrl,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Post to project blackboard (use @role or @all to notify)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final r in roles)
                                    ActionChip(
                                      label: Text('@${r.slug}', style: const TextStyle(fontSize: 11)),
                                      onPressed: () {
                                        _contentCtrl.text = '${_contentCtrl.text} @${r.slug} '.trimLeft();
                                      },
                                    ),
                                ],
                              ),
                            ),
                            Row(
                              children: [
                                Checkbox(
                                  value: _pinned,
                                  onChanged: (v) => setState(() => _pinned = v ?? false),
                                ),
                                const Text('Pin', style: TextStyle(fontSize: 12)),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: () async {
                                    if (_contentCtrl.text.trim().isEmpty) return;
                                    await ref.read(apiClientProvider).createBlackboardPost(
                                          projectId,
                                          title: _titleCtrl.text.trim(),
                                          content: _contentCtrl.text.trim(),
                                          pinned: _pinned,
                                        );
                                    _titleCtrl.clear();
                                    _contentCtrl.clear();
                                    setState(() => _pinned = false);
                                    invalidateProjectData(ref);
                                  },
                                  icon: const Icon(Icons.send, size: 16),
                                  label: const Text('Post'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: postsAsync.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Error: $e')),
                  data: (posts) {
                    if (posts.isEmpty) {
                      return const Center(child: Text('No blackboard posts yet.', style: TextStyle(color: Colors.white54)));
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: posts.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, idx) {
                        final p = posts[idx];
                        return Card(
                          color: p.pinned ? AppTheme.accent.withValues(alpha: 0.12) : AppTheme.card,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (p.pinned) ...[
                                      const Icon(Icons.push_pin, size: 15, color: Color(0xFFF59E0B)),
                                      const SizedBox(width: 6),
                                    ],
                                    Expanded(
                                      child: Text(
                                        p.title.isEmpty ? 'Update' : p.title,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                      ),
                                    ),
                                    StatusBadge(
                                      label: '@${p.authorRoleSlug.isEmpty ? "system" : p.authorRoleSlug}',
                                      color: AppTheme.clientColor(p.authorRoleSlug == 'human' ? 'human' : 'custom'),
                                    ),
                                    const SizedBox(width: 6),
                                    IconButton(
                                      tooltip: p.pinned ? 'Unpin' : 'Pin',
                                      icon: Icon(p.pinned ? Icons.push_pin : Icons.push_pin_outlined, size: 16),
                                      onPressed: () async {
                                        await ref.read(apiClientProvider).pinBlackboardPost(projectId, p.id, !p.pinned);
                                        invalidateProjectData(ref);
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                SelectableText(p.content, style: const TextStyle(fontSize: 13, height: 1.4)),
                              ],
                            ),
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
        const VerticalDivider(width: 1),
        // Right: @human Inbox + Direct Mention Sender
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Row(
                  children: [
                    const Text('@human Inbox', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'unread', label: Text('Unread')),
                        ButtonSegment(value: 'acked', label: Text('Acked')),
                        ButtonSegment(value: 'resolved', label: Text('Done')),
                      ],
                      selected: {_inboxFilter},
                      onSelectionChanged: (s) => setState(() => _inboxFilter = s.first),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: inboxAsync.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Error: $e')),
                  data: (mentions) {
                    final filtered = mentions.where((m) => m.status == _inboxFilter).toList();
                    if (filtered.isEmpty) {
                      return Center(child: Text('No $_inboxFilter mentions for @human', style: const TextStyle(color: Colors.white54)));
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, idx) {
                        final m = filtered[idx];
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    StatusBadge(label: m.sourceType, color: const Color(0xFF38BDF8)),
                                    const SizedBox(width: 6),
                                    Text('from @${m.fromRoleSlug.isEmpty ? "system" : m.fromRoleSlug}', style: const TextStyle(fontSize: 12, color: Colors.white60)),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(m.message, style: const TextStyle(fontSize: 13)),
                                if (m.status != 'resolved') ...[
                                  const SizedBox(height: 10),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      if (m.status == 'unread')
                                        TextButton(
                                          onPressed: () async {
                                            await ref.read(apiClientProvider).updateMention(projectId, m.id, 'acked');
                                            invalidateProjectData(ref);
                                          },
                                          child: const Text('Ack'),
                                        ),
                                      FilledButton.tonal(
                                        onPressed: () async {
                                          await ref.read(apiClientProvider).updateMention(projectId, m.id, 'resolved');
                                          invalidateProjectData(ref);
                                        },
                                        child: const Text('Resolve'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Direct Mention', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        DropdownButton<String>(
                          value: roles.any((r) => r.slug == _mentionTarget) || _mentionTarget == 'all' ? _mentionTarget : 'all',
                          items: [
                            const DropdownMenuItem(value: 'all', child: Text('@all')),
                            for (final r in roles) DropdownMenuItem(value: r.slug, child: Text('@${r.slug}')),
                          ],
                          onChanged: (v) => setState(() => _mentionTarget = v ?? 'all'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _mentionMsgCtrl,
                            decoration: const InputDecoration(hintText: 'Message or instruction...'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: () async {
                            if (_mentionMsgCtrl.text.trim().isEmpty) return;
                            await ref.read(apiClientProvider).sendMention(projectId, _mentionTarget, _mentionMsgCtrl.text.trim());
                            _mentionMsgCtrl.clear();
                            invalidateProjectData(ref);
                          },
                          icon: const Icon(Icons.send, size: 18),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
