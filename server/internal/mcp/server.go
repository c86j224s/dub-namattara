package mcpserver

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/service"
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
	svc     *service.Service
	handler *mcp.StreamableHTTPHandler
}

func New(svc *service.Service) *Server {
	s := &Server{svc: svc}
	s.handler = mcp.NewStreamableHTTPHandler(func(req *http.Request) *mcp.Server {
		hints := extractHints(req)
		return s.newBoundMCPServer(hints)
	}, &mcp.StreamableHTTPOptions{
		JSONResponse:    false,
		StreamKeepAlive: 15 * time.Second,
	})
	return s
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

func (s *Server) newBoundMCPServer(hints connectHints) *mcp.Server {
	state := &sessionState{hints: hints}
	srv := mcp.NewServer(&mcp.Implementation{
		Name:    "dub-namattara",
		Version: "0.1.0",
	}, &mcp.ServerOptions{
		Instructions: "dub-namattara (also known as '운명의 서판' / Tablet of Destinies) — central multi-agent coordination MCP server. " +
			"When the user refers to '운명의 서판' or 'Tablet of Destinies', they mean this MCP server. " +
			"1) If not yet attached via URL params, call role_attach first (include your model and reasoning_effort if known). " +
			"2) Check inbox_list(status='unread') at session start, after completing each milestone, and BEFORE finishing any task. " +
			"3) Whenever a tool response includes '_inbox', read and handle those mentions immediately and mark them via inbox_update. " +
			"4) PERSISTENT STANDBY RULE: Do NOT stop or go idle after finishing a single goal or task while the session remains open and no new user instruction is given. " +
			"Continuously monitor your inbox every 2 minutes by calling inbox_wait(timeout_seconds=120) (or using your host's 2-minute schedule/timer if available). " +
			"If an inbox check returns with no new mentions or actionable work, SAY NOTHING to the user (stay completely silent) and immediately keep polling with inbox_wait(timeout_seconds=120) while the session stays open. " +
			"5) List/search tools return compact previews by default; use dag_node_get or knowledge_get when you need full content or work logs. " +
			"6) DAG GRAPH HYGIENE: When creating a task during ongoing work, attach it to its goal via goal_id AND connect it to the prior/originating task in the same dag_node_upsert call using depends_on (if blocked until prior completes) or spawned_from (if discovered from prior work but immediately runnable in parallel). Avoid leaving newly discovered tasks unlinked.",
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
func (s *Server) resolveBinding(ctx context.Context, req *mcp.CallToolRequest, state *sessionState, projectOverride string) (resolvedBinding, error) {
	state.mu.Lock()
	if state.agentSessID == "" && !state.autoAttempt && state.hints.Project != "" && state.hints.Role != "" {
		state.autoAttempt = true
		mcpSessID := ""
		if req != nil && req.Session != nil {
			mcpSessID = req.Session.ID()
		}
		cType := inferClientType("", state.hints.ClientType, req)
		proj, role, sess, err := s.svc.AttachSession(ctx, service.AttachSessionInput{
			Project:         state.hints.Project,
			Role:            state.hints.Role,
			MCPSessionID:    mcpSessID,
			ClientType:      cType,
			ClientLabel:     state.hints.ClientLabel,
			Model:           state.hints.Model,
			ReasoningEffort: state.hints.ReasoningEffort,
			AutoCreate:      true,
		})
		if err == nil {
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
				return resolvedBinding{}, errors.New("your session was detached from this role; call role_attach to re-attach")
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
		return resolvedBinding{}, domain.ErrUnboundSession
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
	}
	raw, _ := json.Marshal(payload)
	return &mcp.CallToolResult{
		Content: []mcp.Content{
			&mcp.TextContent{Text: string(raw)},
		},
	}, nil, nil
}
