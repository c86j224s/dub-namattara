import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;
  ApiException(this.statusCode, this.message);
  @override
  String toString() => 'ApiException($statusCode): $message';
}

class ApiClient {
  final String baseUrl;
  final http.Client _http;

  ApiClient({String? baseUrl, http.Client? client})
      : baseUrl = _resolveBaseUrl(baseUrl),
        _http = client ?? http.Client();

  static String _resolveBaseUrl(String? explicit) {
    const envBase = String.fromEnvironment('API_BASE_URL');
    final raw = (explicit ?? (envBase.isNotEmpty ? envBase : '')).trim();
    if (raw.isNotEmpty) {
      return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    }
    final base = Uri.base;
    if (base.hasScheme && (base.scheme == 'http' || base.scheme == 'https')) {
      return base.origin;
    }
    return 'http://localhost:8787';
  }

  String get mcpBaseUrl => '$baseUrl/mcp';

  Uri _uri(String path, [Map<String, String?>? query]) {
    final cleaned = <String, String>{};
    if (query != null) {
      for (final e in query.entries) {
        if (e.value != null && e.value!.isNotEmpty) {
          cleaned[e.key] = e.value!;
        }
      }
    }
    return Uri.parse('$baseUrl$path').replace(queryParameters: cleaned.isEmpty ? null : cleaned);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String?>? query,
    Map<String, dynamic>? body,
  }) async {
    final uri = _uri(path, query);
    final headers = {'Content-Type': 'application/json', 'X-Actor-Role': 'human'};
    late http.Response resp;
    switch (method) {
      case 'GET':
        resp = await _http.get(uri, headers: headers);
        break;
      case 'POST':
        resp = await _http.post(uri, headers: headers, body: body == null ? null : jsonEncode(body));
        break;
      case 'PUT':
        resp = await _http.put(uri, headers: headers, body: body == null ? null : jsonEncode(body));
        break;
      case 'PATCH':
        resp = await _http.patch(uri, headers: headers, body: body == null ? null : jsonEncode(body));
        break;
      case 'DELETE':
        resp = await _http.delete(uri, headers: headers);
        break;
      default:
        throw ArgumentError('Unsupported HTTP method $method');
    }
    final decoded = resp.body.isEmpty ? <String, dynamic>{} : jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode >= 400) {
      throw ApiException(resp.statusCode, decoded['error']?.toString() ?? resp.body);
    }
    return decoded;
  }

  Future<List<Project>> listProjects() async {
    final res = await _request('GET', '/api/v1/projects');
    return (res['projects'] as List<dynamic>? ?? [])
        .map((e) => Project.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Project> createProject(String slug, String name, String description) async {
    final res = await _request('POST', '/api/v1/projects', body: {
      'slug': slug,
      'name': name,
      'description': description,
    });
    return Project.fromJson(res['project'] as Map<String, dynamic>);
  }

  Future<Project> setProjectAutopilot(String projectId, bool autopilot) async {
    final res = await _request('PATCH', '/api/v1/projects/$projectId', body: {
      'autopilot': autopilot,
    });
    return Project.fromJson(res['project'] as Map<String, dynamic>);
  }

  Future<Project> setProjectRootPath(String projectId, String rootPath) async {
    final res = await _request('PATCH', '/api/v1/projects/$projectId', body: {
      'root_path': rootPath,
    });
    return Project.fromJson(res['project'] as Map<String, dynamic>);
  }

  Future<FsBrowseResult> browseFilesystem({String? path, bool showHidden = false}) async {
    final res = await _request('GET', '/api/v1/fs/browse', query: {
      if (path != null && path.isNotEmpty) 'path': path,
      if (showHidden) 'show_hidden': 'true',
    });
    return FsBrowseResult.fromJson(res);
  }

  Future<List<Role>> listRoles(String projectId) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/roles');
    return (res['roles'] as List<dynamic>? ?? [])
        .map((e) => Role.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Role> upsertRole(
    String projectId, {
    String? roleId,
    required String slug,
    required String name,
    required String description,
    required RoleScope scope,
    RoleLauncher? launcher,
  }) async {
    final path = roleId == null || roleId.isEmpty
        ? '/api/v1/projects/$projectId/roles'
        : '/api/v1/projects/$projectId/roles/$roleId';
    final method = roleId == null || roleId.isEmpty ? 'POST' : 'PUT';
    final res = await _request(method, path, body: {
      'slug': slug,
      'name': name,
      'description': description,
      'scope': scope.toJson(),
      if (launcher != null) 'launcher': launcher.toJson(),
    });
    return Role.fromJson(res['role'] as Map<String, dynamic>);
  }

  Future<void> detachSession(String projectId, String sessionId) async {
    await _request('POST', '/api/v1/projects/$projectId/sessions/$sessionId/detach');
  }

  Future<int> detachAllProjectSessions(
    String projectId, {
    bool stopTmux = false,
    bool force = true,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/projects/$projectId/sessions/detach-all',
      body: {
        'stop_tmux': stopTmux,
        'force': force,
      },
    );
    return (res['detached'] as num?)?.toInt() ?? 0;
  }

  Future<TmuxProjectStatus> getTmuxStatus(String projectId) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/tmux');
    return TmuxProjectStatus.fromJson(res);
  }

  Future<TmuxProjectStatus> startTmux(String projectId, {String? role, bool resume = true}) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/tmux/start', body: {
      if (role != null && role.isNotEmpty) 'role': role,
      'resume': resume,
    });
    return TmuxProjectStatus.fromJson(res['status'] as Map<String, dynamic>? ?? const {});
  }

  Future<TmuxStopResponse> stopTmux(String projectId, {String? role, bool force = false}) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/tmux/stop', body: {
      if (role != null && role.isNotEmpty) 'role': role,
      'force': force,
    });
    return TmuxStopResponse.fromJson(res);
  }

  Future<String> getTmuxLogs(String projectId, String role, {int lines = 120}) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/tmux/logs', query: {
      'role': role,
      'lines': '$lines',
    });
    return res['logs'] as String? ?? '';
  }

  Future<String> sendTmuxKeys(
    String projectId,
    String roleSlug, {
    String text = '',
    String key = '',
    bool enter = false,
    int lines = 150,
  }) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/tmux/send-keys', body: {
      'role': roleSlug,
      if (text.isNotEmpty) 'text': text,
      if (key.isNotEmpty) 'key': key,
      if (enter) 'enter': true,
      'lines': lines,
    });
    return res['logs'] as String? ?? '';
  }

  Future<List<TeamPreset>> listTeamPresets() async {
    final res = await _request('GET', '/api/v1/team-presets');
    return (res['presets'] as List<dynamic>? ?? [])
        .map((e) => TeamPreset.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<TeamPreset> saveTeamPresetFromProject(
    String projectId, {
    required String name,
    String description = '',
  }) async {
    final res = await _request('POST', '/api/v1/team-presets', body: {
      'name': name,
      'description': description,
      'from_project_id': projectId,
    });
    return TeamPreset.fromJson(res['preset'] as Map<String, dynamic>);
  }

  Future<void> deleteTeamPreset(String presetId) async {
    await _request('DELETE', '/api/v1/team-presets/$presetId');
  }

  Future<ApplyTeamPresetResult> applyTeamPreset(
    String projectId,
    String presetId, {
    bool overwrite = false,
  }) async {
    final res = await _request(
      'POST',
      '/api/v1/projects/$projectId/team-presets/$presetId/apply',
      body: {'overwrite': overwrite},
    );
    return ApplyTeamPresetResult.fromJson(res);
  }

  Future<DAGData> getDAG(String projectId) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/dag');
    final nodes = (res['nodes'] as List<dynamic>? ?? [])
        .map((e) => DAGNode.fromJson(e as Map<String, dynamic>))
        .toList();
    final edges = (res['edges'] as List<dynamic>? ?? [])
        .map((e) => DAGEdge.fromJson(e as Map<String, dynamic>))
        .toList();
    final links = (res['knowledge_links'] as List<dynamic>? ?? [])
        .map((e) => DAGKnowledgeLink.fromJson(e as Map<String, dynamic>))
        .toList();
    return DAGData(nodes: nodes, edges: edges, links: links);
  }

  Future<DAGNode> upsertDAGNode(
    String projectId, {
    String? nodeId,
    required String kind,
    required String title,
    required String description,
    String? status,
    int? priority,
    String? ownerRole,
    String? goalId,
    List<String>? dependsOn,
    List<String>? spawnedFrom,
    List<String>? handoffFrom,
  }) async {
    final path = nodeId == null || nodeId.isEmpty
        ? '/api/v1/projects/$projectId/dag/nodes'
        : '/api/v1/projects/$projectId/dag/nodes/$nodeId';
    final method = nodeId == null || nodeId.isEmpty ? 'POST' : 'PUT';
    final res = await _request(method, path, body: {
      'kind': kind,
      'title': title,
      'description': description,
      if (status != null && status.isNotEmpty) 'status': status,
      'priority': ?priority,
      if (ownerRole != null && ownerRole.isNotEmpty) 'owner_role': ownerRole,
      if (goalId != null && goalId.isNotEmpty) 'goal_id': goalId,
      if (dependsOn != null && dependsOn.isNotEmpty) 'depends_on': dependsOn,
      if (spawnedFrom != null && spawnedFrom.isNotEmpty) 'spawned_from': spawnedFrom,
      if (handoffFrom != null && handoffFrom.isNotEmpty) 'handoff_from': handoffFrom,
    });
    return DAGNode.fromJson(res['node'] as Map<String, dynamic>);
  }

  Future<void> addDAGEdge(String projectId, String fromNodeId, String toNodeId, String relation) async {
    await _request('POST', '/api/v1/projects/$projectId/dag/edges', body: {
      'from_node_id': fromNodeId,
      'to_node_id': toNodeId,
      'relation': relation,
    });
  }

  Future<void> removeDAGEdge(String projectId, String edgeId) async {
    await _request('DELETE', '/api/v1/projects/$projectId/dag/edges/$edgeId');
  }

  Future<List<WorkLog>> listWorkLogs(String projectId, String nodeId) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/dag/nodes/$nodeId/logs');
    return (res['work_logs'] as List<dynamic>? ?? [])
        .map((e) => WorkLog.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<WorkLog> addWorkLog(String projectId, String nodeId, String kind, String content) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/dag/nodes/$nodeId/logs', body: {
      'kind': kind,
      'content': content,
    });
    return WorkLog.fromJson(res['work_log'] as Map<String, dynamic>);
  }

  Future<KnowledgeGraphData> searchKnowledge(
    String projectId, {
    String? q,
    String? scope,
    String? status,
    String? kind,
  }) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/knowledge', query: {
      'q': q,
      'scope': scope,
      'status': status,
      'kind': kind,
      'limit': '120',
    });
    return KnowledgeGraphData(
      nodes: (res['nodes'] as List<dynamic>? ?? [])
          .map((e) => KnowledgeNode.fromJson(e as Map<String, dynamic>))
          .toList(),
      edges: (res['edges'] as List<dynamic>? ?? [])
          .map((e) => KnowledgeEdge.fromJson(e as Map<String, dynamic>))
          .toList(),
      dagLinks: (res['dag_links'] as List<dynamic>? ?? [])
          .map((e) => DAGKnowledgeLink.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Future<KnowledgeNode> upsertKnowledgeNode(
    String projectId, {
    String? nodeId,
    String mode = 'create',
    required String scope,
    String? ownerRole,
    required String kind,
    required String title,
    required String content,
    List<String> tags = const [],
    bool promoteToProject = false,
  }) async {
    final path = nodeId == null || nodeId.isEmpty
        ? '/api/v1/projects/$projectId/knowledge/nodes'
        : '/api/v1/projects/$projectId/knowledge/nodes/$nodeId';
    final method = nodeId == null || nodeId.isEmpty ? 'POST' : 'PUT';
    final res = await _request(method, path, body: {
      'mode': mode,
      'scope': scope,
      if (ownerRole != null && ownerRole.isNotEmpty) 'owner_role': ownerRole,
      'kind': kind,
      'title': title,
      'content': content,
      'tags': tags,
      'promote_to_project': promoteToProject,
    });
    return KnowledgeNode.fromJson(res['node'] as Map<String, dynamic>);
  }

  Future<KnowledgeNode> markKnowledgeStatus(String projectId, String nodeId, String action) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/knowledge/nodes/$nodeId/status', body: {
      'action': action,
    });
    return KnowledgeNode.fromJson(res['node'] as Map<String, dynamic>);
  }

  Future<List<KnowledgeNode>> knowledgeHistory(String projectId, String nodeId) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/knowledge/nodes/$nodeId/history');
    return (res['history'] as List<dynamic>? ?? [])
        .map((e) => KnowledgeNode.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> upsertKnowledgeEdge(String projectId, String fromId, String toId, String relation, String note) async {
    await _request('POST', '/api/v1/projects/$projectId/knowledge/edges', body: {
      'from_id': fromId,
      'to_id': toId,
      'relation': relation,
      'note': note,
    });
  }

  Future<void> linkDAGKnowledge(String projectId, String dagNodeId, String knowledgeNodeId, String relation) async {
    await _request('POST', '/api/v1/projects/$projectId/knowledge/links', body: {
      'dag_node_id': dagNodeId,
      'knowledge_node_id': knowledgeNodeId,
      'relation': relation,
    });
  }

  Future<List<BlackboardPost>> listBlackboard(String projectId) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/blackboard', query: {'limit': '100'});
    return (res['posts'] as List<dynamic>? ?? [])
        .map((e) => BlackboardPost.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<BlackboardPost> createBlackboardPost(
    String projectId, {
    String? parentPostId,
    String? title,
    required String content,
    bool pinned = false,
  }) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/blackboard', body: {
      if (parentPostId != null && parentPostId.isNotEmpty) 'parent_post_id': parentPostId,
      if (title != null && title.isNotEmpty) 'title': title,
      'content': content,
      'pinned': pinned,
    });
    return BlackboardPost.fromJson(res['post'] as Map<String, dynamic>);
  }

  Future<void> pinBlackboardPost(String projectId, String postId, bool pinned) async {
    await _request('PATCH', '/api/v1/projects/$projectId/blackboard/$postId/pin', body: {'pinned': pinned});
  }

  Future<MentionPage> listMentionsPage(
    String projectId, {
    String? roleId,
    String? participant,
    String? status,
    String? beforeId,
    int limit = 50,
  }) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/mentions', query: {
      if (roleId != null && roleId.isNotEmpty) 'role_id': roleId,
      if (participant != null && participant.isNotEmpty) 'participant': participant,
      if (status != null && status.isNotEmpty) 'status': status,
      if (beforeId != null && beforeId.isNotEmpty) 'before_id': beforeId,
      'limit': '$limit',
    });
    final mentions = (res['mentions'] as List<dynamic>? ?? [])
        .map((e) => Mention.fromJson(e as Map<String, dynamic>))
        .toList();
    return MentionPage(
      mentions: mentions,
      hasMore: res['has_more'] as bool? ?? false,
      nextBeforeId: res['next_before_id'] as String? ?? '',
    );
  }

  Future<List<Mention>> listMentions(String projectId, {String? roleId, String? status, int limit = 100}) async {
    final page = await listMentionsPage(projectId, roleId: roleId, status: status, limit: limit);
    return page.mentions;
  }

  Future<void> sendMention(String projectId, String targetRole, String message) async {
    await sendMentions(projectId, [targetRole], message);
  }

  Future<void> sendMentions(String projectId, List<String> targetRoles, String message) async {
    await _request('POST', '/api/v1/projects/$projectId/mentions', body: {
      'target_roles': targetRoles,
      'message': message,
    });
  }

  Future<void> updateMention(String projectId, String mentionId, String status, {String? reply}) async {
    await _request('PATCH', '/api/v1/projects/$projectId/mentions/$mentionId', body: {
      'status': status,
      if (reply != null && reply.isNotEmpty) 'reply': reply,
    });
  }

  Future<int> bulkUpdateMentions(
    String projectId, {
    List<String>? mentionIds,
    String? targetRole,
    bool allUnread = false,
    required String status,
  }) async {
    final res = await _request('POST', '/api/v1/projects/$projectId/mentions/bulk', body: {
      if (mentionIds != null && mentionIds.isNotEmpty) 'mention_ids': mentionIds,
      if (targetRole != null && targetRole.isNotEmpty) 'target_role': targetRole,
      'all_unread': allUnread,
      'status': status,
    });
    return res['updated'] as int? ?? 0;
  }

  Future<List<ActivityEvent>> listActivity(String projectId, {bool crossDomainOnly = false}) async {
    final res = await _request('GET', '/api/v1/projects/$projectId/activity', query: {
      if (crossDomainOnly) 'cross_domain': 'true',
      'limit': '100',
    });
    return (res['activity'] as List<dynamic>? ?? [])
        .map((e) => ActivityEvent.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
