class Project {
  final String id;
  final String slug;
  final String name;
  final String description;
  final bool autopilot;
  final DateTime createdAt;
  final DateTime updatedAt;

  Project({
    required this.id,
    required this.slug,
    required this.name,
    required this.description,
    this.autopilot = false,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Project.fromJson(Map<String, dynamic> j) => Project(
        id: j['id'] as String? ?? '',
        slug: j['slug'] as String? ?? '',
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        autopilot: j['autopilot'] as bool? ?? false,
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
        updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class RoleScope {
  final List<String> paths;
  final List<String> modules;
  final List<String> tags;

  RoleScope({
    this.paths = const [],
    this.modules = const [],
    this.tags = const [],
  });

  factory RoleScope.fromJson(Map<String, dynamic>? j) {
    if (j == null) return RoleScope();
    return RoleScope(
      paths: (j['paths'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      modules: (j['modules'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      tags: (j['tags'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'paths': paths,
        'modules': modules,
        'tags': tags,
      };
}

class AgentSession {
  final String id;
  final String projectId;
  final String roleId;
  final String roleSlug;
  final String clientType;
  final String clientLabel;
  final String model;
  final String reasoningEffort;
  final String lastTool;
  final DateTime? lastActionAt;
  final String status;
  final DateTime attachedAt;
  final DateTime lastSeenAt;

  AgentSession({
    required this.id,
    required this.projectId,
    required this.roleId,
    required this.roleSlug,
    required this.clientType,
    required this.clientLabel,
    this.model = '',
    this.reasoningEffort = '',
    this.lastTool = '',
    this.lastActionAt,
    required this.status,
    required this.attachedAt,
    required this.lastSeenAt,
  });

  factory AgentSession.fromJson(Map<String, dynamic> j) => AgentSession(
        id: j['id'] as String? ?? '',
        projectId: j['project_id'] as String? ?? '',
        roleId: j['role_id'] as String? ?? '',
        roleSlug: j['role_slug'] as String? ?? '',
        clientType: j['client_type'] as String? ?? 'custom',
        clientLabel: j['client_label'] as String? ?? '',
        model: j['model'] as String? ?? '',
        reasoningEffort: j['reasoning_effort'] as String? ?? '',
        lastTool: j['last_tool'] as String? ?? '',
        lastActionAt: j['last_action_at'] == null ? null : DateTime.tryParse(j['last_action_at'].toString()),
        status: j['status'] as String? ?? 'active',
        attachedAt: DateTime.tryParse(j['attached_at'] as String? ?? '') ?? DateTime.now(),
        lastSeenAt: DateTime.tryParse(j['last_seen_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class Role {
  final String id;
  final String projectId;
  final String slug;
  final String name;
  final String description;
  final RoleScope scope;
  final bool isHuman;
  final List<AgentSession> sessions;

  Role({
    required this.id,
    required this.projectId,
    required this.slug,
    required this.name,
    required this.description,
    required this.scope,
    required this.isHuman,
    this.sessions = const [],
  });

  factory Role.fromJson(Map<String, dynamic> j) => Role(
        id: j['id'] as String? ?? '',
        projectId: j['project_id'] as String? ?? '',
        slug: j['slug'] as String? ?? '',
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        scope: RoleScope.fromJson(j['scope'] as Map<String, dynamic>?),
        isHuman: j['is_human'] as bool? ?? false,
        sessions: (j['sessions'] as List<dynamic>? ?? [])
            .map((e) => AgentSession.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class DAGNode {
  final String id;
  final String projectId;
  final String kind;
  final String title;
  final String description;
  final String status;
  final int priority;
  final String ownerRoleId;
  final String ownerRoleSlug;
  final String claimedBySessionId;
  final int revision;
  final DateTime updatedAt;

  DAGNode({
    required this.id,
    required this.projectId,
    required this.kind,
    required this.title,
    required this.description,
    required this.status,
    required this.priority,
    required this.ownerRoleId,
    required this.ownerRoleSlug,
    required this.claimedBySessionId,
    required this.revision,
    required this.updatedAt,
  });

  factory DAGNode.fromJson(Map<String, dynamic> j) => DAGNode(
        id: j['id'] as String? ?? '',
        projectId: j['project_id'] as String? ?? '',
        kind: j['kind'] as String? ?? 'task',
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        status: j['status'] as String? ?? 'todo',
        priority: j['priority'] as int? ?? 0,
        ownerRoleId: j['owner_role_id'] as String? ?? '',
        ownerRoleSlug: j['owner_role_slug'] as String? ?? '',
        claimedBySessionId: j['claimed_by_session_id'] as String? ?? '',
        revision: j['revision'] as int? ?? 1,
        updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class DAGEdge {
  final String id;
  final String fromNodeId;
  final String toNodeId;
  final String relation;

  DAGEdge({
    required this.id,
    required this.fromNodeId,
    required this.toNodeId,
    required this.relation,
  });

  factory DAGEdge.fromJson(Map<String, dynamic> j) => DAGEdge(
        id: j['id'] as String? ?? '',
        fromNodeId: j['from_node_id'] as String? ?? '',
        toNodeId: j['to_node_id'] as String? ?? '',
        relation: j['relation'] as String? ?? 'depends_on',
      );
}

class DAGKnowledgeLink {
  final String id;
  final String dagNodeId;
  final String knowledgeNodeId;
  final String relation;

  DAGKnowledgeLink({
    required this.id,
    required this.dagNodeId,
    required this.knowledgeNodeId,
    required this.relation,
  });

  factory DAGKnowledgeLink.fromJson(Map<String, dynamic> j) => DAGKnowledgeLink(
        id: j['id'] as String? ?? '',
        dagNodeId: j['dag_node_id'] as String? ?? '',
        knowledgeNodeId: j['knowledge_node_id'] as String? ?? '',
        relation: j['relation'] as String? ?? 'references',
      );
}

class DAGData {
  final List<DAGNode> nodes;
  final List<DAGEdge> edges;
  final List<DAGKnowledgeLink> links;

  DAGData({required this.nodes, required this.edges, required this.links});
}

class WorkLog {
  final String id;
  final String dagNodeId;
  final String roleSlug;
  final String clientType;
  final String kind;
  final String content;
  final List<String> artifacts;
  final DateTime createdAt;

  WorkLog({
    required this.id,
    required this.dagNodeId,
    required this.roleSlug,
    required this.clientType,
    required this.kind,
    required this.content,
    required this.artifacts,
    required this.createdAt,
  });

  factory WorkLog.fromJson(Map<String, dynamic> j) => WorkLog(
        id: j['id'] as String? ?? '',
        dagNodeId: j['dag_node_id'] as String? ?? '',
        roleSlug: j['role_slug'] as String? ?? '',
        clientType: j['client_type'] as String? ?? '',
        kind: j['kind'] as String? ?? 'progress',
        content: j['content'] as String? ?? '',
        artifacts: (j['artifacts'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class KnowledgeNode {
  final String id;
  final String projectId;
  final String scope;
  final String ownerRoleId;
  final String ownerRoleSlug;
  final String kind;
  final String title;
  final String content;
  final List<String> tags;
  final String status;
  final int revision;
  final String supersedesId;
  final DateTime? verifiedAt;
  final DateTime updatedAt;

  KnowledgeNode({
    required this.id,
    required this.projectId,
    required this.scope,
    required this.ownerRoleId,
    required this.ownerRoleSlug,
    required this.kind,
    required this.title,
    required this.content,
    required this.tags,
    required this.status,
    required this.revision,
    required this.supersedesId,
    this.verifiedAt,
    required this.updatedAt,
  });

  factory KnowledgeNode.fromJson(Map<String, dynamic> j) => KnowledgeNode(
        id: j['id'] as String? ?? '',
        projectId: j['project_id'] as String? ?? '',
        scope: j['scope'] as String? ?? 'project',
        ownerRoleId: j['owner_role_id'] as String? ?? '',
        ownerRoleSlug: j['owner_role_slug'] as String? ?? '',
        kind: j['kind'] as String? ?? 'fact',
        title: j['title'] as String? ?? '',
        content: j['content'] as String? ?? '',
        tags: (j['tags'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        status: j['status'] as String? ?? 'active',
        revision: j['revision'] as int? ?? 1,
        supersedesId: j['supersedes_id'] as String? ?? '',
        verifiedAt: DateTime.tryParse(j['verified_at'] as String? ?? ''),
        updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class KnowledgeEdge {
  final String id;
  final String fromId;
  final String toId;
  final String relation;
  final String note;

  KnowledgeEdge({
    required this.id,
    required this.fromId,
    required this.toId,
    required this.relation,
    required this.note,
  });

  factory KnowledgeEdge.fromJson(Map<String, dynamic> j) => KnowledgeEdge(
        id: j['id'] as String? ?? '',
        fromId: j['from_id'] as String? ?? '',
        toId: j['to_id'] as String? ?? '',
        relation: j['relation'] as String? ?? 'relates_to',
        note: j['note'] as String? ?? '',
      );
}

class KnowledgeGraphData {
  final List<KnowledgeNode> nodes;
  final List<KnowledgeEdge> edges;
  final List<DAGKnowledgeLink> dagLinks;

  KnowledgeGraphData({
    required this.nodes,
    required this.edges,
    required this.dagLinks,
  });
}

class BlackboardPost {
  final String id;
  final String authorRoleSlug;
  final String parentPostId;
  final String title;
  final String content;
  final bool pinned;
  final List<String> tags;
  final DateTime createdAt;

  BlackboardPost({
    required this.id,
    required this.authorRoleSlug,
    required this.parentPostId,
    required this.title,
    required this.content,
    required this.pinned,
    required this.tags,
    required this.createdAt,
  });

  factory BlackboardPost.fromJson(Map<String, dynamic> j) => BlackboardPost(
        id: j['id'] as String? ?? '',
        authorRoleSlug: j['author_role_slug'] as String? ?? '',
        parentPostId: j['parent_post_id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        content: j['content'] as String? ?? '',
        pinned: j['pinned'] as bool? ?? false,
        tags: (j['tags'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class Mention {
  final String id;
  final String targetRoleSlug;
  final String fromRoleSlug;
  final String sourceType;
  final String sourceId;
  final String message;
  final String status;
  final DateTime? readAt;
  final DateTime createdAt;

  Mention({
    required this.id,
    required this.targetRoleSlug,
    required this.fromRoleSlug,
    required this.sourceType,
    required this.sourceId,
    required this.message,
    required this.status,
    this.readAt,
    required this.createdAt,
  });

  bool get isResolved => status == 'resolved';
  bool get isRead => readAt != null || status == 'acked' || status == 'resolved';

  Mention copyWith({String? status, DateTime? readAt}) => Mention(
        id: id,
        targetRoleSlug: targetRoleSlug,
        fromRoleSlug: fromRoleSlug,
        sourceType: sourceType,
        sourceId: sourceId,
        message: message,
        status: status ?? this.status,
        readAt: readAt ?? this.readAt,
        createdAt: createdAt,
      );

  factory Mention.fromJson(Map<String, dynamic> j) => Mention(
        id: j['id'] as String? ?? '',
        targetRoleSlug: j['target_role_slug'] as String? ?? '',
        fromRoleSlug: j['from_role_slug'] as String? ?? '',
        sourceType: j['source_type'] as String? ?? '',
        sourceId: j['source_id'] as String? ?? '',
        message: j['message'] as String? ?? '',
        status: j['status'] as String? ?? 'unread',
        readAt: j['read_at'] == null ? null : DateTime.tryParse(j['read_at'].toString()),
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
      );
}

class MentionPage {
  final List<Mention> mentions;
  final bool hasMore;
  final String nextBeforeId;

  const MentionPage({
    required this.mentions,
    required this.hasMore,
    required this.nextBeforeId,
  });
}

class ActivityEvent {
  final String id;
  final String actorRoleSlug;
  final String clientType;
  final String action;
  final String targetType;
  final String targetId;
  final bool crossDomain;
  final String summary;
  final DateTime createdAt;

  ActivityEvent({
    required this.id,
    required this.actorRoleSlug,
    required this.clientType,
    required this.action,
    required this.targetType,
    required this.targetId,
    required this.crossDomain,
    required this.summary,
    required this.createdAt,
  });

  factory ActivityEvent.fromJson(Map<String, dynamic> j) => ActivityEvent(
        id: j['id'] as String? ?? '',
        actorRoleSlug: j['actor_role_slug'] as String? ?? '',
        clientType: j['client_type'] as String? ?? '',
        action: j['action'] as String? ?? '',
        targetType: j['target_type'] as String? ?? '',
        targetId: j['target_id'] as String? ?? '',
        crossDomain: j['cross_domain'] as bool? ?? false,
        summary: j['summary'] as String? ?? '',
        createdAt: DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
      );
}
