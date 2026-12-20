import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'api_client.dart';
import 'models.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

class SelectedProjectNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final selectedProjectIdProvider = NotifierProvider<SelectedProjectNotifier, String?>(
  SelectedProjectNotifier.new,
);

class SseConnectedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setConnected(bool value) => state = value;
}

final sseConnectedProvider = NotifierProvider<SseConnectedNotifier, bool>(
  SseConnectedNotifier.new,
);

class KnowledgeFilterState {
  final String query;
  final String scope;
  final String status;
  final String kind;

  const KnowledgeFilterState({
    this.query = '',
    this.scope = '',
    this.status = '',
    this.kind = '',
  });

  KnowledgeFilterState copyWith({String? query, String? scope, String? status, String? kind}) =>
      KnowledgeFilterState(
        query: query ?? this.query,
        scope: scope ?? this.scope,
        status: status ?? this.status,
        kind: kind ?? this.kind,
      );
}

class KnowledgeFilterNotifier extends Notifier<KnowledgeFilterState> {
  @override
  KnowledgeFilterState build() => const KnowledgeFilterState();

  void update(KnowledgeFilterState next) => state = next;
}

final knowledgeFilterProvider = NotifierProvider<KnowledgeFilterNotifier, KnowledgeFilterState>(
  KnowledgeFilterNotifier.new,
);

class CrossDomainOnlyNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle(bool v) => state = v;
}

final crossDomainOnlyProvider = NotifierProvider<CrossDomainOnlyNotifier, bool>(
  CrossDomainOnlyNotifier.new,
);

final projectsProvider = FutureProvider<List<Project>>((ref) async {
  return ref.watch(apiClientProvider).listProjects();
});

final rolesProvider = FutureProvider<List<Role>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  return ref.watch(apiClientProvider).listRoles(pid);
});

final teamPresetsProvider = FutureProvider<List<TeamPreset>>((ref) async {
  return ref.watch(apiClientProvider).listTeamPresets();
});

final tmuxStatusProvider = FutureProvider<TmuxProjectStatus?>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return null;
  return ref.watch(apiClientProvider).getTmuxStatus(pid);
});

final dagProvider = FutureProvider<DAGData>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return DAGData(nodes: [], edges: [], links: []);
  return ref.watch(apiClientProvider).getDAG(pid);
});

final knowledgeProvider = FutureProvider<KnowledgeGraphData>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return KnowledgeGraphData(nodes: [], edges: [], dagLinks: []);
  final f = ref.watch(knowledgeFilterProvider);
  return ref.watch(apiClientProvider).searchKnowledge(
        pid,
        q: f.query,
        scope: f.scope,
        status: f.status,
        kind: f.kind,
      );
});

final blackboardProvider = FutureProvider<List<BlackboardPost>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  return ref.watch(apiClientProvider).listBlackboard(pid);
});

final humanInboxProvider = FutureProvider<List<Mention>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  return ref.watch(apiClientProvider).listMentions(pid, roleId: 'human', status: 'unread', limit: 200);
});

class ChatChannelNotifier extends Notifier<String> {
  @override
  String build() => 'human';

  void select(String channel) => state = channel;
}

final chatChannelProvider = NotifierProvider<ChatChannelNotifier, String>(
  ChatChannelNotifier.new,
);

class HumanChatState {
  final String? projectId;
  final String channel;
  final List<Mention> mentions;
  final bool hasMore;
  final String nextBeforeId;
  final bool isLoadingInitial;
  final bool isLoadingOlder;
  final String? error;

  const HumanChatState({
    this.projectId,
    this.channel = 'human',
    this.mentions = const [],
    this.hasMore = false,
    this.nextBeforeId = '',
    this.isLoadingInitial = false,
    this.isLoadingOlder = false,
    this.error,
  });

  HumanChatState copyWith({
    String? projectId,
    String? channel,
    List<Mention>? mentions,
    bool? hasMore,
    String? nextBeforeId,
    bool? isLoadingInitial,
    bool? isLoadingOlder,
    String? error,
    bool clearError = false,
  }) =>
      HumanChatState(
        projectId: projectId ?? this.projectId,
        channel: channel ?? this.channel,
        mentions: mentions ?? this.mentions,
        hasMore: hasMore ?? this.hasMore,
        nextBeforeId: nextBeforeId ?? this.nextBeforeId,
        isLoadingInitial: isLoadingInitial ?? this.isLoadingInitial,
        isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
        error: clearError ? null : (error ?? this.error),
      );
}

class HumanChatNotifier extends Notifier<HumanChatState> {
  static const int pageSize = 50;

  @override
  HumanChatState build() {
    final pid = ref.watch(selectedProjectIdProvider);
    final channel = ref.watch(chatChannelProvider);
    if (pid == null) {
      return HumanChatState(channel: channel);
    }
    Future.microtask(() => _loadInitial(pid, channel));
    return HumanChatState(projectId: pid, channel: channel, isLoadingInitial: true);
  }

  String? _participantParam(String channel) => channel == 'all' ? null : channel;

  Future<void> _loadInitial(String pid, String channel) async {
    try {
      final page = await ref.read(apiClientProvider).listMentionsPage(
            pid,
            participant: _participantParam(channel),
            limit: pageSize,
          );
      if (!ref.mounted || state.projectId != pid || state.channel != channel) return;
      state = HumanChatState(
        projectId: pid,
        channel: channel,
        mentions: page.mentions,
        hasMore: page.hasMore,
        nextBeforeId: page.nextBeforeId,
      );
    } catch (e) {
      if (!ref.mounted || state.projectId != pid || state.channel != channel) return;
      state = state.copyWith(isLoadingInitial: false, error: e.toString());
    }
  }

  Future<void> refreshLatest() async {
    final pid = state.projectId;
    final channel = state.channel;
    if (pid == null) return;
    try {
      final fresh = await ref.read(apiClientProvider).listMentionsPage(
            pid,
            participant: _participantParam(channel),
            limit: pageSize,
          );
      if (!ref.mounted || state.projectId != pid || state.channel != channel) return;
      final freshIds = fresh.mentions.map((m) => m.id).toSet();
      final olderTail = state.mentions.where((m) => !freshIds.contains(m.id)).toList();
      final merged = [...fresh.mentions, ...olderTail];
      state = state.copyWith(
        mentions: merged,
        hasMore: olderTail.isEmpty ? fresh.hasMore : state.hasMore,
        nextBeforeId: olderTail.isEmpty ? fresh.nextBeforeId : state.nextBeforeId,
        isLoadingInitial: false,
        clearError: true,
      );
    } catch (e) {
      if (!ref.mounted || state.projectId != pid || state.channel != channel) return;
      if (state.mentions.isEmpty) {
        state = state.copyWith(isLoadingInitial: false, error: e.toString());
      }
    }
  }

  Future<void> loadOlder() async {
    final pid = state.projectId;
    final channel = state.channel;
    if (pid == null ||
        !state.hasMore ||
        state.isLoadingOlder ||
        state.isLoadingInitial ||
        state.nextBeforeId.isEmpty) {
      return;
    }
    state = state.copyWith(isLoadingOlder: true);
    try {
      final page = await ref.read(apiClientProvider).listMentionsPage(
            pid,
            participant: _participantParam(channel),
            beforeId: state.nextBeforeId,
            limit: pageSize,
          );
      if (!ref.mounted || state.projectId != pid || state.channel != channel) return;
      final existingIds = state.mentions.map((m) => m.id).toSet();
      final extra = page.mentions.where((m) => !existingIds.contains(m.id)).toList();
      state = state.copyWith(
        mentions: [...state.mentions, ...extra],
        hasMore: page.hasMore,
        nextBeforeId: page.nextBeforeId,
        isLoadingOlder: false,
        clearError: true,
      );
    } catch (e) {
      if (!ref.mounted || state.projectId != pid || state.channel != channel) return;
      state = state.copyWith(isLoadingOlder: false, error: e.toString());
    }
  }

  void patchStatus(String mentionId, String status) {
    final updated = [
      for (final m in state.mentions) m.id == mentionId ? m.copyWith(status: status) : m,
    ];
    state = state.copyWith(mentions: updated);
  }
}

final humanChatProvider = NotifierProvider<HumanChatNotifier, HumanChatState>(
  HumanChatNotifier.new,
);

final activityProvider = FutureProvider<List<ActivityEvent>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  final crossOnly = ref.watch(crossDomainOnlyProvider);
  return ref.watch(apiClientProvider).listActivity(pid, crossDomainOnly: crossOnly);
});

final workLogsProvider = FutureProvider.family<List<WorkLog>, ({String projectId, String nodeId})>((ref, key) async {
  return ref.watch(apiClientProvider).listWorkLogs(key.projectId, key.nodeId);
});

final knowledgeHistoryProvider =
    FutureProvider.family<List<KnowledgeNode>, ({String projectId, String nodeId})>((ref, key) async {
  return ref.watch(apiClientProvider).knowledgeHistory(key.projectId, key.nodeId);
});

void invalidateProjectData(WidgetRef ref) {
  ref.invalidate(projectsProvider);
  ref.invalidate(rolesProvider);
  ref.invalidate(tmuxStatusProvider);
  ref.invalidate(dagProvider);
  ref.invalidate(knowledgeProvider);
  ref.invalidate(blackboardProvider);
  ref.invalidate(humanInboxProvider);
  ref.read(humanChatProvider.notifier).refreshLatest();
  ref.invalidate(activityProvider);
  ref.invalidate(workLogsProvider);
  ref.invalidate(knowledgeHistoryProvider);
}
