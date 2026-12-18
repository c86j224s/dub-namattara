import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models.dart';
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
  bool _leftCollapsed = false;
  int _mobilePaneIndex = 0;
  bool _composerExpanded = true;
  final Set<String> _collapsedPosts = <String>{};

  final _mentionMsgCtrl = TextEditingController();
  final ScrollController _chatScrollCtrl = ScrollController();
  bool _showJumpToBottom = false;

  String? _replyingMentionId;
  final _inlineReplyCtrl = TextEditingController();
  final _inlineReplyFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _mentionMsgCtrl.addListener(_onDirectMentionChanged);
    _chatScrollCtrl.addListener(_onChatScroll);
  }

  void _onDirectMentionChanged() {
    if (mounted) setState(() {});
  }

  void _onChatScroll() {
    if (!_chatScrollCtrl.hasClients) return;
    final pos = _chatScrollCtrl.position;
    final showJump = pos.pixels > 240;
    if (showJump != _showJumpToBottom && mounted) {
      setState(() => _showJumpToBottom = showJump);
    }
    if (pos.maxScrollExtent - pos.pixels < 220) {
      ref.read(humanChatProvider.notifier).loadOlder();
    }
  }

  void _scrollToLatest() {
    if (!_chatScrollCtrl.hasClients) return;
    _chatScrollCtrl.animateTo(
      0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _mentionMsgCtrl.removeListener(_onDirectMentionChanged);
    _chatScrollCtrl.removeListener(_onChatScroll);
    _chatScrollCtrl.dispose();
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    _mentionMsgCtrl.dispose();
    _inlineReplyCtrl.dispose();
    _inlineReplyFocus.dispose();
    super.dispose();
  }

  List<String> _mentionCandidates(List<Role> roles) {
    final out = <String>['all'];
    for (final r in roles) {
      if (!out.contains(r.slug)) {
        out.add(r.slug);
      }
    }
    return out;
  }

  List<String> _extractTargets(String text, List<Role> roles, {String defaultTarget = 'all'}) {
    final valid = <String>{'all', for (final r in roles) r.slug.toLowerCase()};
    final matches = RegExp(r'@([a-zA-Z0-9_-]+)').allMatches(text);
    final result = <String>[];
    for (final m in matches) {
      final slug = (m.group(1) ?? '').toLowerCase();
      if (!valid.contains(slug)) continue;
      if (slug == 'all') return const ['all'];
      if (!result.contains(slug)) result.add(slug);
    }
    return result.isEmpty ? [defaultTarget] : result;
  }

  Future<void> _submitBlackboardPost(String projectId) async {
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) return;
    await ref.read(apiClientProvider).createBlackboardPost(
          projectId,
          title: _titleCtrl.text.trim(),
          content: content,
          pinned: _pinned,
        );
    _titleCtrl.clear();
    _contentCtrl.clear();
    setState(() => _pinned = false);
    invalidateProjectData(ref);
  }

  Future<void> _submitDirectMention(String projectId, List<Role> roles, String defaultTarget) async {
    final msg = _mentionMsgCtrl.text.trim();
    if (msg.isEmpty) return;
    final targets = _extractTargets(msg, roles, defaultTarget: defaultTarget);
    await ref.read(apiClientProvider).sendMentions(projectId, targets, msg);
    _mentionMsgCtrl.clear();
    invalidateProjectData(ref);
    _scrollToLatest();
  }

  Future<void> _createDefaultChiefRole(BuildContext context, String projectId) async {
    try {
      await ref.read(apiClientProvider).upsertRole(
            projectId,
            slug: 'chief',
            name: 'Chief of Staff',
            description:
                'Outer-loop coordinator & human delegate — works interactively via Claude Code/Codex CLI or autonomously in Autopilot mode',
            scope: RoleScope(tags: const ['orchestration', 'knowledge', 'delegation']),
          );
      ref.read(chatChannelProvider.notifier).select('chief');
      invalidateProjectData(ref);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to create @chief: $e')));
      }
    }
  }

  Future<void> _markAllHumanUnreadRead(BuildContext context, String projectId) async {
    try {
      final updated = await ref.read(apiClientProvider).bulkUpdateMentions(
            projectId,
            targetRole: 'human',
            allUnread: true,
            status: 'resolved',
          );
      invalidateProjectData(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Marked $updated @human mention(s) resolved'), duration: const Duration(seconds: 2)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Bulk update failed: $e')));
      }
    }
  }

  Future<void> _delegateAllUnreadToChief(BuildContext context, String projectId, int unreadCount) async {
    try {
      await ref.read(apiClientProvider).sendMention(
            projectId,
            'chief',
            'Please inspect @human unread inbox via inbox_list(role="human", status="unread") ($unreadCount item(s)), handle/reply on @human\'s behalf where clear (prefixed [via @chief]), and summarize anything needing my decision.',
          );
      invalidateProjectData(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Delegated unread @human inbox to @chief'), duration: Duration(seconds: 2)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delegation failed: $e')));
      }
    }
  }

  Future<void> _delegateSingleMentionToChief(BuildContext context, String projectId, Mention m) async {
    try {
      final from = m.fromRoleSlug.isEmpty ? 'system' : m.fromRoleSlug;
      await ref.read(apiClientProvider).sendMention(
            projectId,
            'chief',
            'Please handle @human mention ${m.id} from @$from on my behalf (use inbox_update) or summarize your recommendation:\n"${m.message}"',
          );
      invalidateProjectData(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Asked @chief to handle mention from @$from'), duration: const Duration(seconds: 2)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delegation failed: $e')));
      }
    }
  }

  Future<void> _submitInlineReply(String projectId, Mention m) async {
    final text = _inlineReplyCtrl.text.trim();
    if (text.isEmpty) return;
    if (m.fromRoleSlug.isNotEmpty && m.fromRoleSlug != 'human') {
      await ref.read(apiClientProvider).updateMention(projectId, m.id, 'resolved', reply: text);
      ref.read(humanChatProvider.notifier).patchStatus(m.id, 'resolved');
    } else {
      await ref.read(apiClientProvider).sendMentions(projectId, const ['all'], text);
      if (m.status != 'resolved') {
        await ref.read(apiClientProvider).updateMention(projectId, m.id, 'resolved');
        ref.read(humanChatProvider.notifier).patchStatus(m.id, 'resolved');
      }
    }
    _inlineReplyCtrl.clear();
    setState(() => _replyingMentionId = null);
    invalidateProjectData(ref);
    _scrollToLatest();
  }

  Future<void> _updateMentionWithReply(String projectId, Mention m, String status, String reply) async {
    await ref.read(apiClientProvider).updateMention(projectId, m.id, status, reply: reply);
    ref.read(humanChatProvider.notifier).patchStatus(m.id, status);
    if (_replyingMentionId == m.id) {
      setState(() => _replyingMentionId = null);
    }
    invalidateProjectData(ref);
  }

  Future<void> _holdMention(String projectId, Mention m) => _updateMentionWithReply(
        projectId,
        m,
        'acked',
        'On hold by @human — please wait for further instruction.',
      );

  Future<void> _approveMention(String projectId, Mention m) => _updateMentionWithReply(
        projectId,
        m,
        'resolved',
        'Approved by @human — proceed.',
      );

  void _toggleInlineReply(Mention m) {
    setState(() {
      if (_replyingMentionId == m.id) {
        _replyingMentionId = null;
      } else {
        _replyingMentionId = m.id;
        _inlineReplyCtrl.clear();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _inlineReplyFocus.requestFocus();
        });
      }
    });
  }

  List<_ChatEntry> _groupChatEntries(List<Mention> mentions, String channel) {
    final entries = <_ChatEntry>[];
    for (final m in mentions) {
      final isOutgoing = channel == 'all'
          ? (m.fromRoleSlug == 'human' || m.fromRoleSlug == 'chief')
          : (m.fromRoleSlug == channel && m.targetRoleSlug != channel);
      if (isOutgoing) {
        if (entries.isNotEmpty && entries.last.isOutgoing) {
          final prev = entries.last.targets.first;
          if (prev.fromRoleSlug == m.fromRoleSlug &&
              prev.message == m.message &&
              prev.createdAt.difference(m.createdAt).abs().inSeconds <= 2) {
            entries.last.targets.add(m);
            continue;
          }
        }
        entries.add(_ChatEntry.outgoing([m]));
      } else {
        entries.add(_ChatEntry.incoming(m));
      }
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final projectId = ref.watch(selectedProjectIdProvider);
    if (projectId == null) {
      return const Center(child: Text('Select a project first.'));
    }
    final postsAsync = ref.watch(blackboardProvider);
    final rolesAsync = ref.watch(rolesProvider);
    final unreadInbox = ref.watch(humanInboxProvider).asData?.value ?? const <Mention>[];
    final chatState = ref.watch(humanChatProvider);
    final selectedChannel = ref.watch(chatChannelProvider);
    final roles = rolesAsync.asData?.value ?? [];
    final hasChief = roles.any((r) => r.slug == 'chief');
    final channel = (roles.isNotEmpty &&
            selectedChannel != 'human' &&
            selectedChannel != 'all' &&
            !roles.any((r) => r.slug == selectedChannel))
        ? 'human'
        : selectedChannel;
    if (channel != selectedChannel) {
      Future.microtask(() {
        if (mounted) ref.read(chatChannelProvider.notifier).select('human');
      });
    }

    final defaultTarget = (channel != 'human' && channel != 'all') ? channel : 'all';
    final candidates = _mentionCandidates(roles);
    final liveTargets = _extractTargets(_mentionMsgCtrl.text, roles, defaultTarget: defaultTarget);
    final hasExplicitTargets = RegExp(r'@([a-zA-Z0-9_-]+)').allMatches(_mentionMsgCtrl.text).any(
          (m) => candidates.contains((m.group(1) ?? '').toLowerCase()),
        );
    final entries = _groupChatEntries(chatState.mentions, channel);
    final ackedCount = chatState.mentions.where((m) => m.targetRoleSlug == 'human' && m.status == 'acked').length;
    final onlineRoleSlugs = {for (final r in roles) if (r.sessions.isNotEmpty) r.slug};
    final isCompact = AppLayout.isCompact(context);
    final isMobile = AppLayout.isMobile(context);

    Widget buildBlackboardPane({required bool showCollapseButton}) => Column(
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(isCompact ? 12 : 20, 12, isCompact ? 10 : 14, 12),
              decoration: const BoxDecoration(
                color: AppTheme.surface,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppTheme.gold.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.gold.withValues(alpha: 0.4)),
                    ),
                    child: const Icon(Icons.dashboard_customize_outlined, size: 17, color: AppTheme.gold),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                'Shared Blackboard',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: isCompact ? 15.5 : 18, fontWeight: FontWeight.w700),
                              ),
                            ),
                            if ((postsAsync.asData?.value ?? const []).any((p) => p.pinned)) ...[
                              const SizedBox(width: 8),
                              MetricPill(
                                label: 'pinned',
                                value: '${postsAsync.asData!.value.where((p) => p.pinned).length}',
                                color: AppTheme.gold,
                              ),
                            ],
                          ],
                        ),
                        const Text(
                          'Pinned rules, cross-agent announcements & threads',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: Colors.white54),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: _composerExpanded ? 'Collapse composer' : 'Expand composer',
                    onPressed: () => setState(() => _composerExpanded = !_composerExpanded),
                    icon: Icon(_composerExpanded ? Icons.edit_off_outlined : Icons.edit_note),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: () => invalidateProjectData(ref),
                    icon: const Icon(Icons.refresh),
                  ),
                  if (showCollapseButton)
                    IconButton(
                      tooltip: 'Collapse Shared Blackboard',
                      onPressed: () => setState(() => _leftCollapsed = true),
                      icon: const Icon(Icons.chevron_left),
                    ),
                ],
              ),
            ),
                if (_composerExpanded)
                  Padding(
                    padding: EdgeInsets.all(isMobile ? 10 : 16),
                    child: Container(
                      padding: EdgeInsets.all(isMobile ? 11 : 14),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.borderBright),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _titleCtrl,
                            decoration: const InputDecoration(labelText: 'Title (optional)'),
                          ),
                          const SizedBox(height: 8),
                          _MentionTextField(
                            controller: _contentCtrl,
                            candidates: candidates,
                            maxLines: 3,
                            showAbove: false,
                            labelText: 'Post to project blackboard (@ to autocomplete, Cmd/Ctrl+Enter to post)',
                            onSubmit: () => _submitBlackboardPost(projectId),
                          ),
                          const SizedBox(height: 10),
                          if (isMobile) ...[
                            if (roles.isNotEmpty) ...[
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final r in roles)
                                    ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: RoleAvatar(slug: r.slug, isHuman: r.isHuman, size: 18),
                                      label: Text('@${r.slug}', style: const TextStyle(fontSize: 11)),
                                      onPressed: () {
                                        _contentCtrl.text = '${_contentCtrl.text} @${r.slug} '.trimLeft();
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                            ],
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Checkbox(
                                  value: _pinned,
                                  onChanged: (v) => setState(() => _pinned = v ?? false),
                                ),
                                const Text('Pin', style: TextStyle(fontSize: 12)),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: () => _submitBlackboardPost(projectId),
                                  icon: const Icon(Icons.send, size: 15),
                                  label: const Text('Post'),
                                ),
                              ],
                            ),
                          ] else
                            Row(
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      for (final r in roles)
                                        ActionChip(
                                          visualDensity: VisualDensity.compact,
                                          avatar: RoleAvatar(slug: r.slug, isHuman: r.isHuman, size: 18),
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
                                      onPressed: () => _submitBlackboardPost(projectId),
                                      icon: const Icon(Icons.send, size: 15),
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
                Expanded(
                  child: postsAsync.when(
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(child: Text('Error: $e')),
                    data: (posts) {
                      if (posts.isEmpty) {
                        return const EmptyStatePanel(
                          icon: Icons.forum_outlined,
                          title: 'No blackboard posts yet.',
                          subtitle: 'Pin architectural rules or broadcast milestones to all agents.',
                        );
                      }
                      return ListView.separated(
                        padding: EdgeInsets.fromLTRB(isMobile ? 10 : 16, _composerExpanded ? 0 : 14, isMobile ? 10 : 16, 16),
                        itemCount: posts.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, idx) {
                          final p = posts[idx];
                          final collapsed = _collapsedPosts.contains(p.id);
                          final authorSlug = p.authorRoleSlug.isEmpty ? 'system' : p.authorRoleSlug;
                          final isThreadReply = p.parentPostId.isNotEmpty;

                          final titleTap = InkWell(
                            onTap: () {
                              setState(() {
                                if (collapsed) {
                                  _collapsedPosts.remove(p.id);
                                } else {
                                  _collapsedPosts.add(p.id);
                                }
                              });
                            },
                            child: Text(
                              p.title.isEmpty ? 'Update' : p.title,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                            ),
                          );
                          final pinBtn = IconButton(
                            tooltip: p.pinned ? 'Unpin' : 'Pin',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              p.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                              size: 16,
                              color: p.pinned ? AppTheme.gold : Colors.white54,
                            ),
                            onPressed: () async {
                              await ref.read(apiClientProvider).pinBlackboardPost(projectId, p.id, !p.pinned);
                              invalidateProjectData(ref);
                            },
                          );
                          final collapseBtn = IconButton(
                            tooltip: collapsed ? 'Expand post' : 'Collapse post',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(collapsed ? Icons.expand_more : Icons.expand_less, size: 18),
                            onPressed: () {
                              setState(() {
                                if (collapsed) {
                                  _collapsedPosts.remove(p.id);
                                } else {
                                  _collapsedPosts.add(p.id);
                                }
                              });
                            },
                          );

                          final card = HoverCard(
                            accentColor: p.pinned ? AppTheme.gold : AppTheme.roleColor(authorSlug),
                            highlighted: p.pinned,
                            padding: EdgeInsets.all(isMobile ? 12 : 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (isMobile) ...[
                                  Row(
                                    children: [
                                      Expanded(child: titleTap),
                                      pinBtn,
                                      collapseBtn,
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      if (p.pinned)
                                        const StatusBadge(
                                          label: 'PINNED RULE',
                                          color: AppTheme.gold,
                                          icon: Icons.push_pin,
                                        ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          RoleAvatar(slug: authorSlug, isHuman: authorSlug == 'human', size: 20),
                                          const SizedBox(width: 5),
                                          Text(
                                            '@$authorSlug',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppTheme.roleColor(authorSlug),
                                            ),
                                          ),
                                        ],
                                      ),
                                      Text(
                                        AppTheme.relativeTime(p.createdAt),
                                        style: const TextStyle(fontSize: 11, color: Colors.white38),
                                      ),
                                    ],
                                  ),
                                ] else
                                  Row(
                                    children: [
                                      if (p.pinned) ...[
                                        const StatusBadge(
                                          label: 'PINNED RULE',
                                          color: AppTheme.gold,
                                          icon: Icons.push_pin,
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(child: titleTap),
                                      RoleAvatar(slug: authorSlug, isHuman: authorSlug == 'human', size: 22),
                                      const SizedBox(width: 6),
                                      Text(
                                        '@$authorSlug',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.roleColor(authorSlug),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        AppTheme.relativeTime(p.createdAt),
                                        style: const TextStyle(fontSize: 11, color: Colors.white38),
                                      ),
                                      const SizedBox(width: 4),
                                      pinBtn,
                                      collapseBtn,
                                    ],
                                  ),
                                if (!collapsed) ...[
                                  const SizedBox(height: 8),
                                  SelectableText(p.content, style: const TextStyle(fontSize: 13.5, height: 1.45, color: Colors.white)),
                                ],
                              ],
                            ),
                          );

                          if (!isThreadReply) return card;
                          return Padding(
                            padding: const EdgeInsets.only(left: 18),
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(color: AppTheme.accent.withValues(alpha: 0.45), width: 2),
                                ),
                              ),
                              padding: const EdgeInsets.only(left: 12),
                              child: card,
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            );

    Widget buildChatPane() => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: EdgeInsets.fromLTRB(isCompact ? 12 : 16, 12, isCompact ? 12 : 16, 10),
              decoration: const BoxDecoration(
                color: AppTheme.surface,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _ChatHeaderIcon(channel: channel),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          channel == 'human'
                              ? '@human Chat'
                              : channel == 'all'
                                  ? 'All Agent Comms'
                                  : '@$channel Comms',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: isCompact ? 15.5 : 17, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (!isMobile && channel == 'human' && unreadInbox.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        StatusBadge(label: '${unreadInbox.length} unread', color: const Color(0xFFEC4899), dot: true),
                      ],
                      if (!isMobile && channel == 'human' && ackedCount > 0) ...[
                        const SizedBox(width: 6),
                        StatusBadge(label: '$ackedCount acked', color: AppTheme.amber, dot: true),
                      ],
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Text(
                          '${chatState.mentions.length}${chatState.hasMore ? '+' : ''} msgs',
                          style: AppTheme.monoStyle.copyWith(fontSize: 10.5, color: Colors.white54),
                        ),
                      ),
                    ],
                  ),
                  if (isMobile && channel == 'human' && (unreadInbox.isNotEmpty || ackedCount > 0)) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (unreadInbox.isNotEmpty)
                          StatusBadge(label: '${unreadInbox.length} unread', color: const Color(0xFFEC4899), dot: true),
                        if (ackedCount > 0)
                          StatusBadge(label: '$ackedCount acked', color: AppTheme.amber, dot: true),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                          _ChannelChip(
                            label: '@human',
                            color: const Color(0xFFEC4899),
                            selected: channel == 'human',
                            badgeCount: unreadInbox.length,
                            onTap: () => ref.read(chatChannelProvider.notifier).select('human'),
                          ),
                          const SizedBox(width: 6),
                          if (hasChief)
                            _ChannelChip(
                              label: '@chief',
                              color: AppTheme.gold,
                              selected: channel == 'chief',
                              online: onlineRoleSlugs.contains('chief'),
                              onTap: () => ref.read(chatChannelProvider.notifier).select('chief'),
                            )
                          else
                            _ChannelChip(
                              label: '+ @chief',
                              color: AppTheme.gold,
                              selected: false,
                              dashedHint: true,
                              onTap: () => _createDefaultChiefRole(context, projectId),
                            ),
                          const SizedBox(width: 6),
                          _ChannelChip(
                            label: 'All',
                            color: const Color(0xFF38BDF8),
                            selected: channel == 'all',
                            onTap: () => ref.read(chatChannelProvider.notifier).select('all'),
                          ),
                          for (final r in roles)
                            if (r.slug != 'human' && r.slug != 'chief') ...[
                              const SizedBox(width: 6),
                              _ChannelChip(
                                label: '@${r.slug}',
                                color: AppTheme.roleColor(r.slug),
                                selected: channel == r.slug,
                                online: r.sessions.isNotEmpty,
                                onTap: () => ref.read(chatChannelProvider.notifier).select(r.slug),
                              ),
                            ],
                        ],
                      ),
                    ),
                    if (channel == 'human' && unreadInbox.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              foregroundColor: AppTheme.emerald,
                              side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.45)),
                            ),
                            onPressed: () => _markAllHumanUnreadRead(context, projectId),
                            icon: const Icon(Icons.done_all, size: 14),
                            label: Text('Mark all read (${unreadInbox.length})', style: const TextStyle(fontSize: 11.5)),
                          ),
                          if (hasChief)
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                backgroundColor: AppTheme.gold.withValues(alpha: 0.16),
                                foregroundColor: AppTheme.gold,
                              ),
                              onPressed: () => _delegateAllUnreadToChief(context, projectId, unreadInbox.length),
                              icon: const Icon(Icons.forward_to_inbox, size: 14),
                              label: const Text('Delegate → @chief', style: TextStyle(fontSize: 11.5)),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: DotGridBackground(
                  dotColor: Colors.white.withValues(alpha: 0.035),
                  child: chatState.isLoadingInitial && chatState.mentions.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : chatState.error != null && chatState.mentions.isEmpty
                          ? Center(child: Text('Error: ${chatState.error}'))
                          : entries.isEmpty
                              ? const EmptyStatePanel(
                                  icon: Icons.mark_chat_unread_outlined,
                                  title: 'No messages yet.',
                                  subtitle: 'Mention @role or @all below to message agents.',
                                )
                              : Stack(
                                  children: [
                                    ListView.builder(
                                      controller: _chatScrollCtrl,
                                      reverse: true,
                                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                                      itemCount: entries.length + 1,
                                      itemBuilder: (context, idx) {
                                        if (idx == entries.length) {
                                          return Padding(
                                            padding: const EdgeInsets.only(bottom: 12),
                                            child: Center(
                                              child: chatState.isLoadingOlder
                                                  ? const Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                                                        SizedBox(width: 8),
                                                        Text('Loading older messages...', style: TextStyle(fontSize: 12, color: Colors.white54)),
                                                      ],
                                                    )
                                                  : chatState.hasMore
                                                      ? OutlinedButton.icon(
                                                          onPressed: () => ref.read(humanChatProvider.notifier).loadOlder(),
                                                          icon: const Icon(Icons.history, size: 15),
                                                          label: const Text('Load older 50 messages'),
                                                        )
                                                      : const Text(
                                                          'Beginning of conversation',
                                                          style: TextStyle(fontSize: 11, color: Colors.white38),
                                                        ),
                                            ),
                                          );
                                        }

                                        final entry = entries[idx];
                                        final showDateHeader = idx == entries.length - 1 ||
                                            !_sameLocalDay(entry.createdAt, entries[idx + 1].createdAt);

                                        return Padding(
                                          padding: const EdgeInsets.only(top: 10),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              if (showDateHeader) _DateDividerChip(date: entry.createdAt),
                                              if (entry.isOutgoing)
                                                _OutgoingChatBubble(
                                                  targets: entry.targets,
                                                  onlineRoleSlugs: onlineRoleSlugs,
                                                  senderLabel: channel == 'human'
                                                      ? ''
                                                      : (entry.targets.first.fromRoleSlug.isEmpty
                                                          ? 'system'
                                                          : entry.targets.first.fromRoleSlug),
                                                )
                                              else
                                                _IncomingChatBubble(
                                                  mention: entry.incomingMention!,
                                                  isReplying: _replyingMentionId == entry.incomingMention!.id,
                                                  replyController: _inlineReplyCtrl,
                                                  replyFocusNode: _inlineReplyFocus,
                                                  candidates: candidates,
                                                  showTargetBadge: channel != 'human',
                                                  onToggleReply: () => _toggleInlineReply(entry.incomingMention!),
                                                  onHold: () => _holdMention(projectId, entry.incomingMention!),
                                                  onApprove: () => _approveMention(projectId, entry.incomingMention!),
                                                  onDelegateToChief: hasChief && entry.incomingMention!.targetRoleSlug == 'human'
                                                      ? () => _delegateSingleMentionToChief(
                                                            context,
                                                            projectId,
                                                            entry.incomingMention!,
                                                          )
                                                      : null,
                                                  onSubmitReply: () => _submitInlineReply(projectId, entry.incomingMention!),
                                                  onEscapeReply: () => setState(() => _replyingMentionId = null),
                                                ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                    if (_showJumpToBottom)
                                      Positioned(
                                        right: 14,
                                        bottom: 12,
                                        child: FilledButton.tonalIcon(
                                          onPressed: _scrollToLatest,
                                          icon: const Icon(Icons.arrow_downward, size: 15),
                                          label: const Text('Latest', style: TextStyle(fontSize: 12)),
                                        ),
                                      ),
                                  ],
                                ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  color: AppTheme.surface,
                  border: Border(top: BorderSide(color: AppTheme.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('Direct Mention', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final t in liveTargets)
                                StatusBadge(
                                  label: hasExplicitTargets ? '@$t' : '@$t (기본)',
                                  color: t == 'all' ? const Color(0xFF38BDF8) : AppTheme.roleColor(t),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: _MentionTextField(
                            controller: _mentionMsgCtrl,
                            candidates: candidates,
                            maxLines: 3,
                            showAbove: true,
                            hintText: '@로 대상 지정 (미지정 시 @$defaultTarget), Cmd/Ctrl+Enter로 전송',
                            onSubmit: () => _submitDirectMention(projectId, roles, defaultTarget),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: 'Send (Cmd/Ctrl+Enter)',
                          onPressed: () => _submitDirectMention(projectId, roles, defaultTarget),
                          icon: const Icon(Icons.send, size: 18),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );

    if (isCompact) {
      return Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: AppTheme.surface,
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                const ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.dashboard_customize_outlined, size: 15),
                  label: Text('Blackboard', style: TextStyle(fontSize: 12.5)),
                ),
                ButtonSegment(
                  value: 1,
                  icon: const Icon(Icons.forum_outlined, size: 15),
                  label: Text(
                    unreadInbox.isNotEmpty ? '@human Chat (${unreadInbox.length})' : '@human Chat',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
              selected: {_mobilePaneIndex},
              onSelectionChanged: (s) => setState(() => _mobilePaneIndex = s.first),
            ),
          ),
          Expanded(
            child: _mobilePaneIndex == 0 ? buildBlackboardPane(showCollapseButton: false) : buildChatPane(),
          ),
        ],
      );
    }

    return Row(
      children: [
        if (_leftCollapsed)
          Container(
            width: 48,
            color: AppTheme.surface,
            child: Column(
              children: [
                const SizedBox(height: 12),
                IconButton(
                  tooltip: 'Expand Shared Blackboard',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => setState(() => _leftCollapsed = false),
                ),
                const SizedBox(height: 16),
                const RotatedBox(
                  quarterTurns: 3,
                  child: Text(
                    'Shared Blackboard',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white60),
                  ),
                ),
              ],
            ),
          )
        else
          Expanded(
            flex: 3,
            child: buildBlackboardPane(showCollapseButton: true),
          ),
        const VerticalDivider(width: 1),
        Expanded(
          flex: 2,
          child: buildChatPane(),
        ),
      ],
    );
  }
}

class _MentionTextField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final List<String> candidates;
  final int maxLines;
  final bool showAbove;
  final String? labelText;
  final String? hintText;
  final VoidCallback onSubmit;
  final VoidCallback? onEscape;

  const _MentionTextField({
    required this.controller,
    this.focusNode,
    required this.candidates,
    this.maxLines = 2,
    this.showAbove = true,
    this.labelText,
    this.hintText,
    required this.onSubmit,
    this.onEscape,
  });

  @override
  State<_MentionTextField> createState() => _MentionTextFieldState();
}

class _MentionTextFieldState extends State<_MentionTextField> {
  final LayerLink _layerLink = LayerLink();
  FocusNode? _ownedFocusNode;
  OverlayEntry? _overlayEntry;

  List<String> _matches = const [];
  int _tokenStart = -1;
  int _tokenEnd = -1;
  int _highlightIdx = 0;
  int? _dismissedOffset;

  FocusNode get _effectiveFocus => widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _effectiveFocus.onKeyEvent = _handleKeyEvent;
    _effectiveFocus.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant _MentionTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_onFocusChanged);
      _effectiveFocus.onKeyEvent = _handleKeyEvent;
      _effectiveFocus.addListener(_onFocusChanged);
    }
  }

  @override
  void dispose() {
    _removeOverlay();
    widget.controller.removeListener(_onTextChanged);
    _effectiveFocus.removeListener(_onFocusChanged);
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_effectiveFocus.hasFocus) {
      _closeMenu();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final isMod = HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed;
    if (isMod && (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      _closeMenu();
      widget.onSubmit();
      return KeyEventResult.handled;
    }

    if (_matches.isNotEmpty) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        setState(() => _highlightIdx = (_highlightIdx + 1) % _matches.length);
        _overlayEntry?.markNeedsBuild();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        setState(() => _highlightIdx = (_highlightIdx - 1 + _matches.length) % _matches.length);
        _overlayEntry?.markNeedsBuild();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter ||
          event.logicalKey == LogicalKeyboardKey.tab) {
        _insertMention(_matches[_highlightIdx]);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _dismissedOffset = widget.controller.selection.baseOffset;
        _closeMenu();
        return KeyEventResult.handled;
      }
    } else if (widget.onEscape != null && event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onEscape!();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _onTextChanged() {
    final sel = widget.controller.selection;
    if (!sel.isValid || !sel.isCollapsed) {
      _closeMenu();
      return;
    }
    final cursor = sel.baseOffset;
    if (_dismissedOffset != null && _dismissedOffset == cursor) {
      return;
    }
    _dismissedOffset = null;

    final before = widget.controller.text.substring(0, cursor);
    final match = RegExp(r'(^|\s)@([a-zA-Z0-9_-]*)$').firstMatch(before);
    if (match == null) {
      _closeMenu();
      return;
    }
    final query = (match.group(2) ?? '').toLowerCase();
    final filtered = widget.candidates.where((c) => c.toLowerCase().startsWith(query)).toList();
    if (filtered.isEmpty) {
      _closeMenu();
      return;
    }

    _tokenStart = match.start + (match.group(1)?.length ?? 0);
    _tokenEnd = cursor;
    _matches = filtered;
    if (_highlightIdx >= _matches.length) _highlightIdx = 0;
    _showOrUpdateOverlay();
  }

  void _insertMention(String slug) {
    final text = widget.controller.text;
    if (_tokenStart < 0 || _tokenEnd > text.length || _tokenStart > _tokenEnd) {
      _closeMenu();
      return;
    }
    final insert = '@$slug ';
    final nextText = text.replaceRange(_tokenStart, _tokenEnd, insert);
    final nextCursor = _tokenStart + insert.length;
    widget.controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    _closeMenu();
    _effectiveFocus.requestFocus();
  }

  void _showOrUpdateOverlay() {
    if (!mounted) return;
    if (_overlayEntry != null) {
      _overlayEntry!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    _overlayEntry = OverlayEntry(
      builder: (ctx) {
        if (_matches.isEmpty) return const SizedBox.shrink();
        return Positioned(
          width: 240,
          child: CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: widget.showAbove ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor: widget.showAbove ? Alignment.bottomLeft : Alignment.topLeft,
            offset: Offset(0, widget.showAbove ? -6 : 6),
            child: Material(
              elevation: 8,
              color: AppTheme.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(color: AppTheme.accent, width: 1.2),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  shrinkWrap: true,
                  itemCount: _matches.length,
                  itemBuilder: (_, idx) {
                    final slug = _matches[idx];
                    final selected = idx == _highlightIdx;
                    return InkWell(
                      onTap: () => _insertMention(slug),
                      child: Container(
                        color: selected ? AppTheme.accent.withValues(alpha: 0.25) : null,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          children: [
                            Text(
                              '@$slug',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                                color: slug == 'all' ? const Color(0xFF38BDF8) : Colors.white,
                              ),
                            ),
                            const Spacer(),
                            if (selected) const Text('↵ / Tab', style: TextStyle(fontSize: 10, color: Colors.white54)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_overlayEntry!);
  }

  void _closeMenu() {
    _matches = const [];
    _highlightIdx = 0;
    _removeOverlay();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: TextField(
        controller: widget.controller,
        focusNode: _effectiveFocus,
        minLines: 1,
        maxLines: widget.maxLines,
        decoration: InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText,
        ),
      ),
    );
  }
}

class _ChatEntry {
  final Mention? incomingMention;
  final List<Mention> targets;

  _ChatEntry.incoming(Mention m)
      : incomingMention = m,
        targets = const [];

  _ChatEntry.outgoing(List<Mention> targetMentions)
      : incomingMention = null,
        targets = List<Mention>.from(targetMentions);

  bool get isOutgoing => incomingMention == null;
  DateTime get createdAt => isOutgoing ? targets.first.createdAt : incomingMention!.createdAt;
}

bool _sameLocalDay(DateTime a, DateTime b) {
  final la = a.toLocal();
  final lb = b.toLocal();
  return la.year == lb.year && la.month == lb.month && la.day == lb.day;
}

String _formatDayLabel(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(local.year, local.month, local.day);
  final diffDays = today.difference(target).inDays;
  if (diffDays == 0) return 'Today';
  if (diffDays == 1) return 'Yesterday';
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '${local.year}-$m-$d';
}

class _DateDividerChip extends StatelessWidget {
  final DateTime date;
  const _DateDividerChip({required this.date});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: Text(
            _formatDayLabel(date),
            style: const TextStyle(fontSize: 11, color: Colors.white54, fontWeight: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}

class _ChatHeaderIcon extends StatelessWidget {
  final String channel;
  const _ChatHeaderIcon({required this.channel});

  @override
  Widget build(BuildContext context) {
    final Color color;
    final IconData icon;
    if (channel == 'human') {
      color = const Color(0xFFEC4899);
      icon = Icons.forum;
    } else if (channel == 'chief') {
      color = AppTheme.gold;
      icon = Icons.shield_moon_outlined;
    } else if (channel == 'all') {
      color = const Color(0xFF38BDF8);
      icon = Icons.all_inclusive;
    } else {
      color = AppTheme.roleColor(channel);
      icon = Icons.smart_toy_outlined;
    }
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }
}

class _ChannelChip extends StatelessWidget {
  final String label;
  final Color color;
  final bool selected;
  final int badgeCount;
  final bool online;
  final bool dashedHint;
  final VoidCallback onTap;

  const _ChannelChip({
    required this.label,
    required this.color,
    required this.selected,
    this.badgeCount = 0,
    this.online = false,
    this.dashedHint = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.2) : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.75)
                : (dashedHint ? color.withValues(alpha: 0.4) : AppTheme.border),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (online) ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: AppTheme.emerald, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : (dashedHint ? color : Colors.white70),
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _IncomingChatBubble extends StatelessWidget {
  final Mention mention;
  final bool isReplying;
  final TextEditingController replyController;
  final FocusNode replyFocusNode;
  final List<String> candidates;
  final bool showTargetBadge;
  final VoidCallback onToggleReply;
  final VoidCallback onHold;
  final VoidCallback onApprove;
  final VoidCallback? onDelegateToChief;
  final VoidCallback onSubmitReply;
  final VoidCallback onEscapeReply;

  const _IncomingChatBubble({
    required this.mention,
    required this.isReplying,
    required this.replyController,
    required this.replyFocusNode,
    required this.candidates,
    this.showTargetBadge = false,
    required this.onToggleReply,
    required this.onHold,
    required this.onApprove,
    this.onDelegateToChief,
    required this.onSubmitReply,
    required this.onEscapeReply,
  });

  Color _borderColor() {
    switch (mention.status) {
      case 'unread':
        return const Color(0xFFEC4899).withValues(alpha: 0.65);
      case 'acked':
        return const Color(0xFFF59E0B).withValues(alpha: 0.55);
      default:
        return AppTheme.border;
    }
  }

  (String, Color) _statusBadge() {
    switch (mention.status) {
      case 'unread':
        return ('UNREAD', const Color(0xFFEC4899));
      case 'acked':
        return ('ACKED', const Color(0xFFF59E0B));
      default:
        return ('DONE', const Color(0xFF10B981));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (badgeLabel, badgeColor) = _statusBadge();
    final sender = mention.fromRoleSlug.isEmpty ? 'system' : mention.fromRoleSlug;
    final senderColor = AppTheme.roleColor(sender);
    final hhmm = mention.createdAt.toLocal().toString().substring(11, 16);

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(right: 28),
        child: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF151E31), AppTheme.surfaceElevated],
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(4),
              topRight: Radius.circular(14),
              bottomLeft: Radius.circular(14),
              bottomRight: Radius.circular(14),
            ),
            border: Border.all(color: _borderColor(), width: mention.status == 'resolved' ? 1 : 1.3),
            boxShadow: [
              if (mention.status == 'unread')
                BoxShadow(
                  color: const Color(0xFFEC4899).withValues(alpha: 0.12),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
            ],
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  RoleAvatar(slug: sender, isHuman: sender == 'human', size: 22),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Text('@$sender', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: senderColor)),
                        if (showTargetBadge || mention.targetRoleSlug != 'human')
                          Text(
                            '→ @${mention.targetRoleSlug}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.roleColor(mention.targetRoleSlug),
                            ),
                          ),
                        if (mention.sourceType.isNotEmpty && mention.sourceType != 'direct')
                          StatusBadge(label: mention.sourceType, color: const Color(0xFF38BDF8)),
                        StatusBadge(label: badgeLabel, color: badgeColor, dot: mention.status == 'unread'),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(hhmm, style: const TextStyle(fontSize: 11, color: Colors.white38)),
                ],
              ),
              const SizedBox(height: 8),
              SelectableText(mention.message, style: const TextStyle(fontSize: 13, height: 1.4)),
              if (mention.targetRoleSlug == 'human') ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (onDelegateToChief != null && mention.status != 'resolved')
                        Tooltip(
                          message: 'Delegate this item to @chief',
                          child: TextButton.icon(
                            style: TextButton.styleFrom(foregroundColor: AppTheme.gold),
                            onPressed: onDelegateToChief,
                            icon: const Icon(Icons.forward_to_inbox, size: 15),
                            label: const Text('Ask @chief'),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: onToggleReply,
                        icon: Icon(isReplying ? Icons.close : Icons.reply, size: 15),
                        label: Text(isReplying ? 'Cancel' : 'Reply'),
                      ),
                      if (mention.status == 'unread')
                        Tooltip(
                          message: 'Acknowledge as on hold & tell sender to wait',
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFF59E0B),
                              side: BorderSide(color: const Color(0xFFF59E0B).withValues(alpha: 0.5)),
                            ),
                            onPressed: onHold,
                            icon: const Icon(Icons.pause_circle_outline, size: 15),
                            label: const Text('Hold'),
                          ),
                        ),
                      if (mention.status != 'resolved')
                        Tooltip(
                          message: 'Approve & notify sender to proceed',
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.2),
                              foregroundColor: const Color(0xFF34D399),
                            ),
                            onPressed: onApprove,
                            icon: const Icon(Icons.check_circle_outline, size: 15),
                            label: const Text('Approve'),
                          ),
                        ),
                    ],
                  ),
                ),
                if (isReplying) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: _MentionTextField(
                          controller: replyController,
                          focusNode: replyFocusNode,
                          candidates: candidates,
                          maxLines: 2,
                          showAbove: true,
                          hintText: mention.fromRoleSlug.isNotEmpty && mention.fromRoleSlug != 'human'
                              ? 'Reply to @${mention.fromRoleSlug}... (Cmd/Ctrl+Enter)'
                              : 'Send reply... (Cmd/Ctrl+Enter)',
                          onSubmit: onSubmitReply,
                          onEscape: onEscapeReply,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        tooltip: 'Send Reply (Cmd/Ctrl+Enter)',
                        onPressed: onSubmitReply,
                        icon: const Icon(Icons.send, size: 16),
                      ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _OutgoingChatBubble extends StatelessWidget {
  final List<Mention> targets;
  final Set<String> onlineRoleSlugs;
  final String senderLabel;
  const _OutgoingChatBubble({
    required this.targets,
    this.onlineRoleSlugs = const {},
    this.senderLabel = '',
  });

  Color _chipColor(Mention t) {
    if (t.isResolved) return AppTheme.emerald;
    if (t.isRead) return const Color(0xFF38BDF8);
    return onlineRoleSlugs.contains(t.targetRoleSlug) ? AppTheme.gold : const Color(0xFF94A3B8);
  }

  IconData _chipIcon(Mention t) {
    if (t.isResolved) return Icons.done_all;
    if (t.isRead) return Icons.done;
    return Icons.radio_button_unchecked;
  }

  String _chipTooltip(Mention t) {
    if (t.isResolved) return '@${t.targetRoleSlug}: Done';
    if (t.isRead) {
      final readTime = t.readAt != null ? ' · ${t.readAt!.toLocal().toString().substring(11, 16)}' : '';
      return '@${t.targetRoleSlug}: Read$readTime';
    }
    final offlineNote = onlineRoleSlugs.contains(t.targetRoleSlug) ? '' : ' (offline)';
    return '@${t.targetRoleSlug}: Unread$offlineNote';
  }

  @override
  Widget build(BuildContext context) {
    final first = targets.first;
    final hhmm = first.createdAt.toLocal().toString().substring(11, 16);
    final unreadTargets = targets.where((t) => !t.isRead).toList();
    final allResolved = targets.isNotEmpty && targets.every((t) => t.isResolved);

    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(left: 20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (unreadTargets.isNotEmpty)
                  Tooltip(
                    message: 'Not yet read by: ${unreadTargets.map((t) => "@${t.targetRoleSlug}").join(", ")}',
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: AppTheme.gold.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppTheme.gold.withValues(alpha: 0.55)),
                      ),
                      child: Text(
                        '${unreadTargets.length}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.gold),
                      ),
                    ),
                  )
                else if (allResolved)
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.done_all, size: 13, color: AppTheme.emerald),
                      SizedBox(width: 2),
                      Text('Done', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppTheme.emerald)),
                    ],
                  )
                else
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.done, size: 13, color: Color(0xFF38BDF8)),
                      SizedBox(width: 2),
                      Text('Read', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF38BDF8))),
                    ],
                  ),
                const SizedBox(height: 2),
                Text(hhmm, style: const TextStyle(fontSize: 10.5, color: Colors.white38)),
              ],
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF231F4A), Color(0xFF171A34)],
                  ),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(14),
                    topRight: Radius.circular(4),
                    bottomLeft: Radius.circular(14),
                    bottomRight: Radius.circular(14),
                  ),
                  border: Border.all(color: AppTheme.accent.withValues(alpha: 0.48)),
                ),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (senderLabel.isNotEmpty)
                          Text(
                            '@$senderLabel →',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.roleColor(senderLabel),
                            ),
                          ),
                        for (final t in targets)
                          Tooltip(
                            message: _chipTooltip(t),
                            child: Opacity(
                              opacity: (!t.isRead && !onlineRoleSlugs.contains(t.targetRoleSlug)) ? 0.68 : 1.0,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppTheme.surface.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _chipColor(t).withValues(alpha: 0.52)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _chipIcon(t),
                                      size: 11.5,
                                      color: _chipColor(t),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      '@${t.targetRoleSlug}',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                    ),
                                    if (!t.isRead && !onlineRoleSlugs.contains(t.targetRoleSlug)) ...[
                                      const SizedBox(width: 4),
                                      const Text('off', style: TextStyle(fontSize: 9.5, color: Colors.white38)),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SelectableText(first.message, style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
