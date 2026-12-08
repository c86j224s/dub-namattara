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

final allMentionsProvider = FutureProvider<List<Mention>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  return ref.watch(apiClientProvider).listMentions(pid);
});

final humanInboxProvider = FutureProvider<List<Mention>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  return ref.watch(apiClientProvider).listMentions(pid, roleId: 'human');
});

final activityProvider = FutureProvider<List<ActivityEvent>>((ref) async {
  final pid = ref.watch(selectedProjectIdProvider);
  if (pid == null) return [];
  final crossOnly = ref.watch(crossDomainOnlyProvider);
  return ref.watch(apiClientProvider).listActivity(pid, crossDomainOnly: crossOnly);
});

void invalidateProjectData(WidgetRef ref) {
  ref.invalidate(rolesProvider);
  ref.invalidate(dagProvider);
  ref.invalidate(knowledgeProvider);
  ref.invalidate(blackboardProvider);
  ref.invalidate(allMentionsProvider);
  ref.invalidate(humanInboxProvider);
  ref.invalidate(activityProvider);
}
