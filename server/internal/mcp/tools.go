package mcpserver

import (
	"context"
	"fmt"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/service"
)

func (s *Server) registerTools(srv *mcp.Server, state *sessionState) {
	// 1. workspace_overview
	type workspaceOverviewIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug (defaults to attached project)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "workspace_overview",
		Description: "Get project overview including pinned blackboard posts, active roles/sessions, ready/in-progress DAG tasks, and unread mention counts.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in workspaceOverviewIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		ov, err := s.svc.GetWorkspaceOverview(ctx, b.ProjectID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"overview": ov})
	})

	// 2. role_list
	type roleListIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug (defaults to attached project)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "role_list",
		Description: "List all persistent roles in the project along with their domain scopes and currently attached agent sessions.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in roleListIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		roles, err := s.svc.ListRoles(ctx, b.ProjectID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"roles": roles})
	})

	// 3. role_upsert
	type roleUpsertIn struct {
		Project     string   `json:"project,omitempty" jsonschema:"Project ID or slug (defaults to attached project)"`
		Slug        string   `json:"slug" jsonschema:"Role slug identifier (e.g. backend, frontend, architect, qa)"`
		Name        string   `json:"name,omitempty" jsonschema:"Human-readable role name"`
		Description string   `json:"description,omitempty" jsonschema:"Description of responsibilities"`
		Paths       []string `json:"paths,omitempty" jsonschema:"Owned directory/file paths"`
		Modules     []string `json:"modules,omitempty" jsonschema:"Owned modules or components"`
		Tags        []string `json:"tags,omitempty" jsonschema:"Domain tags"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "role_upsert",
		Description: "Create or update a persistent role and its soft-ownership domain scope.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in roleUpsertIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		role, err := s.svc.UpsertRole(ctx, service.UpsertRoleInput{
			ProjectID:   b.ProjectID,
			Slug:        in.Slug,
			Name:        in.Name,
			Description: in.Description,
			Scope:       domain.RoleScope{Paths: in.Paths, Modules: in.Modules, Tags: in.Tags},
			ActorRoleID: b.RoleID,
			ActorSessID: b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"role": role})
	})

	// 4. role_attach
	type roleAttachIn struct {
		Project     string `json:"project,omitempty" jsonschema:"Project ID or slug (defaults to URL/header project hint if configured)"`
		Role        string `json:"role" jsonschema:"Role slug or ID to attach to"`
		ClientType  string `json:"client_type,omitempty" jsonschema:"Client identifier: claude-code, codex, grok-build, antigravity, or custom (auto-detected from MCP ClientInfo if omitted)"`
		ClientLabel string `json:"client_label,omitempty" jsonschema:"Optional label for this agent instance"`
		AutoCreate  bool   `json:"auto_create,omitempty" jsonschema:"Create project/role automatically if missing"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "role_attach",
		Description: "Attach this agent session to a project role (multiple agents may attach to the same role concurrently; switches away from any previous role).",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in roleAttachIn) (*mcp.CallToolResult, any, error) {
		state.mu.Lock()
		prevSess := state.agentSessID
		project := in.Project
		if project == "" {
			if state.hints.Project != "" {
				project = state.hints.Project
			} else if state.projectSlug != "" {
				project = state.projectSlug
			} else {
				project = state.projectID
			}
		}
		cType := inferClientType(in.ClientType, state.hints.ClientType, req)
		label := in.ClientLabel
		if label == "" {
			label = state.hints.ClientLabel
		}
		state.mu.Unlock()

		if prevSess != "" {
			_, _ = s.svc.DetachSession(ctx, prevSess)
		}
		mcpID := ""
		if req != nil && req.Session != nil {
			mcpID = req.Session.ID()
		}
		proj, role, sess, err := s.svc.AttachSession(ctx, service.AttachSessionInput{
			Project:      project,
			Role:         in.Role,
			MCPSessionID: mcpID,
			ClientType:   cType,
			ClientLabel:  label,
			AutoCreate:   in.AutoCreate,
		})
		if err != nil {
			return nil, nil, err
		}

		state.mu.Lock()
		state.autoAttempt = true
		state.projectID = proj.ID
		state.projectSlug = proj.Slug
		state.roleID = role.ID
		state.roleSlug = role.Slug
		state.agentSessID = sess.ID
		state.clientType = string(sess.ClientType)
		state.clientLabel = sess.ClientLabel
		state.mu.Unlock()

		b := resolvedBinding{
			ProjectID:   proj.ID,
			ProjectSlug: proj.Slug,
			RoleID:      role.ID,
			RoleSlug:    role.Slug,
			SessionID:   sess.ID,
			ClientType:  string(sess.ClientType),
		}
		return s.respond(ctx, b, map[string]any{
			"attached": true,
			"project":  proj,
			"role":     role,
			"session":  sess,
		})
	})

	// 5. role_detach
	type roleDetachIn struct{}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "role_detach",
		Description: "Detach this agent session from its currently bound role without deleting the role's tasks or memories.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, _ roleDetachIn) (*mcp.CallToolResult, any, error) {
		state.mu.Lock()
		sessID := state.agentSessID
		state.agentSessID = ""
		state.roleID = ""
		state.roleSlug = ""
		state.mu.Unlock()

		if sessID == "" {
			return s.respond(ctx, resolvedBinding{}, map[string]any{"detached": false, "message": "not currently attached"})
		}
		sess, err := s.svc.DetachSession(ctx, sessID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, resolvedBinding{}, map[string]any{"detached": true, "session": sess})
	})

	// 6. dag_node_upsert
	type dagNodeUpsertIn struct {
		Project          string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		NodeID           string `json:"node_id,omitempty" jsonschema:"Existing DAG node ID when updating"`
		Kind             string `json:"kind,omitempty" jsonschema:"goal or task (default: task)"`
		Title            string `json:"title,omitempty" jsonschema:"Node title"`
		Description      string `json:"description,omitempty" jsonschema:"Detailed description (supports @role mentions)"`
		Status           string `json:"status,omitempty" jsonschema:"todo, ready, in_progress, blocked, done, or cancelled"`
		Priority         int    `json:"priority,omitempty" jsonschema:"Priority integer (higher = more urgent)"`
		OwnerRole        string `json:"owner_role,omitempty" jsonschema:"Owner role slug or ID"`
		ExpectedRevision int    `json:"expected_revision,omitempty" jsonschema:"Optional optimistic lock revision"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "dag_node_upsert",
		Description: "Create or update a goal or task node in the execution DAG. Updating another role's node triggers a soft-ownership notification.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in dagNodeUpsertIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		node, err := s.svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
			ProjectID:        b.ProjectID,
			NodeID:           in.NodeID,
			Kind:             domain.DAGKind(in.Kind),
			Title:            in.Title,
			Description:      in.Description,
			Status:           domain.DAGStatus(in.Status),
			Priority:         in.Priority,
			OwnerRole:        in.OwnerRole,
			ExpectedRevision: in.ExpectedRevision,
			ActorRoleID:      b.RoleID,
			ActorSessionID:   b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"node": node})
	})

	// 7. dag_edge_add
	type dagEdgeAddIn struct {
		Project    string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		FromNodeID string `json:"from_node_id" jsonschema:"Source node ID (e.g. dependent task or parent goal)"`
		ToNodeID   string `json:"to_node_id" jsonschema:"Target node ID (e.g. prerequisite task or child task)"`
		Relation   string `json:"relation,omitempty" jsonschema:"depends_on (default) or parent_of"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "dag_edge_add",
		Description: "Add a dependency or parent_of edge in the execution DAG. Rejects cycles and automatically updates ready status.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in dagEdgeAddIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		edge, err := s.svc.AddDAGEdge(ctx, b.ProjectID, in.FromNodeID, in.ToNodeID, domain.DAGRelation(in.Relation), b.RoleID, b.SessionID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"edge": edge})
	})

	// 8. dag_edge_remove
	type dagEdgeRemoveIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		EdgeID  string `json:"edge_id" jsonschema:"DAG edge ID to remove"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "dag_edge_remove",
		Description: "Remove an edge from the execution DAG and recompute ready statuses.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in dagEdgeRemoveIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		if err := s.svc.RemoveDAGEdge(ctx, b.ProjectID, in.EdgeID, b.RoleID, b.SessionID); err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"removed": true, "edge_id": in.EdgeID})
	})

	// 9. dag_query
	type dagQueryIn struct {
		Project   string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		Status    string `json:"status,omitempty" jsonschema:"Filter by status (todo, ready, in_progress, blocked, done, cancelled)"`
		Kind      string `json:"kind,omitempty" jsonschema:"Filter by kind (goal or task)"`
		OwnerRole string `json:"owner_role,omitempty" jsonschema:"Filter by owner role slug or ID"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "dag_query",
		Description: "Query goals, tasks, and dependency edges in the execution DAG.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in dagQueryIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		nodes, edges, err := s.svc.ListDAG(ctx, b.ProjectID, in.Status, in.Kind, in.OwnerRole)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"nodes": nodes, "edges": edges})
	})

	// 10. dag_task_claim
	type dagTaskClaimIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		NodeID  string `json:"node_id" jsonschema:"DAG node ID"`
		Status  string `json:"status,omitempty" jsonschema:"Target status: in_progress (default), blocked, done, ready, todo, cancelled"`
		Claim   *bool  `json:"claim,omitempty" jsonschema:"Whether to claim this task with the current session (default true for in_progress)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "dag_task_claim",
		Description: "Transition a DAG task status and optionally claim/release ownership for the current agent session.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in dagTaskClaimIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		st := domain.DAGStatus(in.Status)
		if st == "" {
			st = domain.DAGStatusInProgress
		}
		claim := st == domain.DAGStatusInProgress
		if in.Claim != nil {
			claim = *in.Claim
		}
		node, err := s.svc.ClaimDAGTask(ctx, b.ProjectID, in.NodeID, st, claim, b.RoleID, b.SessionID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"node": node})
	})

	// 11. work_log_add
	type workLogAddIn struct {
		Project   string   `json:"project,omitempty" jsonschema:"Project ID or slug"`
		DAGNodeID string   `json:"dag_node_id" jsonschema:"Target DAG node ID"`
		Kind      string   `json:"kind,omitempty" jsonschema:"progress (default), handoff, artifact, blocker, or decision"`
		Content   string   `json:"content" jsonschema:"Work log details (supports @role and @all mentions)"`
		Artifacts []string `json:"artifacts,omitempty" jsonschema:"Optional file paths or artifact URIs"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "work_log_add",
		Description: "Append a progress, handoff, artifact, blocker, or decision log entry to a DAG task. Parses @role mentions automatically.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in workLogAddIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		wl, err := s.svc.AddWorkLog(ctx, service.AddWorkLogInput{
			ProjectID:      b.ProjectID,
			DAGNodeID:      in.DAGNodeID,
			Kind:           domain.WorkLogKind(in.Kind),
			Content:        in.Content,
			Artifacts:      in.Artifacts,
			ActorRoleID:    b.RoleID,
			ActorSessionID: b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"work_log": wl})
	})

	// 12. knowledge_upsert
	type knowledgeUpsertIn struct {
		Project          string   `json:"project,omitempty" jsonschema:"Project ID or slug"`
		NodeID           string   `json:"node_id,omitempty" jsonschema:"Existing knowledge node ID (required for update/supersede)"`
		Mode             string   `json:"mode,omitempty" jsonschema:"create (default if no node_id), update (in-place revision++), or supersede (marks old superseded and creates linked replacement)"`
		Scope            string   `json:"scope,omitempty" jsonschema:"project (shared knowledge) or role (role-private memory)"`
		OwnerRole        string   `json:"owner_role,omitempty" jsonschema:"Owner role slug or ID (defaults to current role)"`
		Kind             string   `json:"kind,omitempty" jsonschema:"fact, decision, spec, memory, artifact, or convention"`
		Title            string   `json:"title,omitempty" jsonschema:"Knowledge title"`
		Content          string   `json:"content,omitempty" jsonschema:"Knowledge content (supports @role mentions)"`
		Tags             []string `json:"tags,omitempty" jsonschema:"Searchable tags"`
		ExpectedRevision int      `json:"expected_revision,omitempty" jsonschema:"Optimistic lock revision when updating/superseding"`
		PromoteToProject bool     `json:"promote_to_project,omitempty" jsonschema:"Promote role memory to project-wide shared knowledge"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "knowledge_upsert",
		Description: "Create, update, supersede, or promote a knowledge/memory node in the unified knowledge graph.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in knowledgeUpsertIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		node, err := s.svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
			ProjectID:        b.ProjectID,
			NodeID:           in.NodeID,
			Mode:             in.Mode,
			Scope:            domain.KnowledgeScope(in.Scope),
			OwnerRole:        in.OwnerRole,
			Kind:             domain.KnowledgeKind(in.Kind),
			Title:            in.Title,
			Content:          in.Content,
			Tags:             in.Tags,
			ExpectedRevision: in.ExpectedRevision,
			PromoteToProject: in.PromoteToProject,
			ActorRoleID:      b.RoleID,
			ActorSessionID:   b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"knowledge_node": node})
	})

	// 13. knowledge_mark_status
	type knowledgeMarkStatusIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		NodeID  string `json:"node_id" jsonschema:"Knowledge node ID"`
		Action  string `json:"action" jsonschema:"stale or verify"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "knowledge_mark_status",
		Description: "Mark a knowledge node as stale (needs review) or verify it as active and up to date.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in knowledgeMarkStatusIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		node, err := s.svc.MarkKnowledgeStatus(ctx, b.ProjectID, in.NodeID, in.Action, b.RoleID, b.SessionID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"knowledge_node": node})
	})

	// 14. knowledge_edge_upsert
	type knowledgeEdgeUpsertIn struct {
		Project         string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		FromID          string `json:"from_id,omitempty" jsonschema:"Source knowledge node ID (for knowledge-to-knowledge edge)"`
		ToID            string `json:"to_id,omitempty" jsonschema:"Target knowledge node ID (for knowledge-to-knowledge edge)"`
		DAGNodeID       string `json:"dag_node_id,omitempty" jsonschema:"DAG node ID (when linking a DAG node to a knowledge node)"`
		KnowledgeNodeID string `json:"knowledge_node_id,omitempty" jsonschema:"Knowledge node ID (when linking a DAG node to a knowledge node)"`
		Relation        string `json:"relation,omitempty" jsonschema:"Edge relation (e.g. relates_to, depends_on, contradicts, implemented_by, references, produces, decided_by)"`
		Note            string `json:"note,omitempty" jsonschema:"Optional note on knowledge edge"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "knowledge_edge_upsert",
		Description: "Connect two knowledge nodes or link a DAG goal/task node to a knowledge node.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in knowledgeEdgeUpsertIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		if in.DAGNodeID != "" && in.KnowledgeNodeID != "" {
			link, err := s.svc.LinkDAGKnowledge(ctx, b.ProjectID, in.DAGNodeID, in.KnowledgeNodeID, in.Relation, b.RoleID, b.SessionID)
			if err != nil {
				return nil, nil, err
			}
			return s.respond(ctx, b, map[string]any{"dag_knowledge_link": link})
		}
		if in.FromID == "" || in.ToID == "" {
			return nil, nil, fmt.Errorf("%w: provide either (from_id, to_id) or (dag_node_id, knowledge_node_id)", domain.ErrInvalidInput)
		}
		edge, err := s.svc.UpsertKnowledgeEdge(ctx, b.ProjectID, in.FromID, in.ToID, in.Relation, in.Note, b.RoleID, b.SessionID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"knowledge_edge": edge})
	})

	// 15. knowledge_search
	type knowledgeSearchIn struct {
		Project   string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		Query     string `json:"query,omitempty" jsonschema:"Full-text search query"`
		Scope     string `json:"scope,omitempty" jsonschema:"Filter by project or role"`
		OwnerRole string `json:"owner_role,omitempty" jsonschema:"Filter by owner role slug or ID"`
		Kind      string `json:"kind,omitempty" jsonschema:"Filter by kind (fact, decision, spec, memory, artifact, convention)"`
		Status    string `json:"status,omitempty" jsonschema:"Filter by status (active, stale, superseded)"`
		Tag       string `json:"tag,omitempty" jsonschema:"Filter by tag"`
		Limit     int    `json:"limit,omitempty" jsonschema:"Max results (default 50)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "knowledge_search",
		Description: "Search shared knowledge and role memories using FTS5 full-text search and metadata filters.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in knowledgeSearchIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		nodes, edges, err := s.svc.SearchKnowledge(ctx, service.SearchKnowledgeInput{
			ProjectID: b.ProjectID,
			Query:     in.Query,
			Scope:     in.Scope,
			OwnerRole: in.OwnerRole,
			Kind:      in.Kind,
			Status:    in.Status,
			Tag:       in.Tag,
			Limit:     in.Limit,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"nodes": nodes, "edges": edges})
	})

	// 16. knowledge_subgraph
	type knowledgeSubgraphIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		NodeID  string `json:"node_id" jsonschema:"Root knowledge node ID"`
		Depth   int    `json:"depth,omitempty" jsonschema:"Traversal depth 1-3 (default 1)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "knowledge_subgraph",
		Description: "Traverse N-hop neighbors of a knowledge node along with edges and connected DAG links.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in knowledgeSubgraphIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		nodes, edges, links, err := s.svc.GetKnowledgeSubgraph(ctx, b.ProjectID, in.NodeID, in.Depth)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"nodes": nodes, "edges": edges, "dag_links": links})
	})

	// 17. knowledge_history
	type knowledgeHistoryIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		NodeID  string `json:"node_id" jsonschema:"Knowledge node ID"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "knowledge_history",
		Description: "Retrieve the full supersede version chain for a knowledge node (oldest to latest).",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in knowledgeHistoryIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		history, err := s.svc.GetKnowledgeHistory(ctx, b.ProjectID, in.NodeID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"history": history})
	})

	// 18. blackboard_post
	type blackboardPostIn struct {
		Project      string   `json:"project,omitempty" jsonschema:"Project ID or slug"`
		ParentPostID string   `json:"parent_post_id,omitempty" jsonschema:"Optional parent post ID for threaded replies"`
		Title        string   `json:"title,omitempty" jsonschema:"Optional post title"`
		Content      string   `json:"content" jsonschema:"Post content (supports @role, @human, @all mentions)"`
		Pinned       bool     `json:"pinned,omitempty" jsonschema:"Pin this post as an active project rule/decision"`
		Tags         []string `json:"tags,omitempty" jsonschema:"Optional tags"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "blackboard_post",
		Description: "Post a message or threaded reply on the project shared blackboard. Automatically notifies @role and @all mentions.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in blackboardPostIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		post, err := s.svc.CreateBlackboardPost(ctx, service.CreateBlackboardPostInput{
			ProjectID:      b.ProjectID,
			ParentPostID:   in.ParentPostID,
			Title:          in.Title,
			Content:        in.Content,
			Pinned:         in.Pinned,
			Tags:           in.Tags,
			ActorRoleID:    b.RoleID,
			ActorSessionID: b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"post": post})
	})

	// 19. blackboard_list
	type blackboardListIn struct {
		Project    string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		PinnedOnly bool   `json:"pinned_only,omitempty" jsonschema:"Only return pinned blackboard posts"`
		Limit      int    `json:"limit,omitempty" jsonschema:"Max posts to return (default 50)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "blackboard_list",
		Description: "Read pinned decisions and recent posts on the project shared blackboard.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in blackboardListIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		posts, err := s.svc.ListBlackboardPosts(ctx, b.ProjectID, in.PinnedOnly, in.Limit)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"posts": posts})
	})

	// 20. mention_send
	type mentionSendIn struct {
		Project    string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		TargetRole string `json:"target_role" jsonschema:"Target role slug (e.g. backend, human, all)"`
		Message    string `json:"message" jsonschema:"Direct message or request for the target role"`
		SourceType string `json:"source_type,omitempty" jsonschema:"Optional source reference type"`
		SourceID   string `json:"source_id,omitempty" jsonschema:"Optional source reference ID"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "mention_send",
		Description: "Send a direct @mention to another role, @human, or @all.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in mentionSendIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		err = s.svc.SendMention(ctx, service.SendMentionInput{
			ProjectID:      b.ProjectID,
			TargetRole:     in.TargetRole,
			Message:        in.Message,
			SourceType:     in.SourceType,
			SourceID:       in.SourceID,
			ActorRoleID:    b.RoleID,
			ActorSessionID: b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"sent": true, "target_role": in.TargetRole})
	})

	// 21. inbox_list
	type inboxListIn struct {
		Project string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		Role    string `json:"role,omitempty" jsonschema:"Role slug or ID (defaults to current role)"`
		Status  string `json:"status,omitempty" jsonschema:"Filter by status: unread, acked, or resolved"`
		Limit   int    `json:"limit,omitempty" jsonschema:"Max mentions to return"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "inbox_list",
		Description: "List mentions and soft-ownership alerts in a role's inbox.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in inboxListIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		targetRole := in.Role
		if targetRole == "" {
			targetRole = b.RoleID
		}
		mentions, err := s.svc.ListMentions(ctx, b.ProjectID, targetRole, in.Status, in.Limit)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"mentions": mentions})
	})

	// 22. inbox_update
	type inboxUpdateIn struct {
		Project   string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		MentionID string `json:"mention_id" jsonschema:"Mention ID to update"`
		Status    string `json:"status" jsonschema:"acked or resolved (or unread)"`
		Reply     string `json:"reply,omitempty" jsonschema:"Optional reply sent back to the sender role"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "inbox_update",
		Description: "Acknowledge or resolve a mention in your inbox, optionally sending a reply mention back.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in inboxUpdateIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		m, err := s.svc.UpdateMentionStatus(ctx, b.ProjectID, in.MentionID, domain.MentionStatus(in.Status), in.Reply, b.RoleID, b.SessionID)
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{"mention": m})
	})

	// 23. inbox_wait
	type inboxWaitIn struct {
		Project         string `json:"project,omitempty" jsonschema:"Project ID or slug"`
		Role            string `json:"role,omitempty" jsonschema:"Role slug or ID to watch (defaults to current role)"`
		TimeoutSeconds  int    `json:"timeout_seconds,omitempty" jsonschema:"Long-poll wait duration in seconds (1-120, default 55)"`
		WatchBlackboard *bool  `json:"watch_blackboard,omitempty" jsonschema:"Wake on new blackboard posts from other roles (default true)"`
		WatchDAG        *bool  `json:"watch_dag,omitempty" jsonschema:"Wake on DAG node/status changes from other roles (default true)"`
	}
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "inbox_wait",
		Description: "Long-poll until an unread mention, blackboard post, or DAG update arrives for your role (or timeout_seconds elapses). Returns immediately if unread mentions already exist.",
	}, func(ctx context.Context, req *mcp.CallToolRequest, in inboxWaitIn) (*mcp.CallToolResult, any, error) {
		b, err := s.resolveBinding(ctx, req, state, in.Project)
		if err != nil {
			return nil, nil, err
		}
		watchBB := true
		if in.WatchBlackboard != nil {
			watchBB = *in.WatchBlackboard
		}
		watchDAG := true
		if in.WatchDAG != nil {
			watchDAG = *in.WatchDAG
		}
		res, err := s.svc.WaitForInboxEvents(ctx, service.WaitInboxInput{
			ProjectID:       b.ProjectID,
			Role:            in.Role,
			TimeoutSeconds:  in.TimeoutSeconds,
			WatchBlackboard: watchBB,
			WatchDAG:        watchDAG,
			ActorRoleID:     b.RoleID,
			ActorSessionID:  b.SessionID,
		})
		if err != nil {
			return nil, nil, err
		}
		return s.respond(ctx, b, map[string]any{
			"woke":            res.Woke,
			"reason":          res.Reason,
			"role_slug":       res.RoleSlug,
			"trigger_event":   res.TriggerEvent,
			"unread_mentions": res.UnreadMentions,
		})
	})
}
