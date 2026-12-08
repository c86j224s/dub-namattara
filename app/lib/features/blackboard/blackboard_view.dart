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
  bool _composerExpanded = true;
  final Set<String> _collapsedPosts = <String>{};

  String _inboxFilter = 'unread';
  final _mentionMsgCtrl = TextEditingController();

  String? _replyingMentionId;
  final _inlineReplyCtrl = TextEditingController();
  final _inlineReplyFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _mentionMsgCtrl.addListener(_onDirectMentionChanged);
  }

  void _onDirectMentionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _mentionMsgCtrl.removeListener(_onDirectMentionChanged);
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

  List<String> _extractTargets(String text, List<Role> roles) {
    final valid = <String>{'all', for (final r in roles) r.slug.toLowerCase()};
    final matches = RegExp(r'@([a-zA-Z0-9_-]+)').allMatches(text);
    final result = <String>[];
    for (final m in matches) {
      final slug = (m.group(1) ?? '').toLowerCase();
      if (!valid.contains(slug)) continue;
      if (slug == 'all') return const ['all'];
      if (!result.contains(slug)) result.add(slug);
    }
    return result.isEmpty ? const ['all'] : result;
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

  Future<void> _submitDirectMention(String projectId, List<Role> roles) async {
    final msg = _mentionMsgCtrl.text.trim();
    if (msg.isEmpty) return;
    final targets = _extractTargets(msg, roles);
    await ref.read(apiClientProvider).sendMentions(projectId, targets, msg);
    _mentionMsgCtrl.clear();
    invalidateProjectData(ref);
  }

  Future<void> _submitInlineReply(String projectId, Mention m) async {
    final text = _inlineReplyCtrl.text.trim();
    if (text.isEmpty) return;
    if (m.fromRoleSlug.isNotEmpty && m.fromRoleSlug != 'human') {
      await ref.read(apiClientProvider).updateMention(projectId, m.id, 'resolved', reply: text);
    } else {
      await ref.read(apiClientProvider).sendMentions(projectId, const ['all'], text);
      if (m.status != 'resolved') {
        await ref.read(apiClientProvider).updateMention(projectId, m.id, 'resolved');
      }
    }
    _inlineReplyCtrl.clear();
    setState(() => _replyingMentionId = null);
    invalidateProjectData(ref);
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
    final allMentionsAsync = ref.watch(allMentionsProvider);
    final roles = rolesAsync.asData?.value ?? [];
    final candidates = _mentionCandidates(roles);
    final liveTargets = _extractTargets(_mentionMsgCtrl.text, roles);
    final hasExplicitTargets = RegExp(r'@([a-zA-Z0-9_-]+)').allMatches(_mentionMsgCtrl.text).any(
          (m) => candidates.contains((m.group(1) ?? '').toLowerCase()),
        );

    return Row(
      children: [
        // Left: Shared Blackboard (collapsible)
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
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Shared Blackboard', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                            Text('Pinned rules, cross-agent announcements & threads', style: TextStyle(fontSize: 12, color: Colors.white60)),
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
                      IconButton(
                        tooltip: 'Collapse Shared Blackboard',
                        onPressed: () => setState(() => _leftCollapsed = true),
                        icon: const Icon(Icons.chevron_left),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (_composerExpanded)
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
                            _MentionTextField(
                              controller: _contentCtrl,
                              candidates: candidates,
                              maxLines: 3,
                              showAbove: false,
                              labelText: 'Post to project blackboard (@ to autocomplete, Cmd/Ctrl+Enter to post)',
                              onSubmit: () => _submitBlackboardPost(projectId),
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
                                      onPressed: () => _submitBlackboardPost(projectId),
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
                        padding: EdgeInsets.fromLTRB(16, _composerExpanded ? 0 : 14, 16, 16),
                        itemCount: posts.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, idx) {
                          final p = posts[idx];
                          final collapsed = _collapsedPosts.contains(p.id);
                          return Card(
                            color: p.pinned ? const Color(0xFF23304F) : AppTheme.card,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: p.pinned ? const Color(0xFFF59E0B) : AppTheme.border,
                                width: p.pinned ? 1.6 : 1,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (p.pinned) ...[
                                        const StatusBadge(label: 'PINNED', color: Color(0xFFF59E0B)),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: InkWell(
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
                                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                          ),
                                        ),
                                      ),
                                      StatusBadge(
                                        label: '@${p.authorRoleSlug.isEmpty ? "system" : p.authorRoleSlug}',
                                        color: AppTheme.clientColor(p.authorRoleSlug == 'human' ? 'human' : 'custom'),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        tooltip: p.pinned ? 'Unpin' : 'Pin',
                                        icon: Icon(
                                          p.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                                          size: 16,
                                          color: p.pinned ? const Color(0xFFF59E0B) : null,
                                        ),
                                        onPressed: () async {
                                          await ref.read(apiClientProvider).pinBlackboardPost(projectId, p.id, !p.pinned);
                                          invalidateProjectData(ref);
                                        },
                                      ),
                                      IconButton(
                                        tooltip: collapsed ? 'Expand post' : 'Collapse post',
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
                                      ),
                                    ],
                                  ),
                                  if (!collapsed) ...[
                                    const SizedBox(height: 6),
                                    SelectableText(p.content, style: const TextStyle(fontSize: 13, height: 1.4)),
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
              ],
            ),
          ),
        const VerticalDivider(width: 1),
        // Right: @human Inbox (Unread / Acked / Done / Sent) + Keyboard-first Direct Mention
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('@human Inbox', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'unread', label: Text('Unread', style: TextStyle(fontSize: 12))),
                          ButtonSegment(value: 'acked', label: Text('Acked', style: TextStyle(fontSize: 12))),
                          ButtonSegment(value: 'resolved', label: Text('Done', style: TextStyle(fontSize: 12))),
                          ButtonSegment(value: 'sent', label: Text('Sent', style: TextStyle(fontSize: 12))),
                        ],
                        selected: {_inboxFilter},
                        onSelectionChanged: (s) => setState(() => _inboxFilter = s.first),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _inboxFilter == 'sent'
                    ? allMentionsAsync.when(
                        loading: () => const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(child: Text('Error: $e')),
                        data: (mentions) {
                          final sent = mentions.where((m) => m.fromRoleSlug == 'human').toList();
                          if (sent.isEmpty) {
                            return const Center(
                              child: Text('No sent mentions or replies from @human yet.', style: TextStyle(color: Colors.white54)),
                            );
                          }
                          return ListView.separated(
                            padding: const EdgeInsets.all(14),
                            itemCount: sent.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (context, idx) => _SentMentionCard(mention: sent[idx]),
                          );
                        },
                      )
                    : inboxAsync.when(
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
                              final isReplying = _replyingMentionId == m.id;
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
                                          Expanded(
                                            child: Text(
                                              'from @${m.fromRoleSlug.isEmpty ? "system" : m.fromRoleSlug}',
                                              style: const TextStyle(fontSize: 12, color: Colors.white60),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          Text(
                                            m.createdAt.toLocal().toString().substring(11, 16),
                                            style: const TextStyle(fontSize: 11, color: Colors.white38),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      SelectableText(m.message, style: const TextStyle(fontSize: 13)),
                                      const SizedBox(height: 10),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          TextButton.icon(
                                            onPressed: () {
                                              setState(() {
                                                if (isReplying) {
                                                  _replyingMentionId = null;
                                                } else {
                                                  _replyingMentionId = m.id;
                                                  _inlineReplyCtrl.clear();
                                                  WidgetsBinding.instance.addPostFrameCallback((_) {
                                                    if (mounted) _inlineReplyFocus.requestFocus();
                                                  });
                                                }
                                              });
                                            },
                                            icon: Icon(isReplying ? Icons.close : Icons.reply, size: 15),
                                            label: Text(isReplying ? 'Cancel' : 'Reply'),
                                          ),
                                          if (m.status == 'unread')
                                            TextButton(
                                              onPressed: () async {
                                                await ref.read(apiClientProvider).updateMention(projectId, m.id, 'acked');
                                                invalidateProjectData(ref);
                                              },
                                              child: const Text('Ack'),
                                            ),
                                          if (m.status != 'resolved')
                                            FilledButton.tonal(
                                              onPressed: () async {
                                                await ref.read(apiClientProvider).updateMention(projectId, m.id, 'resolved');
                                                invalidateProjectData(ref);
                                              },
                                              child: const Text('Resolve'),
                                            ),
                                        ],
                                      ),
                                      if (isReplying) ...[
                                        const SizedBox(height: 8),
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.end,
                                          children: [
                                            Expanded(
                                              child: _MentionTextField(
                                                controller: _inlineReplyCtrl,
                                                focusNode: _inlineReplyFocus,
                                                candidates: candidates,
                                                maxLines: 2,
                                                showAbove: true,
                                                hintText: m.fromRoleSlug.isNotEmpty && m.fromRoleSlug != 'human'
                                                    ? 'Reply to @${m.fromRoleSlug}... (Cmd/Ctrl+Enter)'
                                                    : 'Send reply... (Cmd/Ctrl+Enter)',
                                                onSubmit: () => _submitInlineReply(projectId, m),
                                                onEscape: () => setState(() => _replyingMentionId = null),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            IconButton.filled(
                                              tooltip: 'Send Reply (Cmd/Ctrl+Enter)',
                                              onPressed: () => _submitInlineReply(projectId, m),
                                              icon: const Icon(Icons.send, size: 16),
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
                    Row(
                      children: [
                        const Text('Direct Mention', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final t in liveTargets)
                                StatusBadge(
                                  label: hasExplicitTargets ? '@$t' : '@$t (기본)',
                                  color: t == 'all' ? const Color(0xFF38BDF8) : AppTheme.accent,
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
                            hintText: '@로 대상 지정 (미지정 시 @all), Cmd/Ctrl+Enter로 전송',
                            onSubmit: () => _submitDirectMention(projectId, roles),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: 'Send (Cmd/Ctrl+Enter)',
                          onPressed: () => _submitDirectMention(projectId, roles),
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

class _SentMentionCard extends StatelessWidget {
  final Mention mention;
  const _SentMentionCard({required this.mention});

  Color _statusColor(String status) {
    switch (status) {
      case 'resolved':
        return const Color(0xFF10B981);
      case 'acked':
        return const Color(0xFF38BDF8);
      default:
        return const Color(0xFFF59E0B);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('to @${mention.targetRoleSlug}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(width: 8),
                StatusBadge(label: mention.status, color: _statusColor(mention.status)),
                const Spacer(),
                Text(
                  mention.createdAt.toLocal().toString().substring(11, 16),
                  style: const TextStyle(fontSize: 11, color: Colors.white38),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(mention.message, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}
