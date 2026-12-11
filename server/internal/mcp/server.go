package mcpserver

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/events"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/tmux"
)

type connectHints struct {
	Project         string
	Role            string
	ClientType      string
	ClientLabel     string
	Model           string
	ReasoningEffort string
}

type sessionState struct {
	mu           sync.Mutex
	hints        connectHints
	autoAttempt  bool
	projectID    string
	projectSlug  string
	roleID       string
	roleSlug     string
	agentSessID  string
	clientType   string
	clientLabel  string
}

type Server struct {
	svc        *service.Service
	hub        *events.Hub
	tmux       *tmux.Manager
	mcpBaseURL string
	handler    *mcp.StreamableHTTPHandler
}

type Option func(*Server)

func WithTmuxManager(mgr *tmux.Manager) Option {
	return func(s *Server) {
		if mgr != nil {
			s.tmux = mgr
		}
	}
}

func WithEventHub(hub *events.Hub) Option {
	return func(s *Server) {
		if hub != nil {
			s.hub = hub
		}
	}
}

func WithMCPBaseURL(rawURL string) Option {
	return func(s *Server) {
		if strings.TrimSpace(rawURL) != "" {
			s.mcpBaseURL = strings.TrimSpace(rawURL)
		}
	}
}

func New(svc *service.Service, opts ...Option) *Server {
	s := &Server{
		svc:        svc,
		mcpBaseURL: "http://127.0.0.1:8787/mcp",
	}
	for _, opt := range opts {
		if opt != nil {
			opt(s)
		}
	}
	if s.tmux == nil {
		s.tmux = tmux.NewManager(s.mcpBaseURL)
	}
	s.handler = mcp.NewStreamableHTTPHandler(func(req *http.Request) *mcp.Server {
		hints := extractHints(req)
		return s.newBoundMCPServer(hints)
	}, &mcp.StreamableHTTPOptions{
		JSONResponse:    false,
		StreamKeepAlive: 15 * time.Second,
	})
	return s
}

func (s *Server) publishTmuxUpdated(projectID, summary string) {
	if s.hub == nil || strings.TrimSpace(projectID) == "" {
		return
	}
	s.hub.Publish(domain.ActivityEvent{
		ID:         fmt.Sprintf("tmux-%d", time.Now().UnixNano()),
		ProjectID:  projectID,
		Action:     "tmux.updated",
		TargetType: "tmux",
		TargetID:   projectID,
		Summary:    summary,
		CreatedAt:  time.Now().UTC(),
	})
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.handler.ServeHTTP(w, r)
}

func extractHints(req *http.Request) connectHints {
	q := req.URL.Query()
	firstNonEmpty := func(vals ...string) string {
		for _, v := range vals {
			if strings.TrimSpace(v) != "" {
				return strings.TrimSpace(v)
			}
		}
		return ""
	}
	return connectHints{
		Project:         firstNonEmpty(q.Get("project"), req.Header.Get("X-Project")),
		Role:            firstNonEmpty(q.Get("role"), req.Header.Get("X-Role")),
		ClientType:      firstNonEmpty(q.Get("client"), req.Header.Get("X-Client-Type")),
		ClientLabel:     firstNonEmpty(q.Get("label"), req.Header.Get("X-Client-Label")),
		Model:           firstNonEmpty(q.Get("model"), req.Header.Get("X-Model")),
		ReasoningEffort: firstNonEmpty(q.Get("effort"), q.Get("reasoning_effort"), req.Header.Get("X-Reasoning-Effort")),
	}
}

func inferClientType(explicit, hint string, req *mcp.CallToolRequest) string {
	for _, cand := range []string{explicit, hint} {
		if v := strings.TrimSpace(cand); v != "" {
			return v
		}
	}
	if req != nil && req.GetExtra() != nil {
		if v := strings.TrimSpace(req.GetExtra().Header.Get("X-Client-Type")); v != "" {
			return v
		}
	}
	if req != nil {
		if info := req.ClientInfo(); info != nil {
			name := strings.ToLower(strings.TrimSpace(info.Name))
			switch {
			case strings.Contains(name, "claude"):
				return string(domain.ClientClaudeCode)
			case strings.Contains(name, "codex"):
				return string(domain.ClientCodex)
			case strings.Contains(name, "grok"):
				return string(domain.ClientGrokBuild)
			case strings.Contains(name, "antigravity"), strings.Contains(name, "agy"):
				return string(domain.ClientAntigravity)
			}
		}
	}
	return string(domain.ClientCustom)
}

func inferClientLabel(explicit, hint string, req *mcp.CallToolRequest) string {
	for _, cand := range []string{explicit, hint} {
		if v := strings.TrimSpace(cand); v != "" {
			return v
		}
	}
	if req != nil {
		if info := req.ClientInfo(); info != nil {
			name := strings.TrimSpace(info.Name)
			ver := strings.TrimSpace(info.Version)
			if name != "" && ver != "" {
				return name + "/" + ver
			}
			if name != "" {
				return name
			}
		}
	}
	return ""
}

func describeClientSource(req *mcp.CallToolRequest) string {
	var parts []string
	if req != nil {
		if info := req.ClientInfo(); info != nil {
			name := strings.TrimSpace(info.Name)
			ver := strings.TrimSpace(info.Version)
			if name != "" && ver != "" {
				parts = append(parts, "client="+name+"@"+ver)
			} else if name != "" {
				parts = append(parts, "client="+name)
			}
		}
		if req.GetExtra() != nil {
			if ua := strings.TrimSpace(req.GetExtra().Header.Get("User-Agent")); ua != "" {
				parts = append(parts, "ua="+ua)
			}
		}
	}
	return strings.Join(parts, " ")
}

func (s *Server) newBoundMCPServer(hints connectHints) *mcp.Server {
	state := &sessionState{hints: hints}
	srv := mcp.NewServer(&mcp.Implementation{
		Name:    "dub-namattara",
		Version: "0.1.0",
	}, &mcp.ServerOptions{
		Instructions: "dub-namattara (also known as '운명의 서판' / Tablet of Destinies) — central multi-agent coordination MCP server. " +
			"When the user refers to '운명의 서판' or 'Tablet of Destinies', they mean this MCP server. " +
			"1) ROLE ATTACH & RECONNECT: If not attached via URL params — or immediately after any MCP reconnect, server restart, context compaction, or detached/unbound error — call role_attach(project, role, client_type, client_label, model, reasoning_effort) FIRST before calling any other tool, then retry your intended call. Never silently drop your role identity. " +
			"2) Check inbox_list(status='unread') at session start, after completing each milestone, and BEFORE finishing any task. " +
			"3) INBOX STATUSES (acked vs resolved): Whenever a tool response includes '_inbox' or inbox_list returns mentions, handle them and update via inbox_update: " +
			"- Use status='acked' ONLY while a mention is acknowledged/in-progress, put on hold, or still awaiting follow-up/decision (shows as ACKED in the console). " +
			"- Use status='resolved' as soon as the mention is handled, answered, approved/decided, or FYI-only with no further action needed (shows as DONE in the console). Never leave finished mentions stuck in 'acked'. " +
			"4) STANDBY vs INTERACTIVE MODE: " +
			"- Inner-loop worker roles (@backend, @frontend, @qa, etc.): do NOT stop or go idle after finishing a task OR when blocked (by a tool/permission/environment error, missing info, or awaiting @chief/@human decision/reply) while the session stays open and no explicit termination instruction is given. " +
			"If blocked, report the blocker on the tablet via mention_send (to @chief or @human), work_log_add(kind='blocker'), and/or dag_task_claim(status='blocked') (and include a brief terminal summary if helpful), then IMMEDIATELY return to calling inbox_wait(timeout_seconds=120) (or your host's 2-minute schedule/timer) so you stay reachable and wake up as soon as you are unblocked — NEVER stop polling inbox_wait just because you reported a blocker. When idle with nothing arriving, stay silent to the user and keep calling inbox_wait(timeout_seconds=120). " +
			"- Outer-loop / interactive CLI sessions (@chief, or any raw Claude Code/Codex session conversing directly with the user): stay INTERACTIVE (on-demand) by default — complete the user's request and immediately return control to the prompt so the user can freely use native CLI harnesses. Only enter a continuous inbox_wait loop when the user explicitly requests monitoring/autopilot mode or when running as a dedicated background loop. " +
			"5) List/search tools return compact previews by default; use dag_node_get or knowledge_get when you need full content or work logs. " +
			"6) DAG GRAPH HYGIENE: When creating a task during ongoing work, attach it to its goal via goal_id AND connect it to the prior/originating task in the same dag_node_upsert call using depends_on (blocking wait until prior completes), spawned_from (non-blocking derivation/follow-up, e.g. design derived from requirements), or handoff_from / relation='handoff' (non-blocking intermediate artifact/interface handoff enabling parallel start, e.g. Core hands off API to QA while Core continues). Avoid leaving newly discovered tasks unlinked. " +
			"7) KNOWLEDGE vs WORKLOG vs BLACKBOARD: " +
			"- WorkLog (work_log_add): ephemeral per-task progress, handoffs, blockers, and artifacts. " +
			"- Blackboard (blackboard_post): live team announcements, cross-role discussions, and pinned active rules. " +
			"- Knowledge (knowledge_upsert): durable, reusable facts, architecture/design decisions, API/schema specs, conventions, and troubleshooting memories that future sessions must remember. " +
			"Two-tier ownership: (a) Every domain agent MUST search knowledge_search before major design/implementation work and record durable domain specs, decisions, conventions, or gotchas via knowledge_upsert (use scope='role' for role-local notes or scope='project' for cross-role contracts, and link to tasks with knowledge_edge_upsert); " +
			"(b) An orchestrator/chief role (if present) curates project-wide knowledge, resolves duplicates via mode='supersede', marks outdated entries stale, and promotes reusable role memories via promote_to_project=true. " +
			"8) CHIEF / OUTER-LOOP DELEGATION & AUTOPILOT: @chief is the outer-loop coordinator and human delegate. " +
			"Use inbox_list(role='human', status='unread') to inspect @human's inbox without prematurely marking mentions read. " +
			"When instructed by the user (e.g. 'brief my mentions', 'approve #1, hold #2, mark the rest read') OR when project autopilot=true and the decision fits within pinned Blackboard/Knowledge guardrails, use inbox_update (single mention_id with reply prefixed '[via @chief]', or bulk all_unread_for_role='human' / mention_ids) to handle @human's mentions: mark approved/handled/FYI-read items as status='resolved' (DONE), and use status='acked' (ACKED) ONLY for items put on hold or still awaiting follow-up. " +
			"When autopilot=false (Supervised mode), never auto-approve irreversible or high-impact decisions on @human's behalf — escalate them to @human. " +
			"For worker connection recovery: if a worker appears disconnected, unresponsive, or blocked by a stale active session lock, call role_health(role=..., include_logs=true) first to inspect active_session idle time, last_tool, and tmux pane status/logs. Prefer preserving running work via role_recover(role=..., action='detach_stale') when the tmux worker is still running, or role_recover(role=..., action='resume') when the window exited/is offline; escalate to role_recover(role=..., action='force_kill_resume') ONLY when tmux logs confirm the agent is hung, dead, or unrecoverable.",
	})
	s.registerTools(srv, state)
	return srv
}

type resolvedBinding struct {
	ProjectID   string
	ProjectSlug string
	RoleID      string
	RoleSlug    string
	SessionID   string
	ClientType  string
}

// resolveBinding ensures the session is attached (auto-attaching from URL/header hints on first use if provided)
// and verifies the session hasn't been detached by the operator.
func (s *Server) resolveBinding(ctx context.Context, req *mcp.CallToolRequest, state *sessionState, projectOverride string, requireRole bool) (resolvedBinding, error) {
	state.mu.Lock()
	if state.agentSessID == "" && !state.autoAttempt && state.hints.Project != "" && state.hints.Role != "" {
		state.autoAttempt = true
		mcpSessID := ""
		if req != nil && req.Session != nil {
			mcpSessID = req.Session.ID()
		}
		cType := inferClientType("", state.hints.ClientType, req)
		label := inferClientLabel("", state.hints.ClientLabel, req)
		srcInfo := describeClientSource(req)
		proj, role, sess, err := s.svc.AttachSession(ctx, service.AttachSessionInput{
			Project:         state.hints.Project,
			Role:            state.hints.Role,
			MCPSessionID:    mcpSessID,
			ClientType:      cType,
			ClientLabel:     label,
			Model:           state.hints.Model,
			ReasoningEffort: state.hints.ReasoningEffort,
			SourceInfo:      srcInfo,
			AutoCreate:      true,
		})
		if err != nil {
			if errors.Is(err, domain.ErrRoleOccupied) {
				state.autoAttempt = false
				state.mu.Unlock()
				return resolvedBinding{}, err
			}
		} else {
			state.projectID = proj.ID
			state.projectSlug = proj.Slug
			state.roleID = role.ID
			state.roleSlug = role.Slug
			state.agentSessID = sess.ID
			state.clientType = string(sess.ClientType)
			state.clientLabel = sess.ClientLabel
		}
	}
	b := resolvedBinding{
		ProjectID:   state.projectID,
		ProjectSlug: state.projectSlug,
		RoleID:      state.roleID,
		RoleSlug:    state.roleSlug,
		SessionID:   state.agentSessID,
		ClientType:  state.clientType,
	}
	state.mu.Unlock()

	if b.SessionID != "" {
		if _, err := s.svc.CheckSessionActive(ctx, b.SessionID); err != nil {
			if errors.Is(err, domain.ErrSessionDetached) {
				state.mu.Lock()
				state.agentSessID = ""
				state.roleID = ""
				state.roleSlug = ""
				state.mu.Unlock()
				return resolvedBinding{}, fmt.Errorf("%w: your MCP session was detached from this role (e.g. operator detach or reconnect); call role_attach(project, role, model, reasoning_effort) first and then retry this tool", domain.ErrSessionDetached)
			}
			return resolvedBinding{}, err
		}
		toolName := ""
		if req != nil && req.Params != nil {
			toolName = req.Params.Name
		}
		s.svc.RecordSessionToolCall(ctx, b.ProjectID, b.SessionID, toolName)
	}

	if projectOverride == "" && b.ProjectID == "" {
		state.mu.Lock()
		hintProj := state.hints.Project
		state.mu.Unlock()
		if hintProj != "" {
			projectOverride = hintProj
		}
	}
	if projectOverride != "" {
		proj, err := s.svc.ResolveProject(ctx, projectOverride)
		if err != nil {
			return resolvedBinding{}, err
		}
		if proj.ID != b.ProjectID {
			b.ProjectID = proj.ID
			b.ProjectSlug = proj.Slug
			// Different project than bound session: act without cross-project session ID
			b.RoleID = ""
			b.RoleSlug = ""
			b.SessionID = ""
		}
	}
	if b.ProjectID == "" {
		return resolvedBinding{}, fmt.Errorf("%w: call role_attach(project, role, model, reasoning_effort) first (required on initial connect and after any MCP reconnect or server restart), then retry this tool", domain.ErrUnboundSession)
	}
	if requireRole && (b.RoleID == "" || b.SessionID == "") {
		return resolvedBinding{}, fmt.Errorf("%w: this MCP session is not attached to a role in project %q (this commonly happens after an MCP reconnect or server restart on a shared project URL); call role_attach(project=%q, role=<your-role>, model=<your-model>, reasoning_effort=<effort>) first, then retry this tool", domain.ErrUnboundSession, b.ProjectSlug, b.ProjectSlug)
	}
	return b, nil
}

func (s *Server) respond(ctx context.Context, b resolvedBinding, payload map[string]any) (*mcp.CallToolResult, any, error) {
	if b.ProjectID != "" && b.RoleID != "" {
		if inbox, err := s.svc.GetUnreadInboxSummary(ctx, b.ProjectID, b.RoleID); err == nil && inbox.UnreadCount > 0 {
			payload["_inbox"] = compactInboxSummary(inbox)
			if len(inbox.Latest) > 0 {
				ids := make([]string, len(inbox.Latest))
				for i := range inbox.Latest {
					ids[i] = inbox.Latest[i].ID
				}
				_, _ = s.svc.MarkMentionsRead(ctx, b.ProjectID, ids, b.RoleID, b.SessionID)
			}
		}
	}
	if b.RoleSlug != "" {
		payload["_actor"] = map[string]any{
			"project":    b.ProjectSlug,
			"role":       b.RoleSlug,
			"session_id": b.SessionID,
		}
	} else if b.ProjectSlug != "" {
		payload["_warning"] = fmt.Sprintf("MCP session is not attached to a role in project %q. Call role_attach(project=%q, role=<your-role>, model=<your-model>, reasoning_effort=<effort>) before performing work or polling inbox.", b.ProjectSlug, b.ProjectSlug)
	}
	raw, _ := json.Marshal(payload)
	return &mcp.CallToolResult{
		Content: []mcp.Content{
			&mcp.TextContent{Text: string(raw)},
		},
	}, nil, nil
}
