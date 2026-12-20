package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/events"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/tmux"
)

type Handler struct {
	svc        *service.Service
	hub        *events.Hub
	tmux       *tmux.Manager
	mcpBaseURL string
}

type Option func(*Handler)

func WithMCPBaseURL(rawURL string) Option {
	return func(h *Handler) {
		if strings.TrimSpace(rawURL) != "" {
			h.mcpBaseURL = strings.TrimSpace(rawURL)
		}
	}
}

func WithTmuxManager(mgr *tmux.Manager) Option {
	return func(h *Handler) {
		if mgr != nil {
			h.tmux = mgr
		}
	}
}

func NewRouter(svc *service.Service, hub *events.Hub, opts ...Option) http.Handler {
	h := &Handler{
		svc:        svc,
		hub:        hub,
		mcpBaseURL: "http://127.0.0.1:8787/mcp",
	}
	for _, opt := range opts {
		if opt != nil {
			opt(h)
		}
	}
	if h.tmux == nil {
		h.tmux = tmux.NewManager(h.mcpBaseURL)
	}
	mux := http.NewServeMux()

	mux.HandleFunc("GET /api/v1/health", h.health)
	mux.HandleFunc("GET /api/v1/fs/browse", h.browseFilesystem)
	mux.HandleFunc("GET /api/v1/projects", h.listProjects)
	mux.HandleFunc("POST /api/v1/projects", h.createProject)
	mux.HandleFunc("PATCH /api/v1/projects/{projectId}", h.updateProject)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/overview", h.projectOverview)

	mux.HandleFunc("GET /api/v1/team-presets", h.listTeamPresets)
	mux.HandleFunc("POST /api/v1/team-presets", h.saveTeamPreset)
	mux.HandleFunc("DELETE /api/v1/team-presets/{presetId}", h.deleteTeamPreset)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/team-presets/{presetId}/apply", h.applyTeamPreset)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/roles", h.listRoles)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/roles", h.upsertRole)
	mux.HandleFunc("PUT /api/v1/projects/{projectId}/roles/{roleId}", h.upsertRole)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/roles/{roleId}/inbox-check", h.inboxCheck)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/sessions", h.listSessions)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/sessions/detach-all", h.detachAllProjectSessions)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/sessions/{sessionId}/detach", h.detachSession)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/tmux", h.tmuxStatus)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/tmux/start", h.tmuxStart)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/tmux/stop", h.tmuxStop)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/tmux/logs", h.tmuxLogs)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/tmux/send-keys", h.tmuxSendKeys)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/dag", h.getDAG)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/dag/nodes", h.upsertDAGNode)
	mux.HandleFunc("PUT /api/v1/projects/{projectId}/dag/nodes/{nodeId}", h.upsertDAGNode)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/dag/edges", h.addDAGEdge)
	mux.HandleFunc("DELETE /api/v1/projects/{projectId}/dag/edges/{edgeId}", h.removeDAGEdge)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/dag/nodes/{nodeId}/logs", h.listWorkLogs)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/dag/nodes/{nodeId}/logs", h.addWorkLog)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/knowledge", h.searchKnowledge)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/knowledge/nodes", h.upsertKnowledgeNode)
	mux.HandleFunc("PUT /api/v1/projects/{projectId}/knowledge/nodes/{nodeId}", h.upsertKnowledgeNode)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/knowledge/nodes/{nodeId}/status", h.markKnowledgeStatus)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/knowledge/nodes/{nodeId}/history", h.knowledgeHistory)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/knowledge/nodes/{nodeId}/subgraph", h.knowledgeSubgraph)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/knowledge/edges", h.upsertKnowledgeEdge)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/knowledge/links", h.linkDAGKnowledge)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/blackboard", h.listBlackboard)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/blackboard", h.createBlackboardPost)
	mux.HandleFunc("PATCH /api/v1/projects/{projectId}/blackboard/{postId}/pin", h.pinBlackboardPost)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/mentions", h.listMentions)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/mentions", h.sendMention)
	mux.HandleFunc("POST /api/v1/projects/{projectId}/mentions/bulk", h.bulkUpdateMentions)
	mux.HandleFunc("PATCH /api/v1/projects/{projectId}/mentions/{mentionId}", h.updateMention)

	mux.HandleFunc("GET /api/v1/projects/{projectId}/activity", h.listActivity)
	mux.HandleFunc("GET /api/v1/projects/{projectId}/events", h.streamEvents)

	return corsMiddleware(mux)
}

func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Actor-Role, X-Project, X-Role, X-Client-Type")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, err error) {
	code := http.StatusInternalServerError
	switch {
	case errors.Is(err, domain.ErrInvalidInput):
		code = http.StatusBadRequest
	case errors.Is(err, domain.ErrNotFound):
		code = http.StatusNotFound
	case errors.Is(err, domain.ErrConflict), errors.Is(err, domain.ErrCycleDetected), errors.Is(err, domain.ErrRoleOccupied):
		code = http.StatusConflict
	case errors.Is(err, domain.ErrSessionDetached):
		code = http.StatusGone
	}
	writeJSON(w, code, map[string]any{"error": err.Error()})
}

func decodeJSON(r *http.Request, out any) error {
	if r.Body == nil {
		return nil
	}
	dec := json.NewDecoder(r.Body)
	return dec.Decode(out)
}

func (h *Handler) actorRoleID(r *http.Request, projectID, explicit string) string {
	roleKey := strings.TrimSpace(explicit)
	if roleKey == "" {
		roleKey = strings.TrimSpace(r.Header.Get("X-Actor-Role"))
	}
	if roleKey == "" {
		roleKey = "human"
	}
	role, err := h.svc.GetRole(r.Context(), projectID, roleKey)
	if err != nil {
		return ""
	}
	return role.ID
}

func (h *Handler) health(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"status": "ok", "time": time.Now().UTC()})
}

func (h *Handler) listProjects(w http.ResponseWriter, r *http.Request) {
	projects, err := h.svc.ListProjects(r.Context())
	if err != nil {
		writeError(w, err)
		return
	}
	tmuxSessions := h.tmux.ListRunningSessions(r.Context())
	for i := range projects {
		if wins, ok := tmuxSessions[tmux.SessionName(projects[i].Slug)]; ok {
			projects[i].TmuxRunning = true
			projects[i].TmuxActiveWindows = wins
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"projects": projects})
}

func (h *Handler) createProject(w http.ResponseWriter, r *http.Request) {
	var in service.CreateProjectInput
	if err := decodeJSON(r, &in); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	proj, human, err := h.svc.CreateProject(r.Context(), in)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"project": proj, "human_role": human})
}

func (h *Handler) updateProject(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Autopilot *bool   `json:"autopilot"`
		RootPath  *string `json:"root_path"`
		ActorRole string  `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	if body.Autopilot == nil && body.RootPath == nil {
		writeError(w, fmt.Errorf("%w: autopilot or root_path field is required", domain.ErrInvalidInput))
		return
	}
	actorRoleID := h.actorRoleID(r, proj.ID, body.ActorRole)
	updated := proj
	if body.Autopilot != nil {
		updated, err = h.svc.SetProjectAutopilot(r.Context(), proj.ID, *body.Autopilot, actorRoleID, "")
		if err != nil {
			writeError(w, err)
			return
		}
	}
	if body.RootPath != nil {
		updated, err = h.svc.SetProjectRootPath(r.Context(), proj.ID, *body.RootPath, actorRoleID, "")
		if err != nil {
			writeError(w, err)
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"project": updated})
}

type fsEntry struct {
	Name  string `json:"name"`
	Path  string `json:"path"`
	IsDir bool   `json:"is_dir"`
}

func (h *Handler) browseFilesystem(w http.ResponseWriter, r *http.Request) {
	homeDir, _ := os.UserHomeDir()
	cwdDir, _ := os.Getwd()

	rawPath := strings.TrimSpace(r.URL.Query().Get("path"))
	if rawPath == "" {
		if homeDir != "" {
			rawPath = homeDir
		} else if cwdDir != "" {
			rawPath = cwdDir
		} else {
			rawPath = "/"
		}
	} else if rawPath == "~" || strings.HasPrefix(rawPath, "~/") {
		if homeDir != "" {
			if rawPath == "~" {
				rawPath = homeDir
			} else {
				rawPath = filepath.Join(homeDir, rawPath[2:])
			}
		}
	}

	absPath, err := filepath.Abs(filepath.Clean(rawPath))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": fmt.Sprintf("invalid path: %v", err)})
		return
	}

	info, err := os.Stat(absPath)
	if err != nil {
		switch {
		case os.IsNotExist(err):
			writeJSON(w, http.StatusNotFound, map[string]any{"error": fmt.Sprintf("path not found: %s", absPath)})
		case os.IsPermission(err):
			writeJSON(w, http.StatusForbidden, map[string]any{"error": fmt.Sprintf("permission denied: %s", absPath)})
		default:
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		}
		return
	}
	if !info.IsDir() {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "path is not a directory"})
		return
	}

	dirEntries, err := os.ReadDir(absPath)
	if err != nil {
		if os.IsPermission(err) {
			writeJSON(w, http.StatusForbidden, map[string]any{"error": fmt.Sprintf("permission denied: %s", absPath)})
		} else {
			writeJSON(w, http.StatusInternalServerError, map[string]any{"error": err.Error()})
		}
		return
	}

	showHidden := r.URL.Query().Get("show_hidden") == "true"
	entries := make([]fsEntry, 0, len(dirEntries))
	for _, e := range dirEntries {
		name := e.Name()
		if !showHidden && strings.HasPrefix(name, ".") {
			continue
		}
		fullPath := filepath.Join(absPath, name)
		isDir := e.IsDir()
		if !isDir && (e.Type()&os.ModeSymlink != 0) {
			if st, sErr := os.Stat(fullPath); sErr == nil && st.IsDir() {
				isDir = true
			}
		}
		entries = append(entries, fsEntry{
			Name:  name,
			Path:  fullPath,
			IsDir: isDir,
		})
	}

	sort.Slice(entries, func(i, j int) bool {
		if entries[i].IsDir != entries[j].IsDir {
			return entries[i].IsDir
		}
		return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
	})

	const maxEntries = 500
	total := len(entries)
	truncated := total > maxEntries
	if truncated {
		entries = entries[:maxEntries]
	}

	parentPath := filepath.Dir(absPath)
	if parentPath == absPath {
		parentPath = ""
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"current_path": absPath,
		"parent_path":  parentPath,
		"home_path":    homeDir,
		"cwd_path":     cwdDir,
		"entries":      entries,
		"total":        total,
		"truncated":    truncated,
	})
}

func (h *Handler) projectOverview(w http.ResponseWriter, r *http.Request) {
	ov, err := h.svc.GetWorkspaceOverview(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"overview": ov})
}

func (h *Handler) listRoles(w http.ResponseWriter, r *http.Request) {
	roles, err := h.svc.ListRoles(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"roles": roles})
}

func (h *Handler) upsertRole(w http.ResponseWriter, r *http.Request) {
	projectID := r.PathValue("projectId")
	var body struct {
		Slug        string               `json:"slug"`
		Name        string               `json:"name"`
		Description string               `json:"description"`
		Scope       domain.RoleScope     `json:"scope"`
		Launcher    *domain.RoleLauncher `json:"launcher"`
		ActorRole   string               `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	proj, err := h.svc.ResolveProject(r.Context(), projectID)
	if err != nil {
		writeError(w, err)
		return
	}
	role, err := h.svc.UpsertRole(r.Context(), service.UpsertRoleInput{
		ProjectID:   proj.ID,
		RoleID:      r.PathValue("roleId"),
		Slug:        body.Slug,
		Name:        body.Name,
		Description: body.Description,
		Scope:       body.Scope,
		Launcher:    body.Launcher,
		ActorRoleID: h.actorRoleID(r, proj.ID, body.ActorRole),
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"role": role})
}

func (h *Handler) listSessions(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	activeOnly := r.URL.Query().Get("active_only") == "true"
	sessions, err := h.svc.ListSessions(r.Context(), proj.ID, r.URL.Query().Get("role_id"), activeOnly)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": sessions})
}

func (h *Handler) detachSession(w http.ResponseWriter, r *http.Request) {
	sess, err := h.svc.DetachSession(r.Context(), r.PathValue("sessionId"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"session": sess})
}

func (h *Handler) detachAllProjectSessions(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		StopTmux bool  `json:"stop_tmux"`
		Force    *bool `json:"force"`
	}
	if err := decodeJSON(r, &body); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}

	tmuxStopped := false
	var tmuxErrMsg string
	if body.StopTmux {
		force := true
		if body.Force != nil {
			force = *body.Force
		}
		roles, _ := h.svc.ListRoles(r.Context(), proj.ID)
		hasHistory, _ := h.svc.RoleSessionHistoryMap(r.Context(), proj.ID)
		if _, stopErr := h.tmux.StopAll(r.Context(), proj, roles, hasHistory, force); stopErr == nil {
			tmuxStopped = true
			h.publishTmuxUpdated(proj.ID, fmt.Sprintf("tmux stop all (force=%v)", force))
		} else {
			tmuxErrMsg = stopErr.Error()
		}
	}

	detached, err := h.svc.DetachProjectSessions(r.Context(), proj.ID)
	if err != nil {
		writeError(w, err)
		return
	}
	resp := map[string]any{
		"detached":     detached,
		"tmux_stopped": tmuxStopped,
	}
	if tmuxErrMsg != "" {
		resp["tmux_error"] = tmuxErrMsg
	}
	writeJSON(w, http.StatusOK, resp)
}

func tmuxWindowRunning(st tmux.ProjectStatus, roleID string) bool {
	for _, w := range st.Windows {
		if w.RoleID == roleID {
			return w.Running
		}
	}
	return false
}

func (h *Handler) getDAG(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	projectID := r.PathValue("projectId")
	nodes, edges, err := h.svc.ListDAG(r.Context(), projectID, q.Get("status"), q.Get("kind"), q.Get("owner_role"))
	if err != nil {
		writeError(w, err)
		return
	}
	links, _ := h.svc.ListDAGKnowledgeLinks(r.Context(), projectID)
	writeJSON(w, http.StatusOK, map[string]any{"nodes": nodes, "edges": edges, "knowledge_links": links})
}

func (h *Handler) upsertDAGNode(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Kind             string   `json:"kind"`
		Title            string   `json:"title"`
		Description      string   `json:"description"`
		Status           string   `json:"status"`
		Priority         int      `json:"priority"`
		OwnerRole        string   `json:"owner_role"`
		GoalID           string   `json:"goal_id"`
		DependsOn        []string `json:"depends_on"`
		SpawnedFrom      []string `json:"spawned_from"`
		HandoffFrom      []string `json:"handoff_from"`
		ExpectedRevision int      `json:"expected_revision"`
		ActorRole        string   `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	node, err := h.svc.UpsertDAGNode(r.Context(), service.UpsertDAGNodeInput{
		ProjectID:        proj.ID,
		NodeID:           r.PathValue("nodeId"),
		Kind:             domain.DAGKind(body.Kind),
		Title:            body.Title,
		Description:      body.Description,
		Status:           domain.DAGStatus(body.Status),
		Priority:         body.Priority,
		OwnerRole:        body.OwnerRole,
		GoalID:           body.GoalID,
		DependsOn:        body.DependsOn,
		SpawnedFrom:      body.SpawnedFrom,
		HandoffFrom:      body.HandoffFrom,
		ExpectedRevision: body.ExpectedRevision,
		ActorRoleID:      h.actorRoleID(r, proj.ID, body.ActorRole),
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"node": node})
}

func (h *Handler) addDAGEdge(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		FromNodeID string `json:"from_node_id"`
		ToNodeID   string `json:"to_node_id"`
		Relation   string `json:"relation"`
		ActorRole  string `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	edge, err := h.svc.AddDAGEdge(r.Context(), proj.ID, body.FromNodeID, body.ToNodeID, domain.DAGRelation(body.Relation),
		h.actorRoleID(r, proj.ID, body.ActorRole), "")
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"edge": edge})
}

func (h *Handler) removeDAGEdge(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	if err := h.svc.RemoveDAGEdge(r.Context(), proj.ID, r.PathValue("edgeId"), h.actorRoleID(r, proj.ID, ""), ""); err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"removed": true})
}

func (h *Handler) listWorkLogs(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	logs, err := h.svc.ListWorkLogs(r.Context(), proj.ID, r.PathValue("nodeId"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"work_logs": logs})
}

func (h *Handler) addWorkLog(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Kind      string   `json:"kind"`
		Content   string   `json:"content"`
		Artifacts []string `json:"artifacts"`
		ActorRole string   `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	wl, err := h.svc.AddWorkLog(r.Context(), service.AddWorkLogInput{
		ProjectID:   proj.ID,
		DAGNodeID:   r.PathValue("nodeId"),
		Kind:        domain.WorkLogKind(body.Kind),
		Content:     body.Content,
		Artifacts:   body.Artifacts,
		ActorRoleID: h.actorRoleID(r, proj.ID, body.ActorRole),
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"work_log": wl})
}

func (h *Handler) searchKnowledge(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	limit, _ := strconv.Atoi(q.Get("limit"))
	projectID := r.PathValue("projectId")
	nodes, edges, err := h.svc.SearchKnowledge(r.Context(), service.SearchKnowledgeInput{
		ProjectID: projectID,
		Query:     q.Get("q"),
		Scope:     q.Get("scope"),
		OwnerRole: q.Get("owner_role_id"),
		Kind:      q.Get("kind"),
		Status:    q.Get("status"),
		Tag:       q.Get("tag"),
		Limit:     limit,
	})
	if err != nil {
		writeError(w, err)
		return
	}
	links, _ := h.svc.ListDAGKnowledgeLinks(r.Context(), projectID)
	writeJSON(w, http.StatusOK, map[string]any{"nodes": nodes, "edges": edges, "dag_links": links})
}

func (h *Handler) upsertKnowledgeNode(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Mode             string   `json:"mode"`
		Scope            string   `json:"scope"`
		OwnerRole        string   `json:"owner_role"`
		Kind             string   `json:"kind"`
		Title            string   `json:"title"`
		Content          string   `json:"content"`
		Tags             []string `json:"tags"`
		ExpectedRevision int      `json:"expected_revision"`
		PromoteToProject bool     `json:"promote_to_project"`
		ActorRole        string   `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	node, err := h.svc.UpsertKnowledgeNode(r.Context(), service.UpsertKnowledgeInput{
		ProjectID:        proj.ID,
		NodeID:           r.PathValue("nodeId"),
		Mode:             body.Mode,
		Scope:            domain.KnowledgeScope(body.Scope),
		OwnerRole:        body.OwnerRole,
		Kind:             domain.KnowledgeKind(body.Kind),
		Title:            body.Title,
		Content:          body.Content,
		Tags:             body.Tags,
		ExpectedRevision: body.ExpectedRevision,
		PromoteToProject: body.PromoteToProject,
		ActorRoleID:      h.actorRoleID(r, proj.ID, body.ActorRole),
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"node": node})
}

func (h *Handler) markKnowledgeStatus(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Action    string `json:"action"`
		ActorRole string `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	node, err := h.svc.MarkKnowledgeStatus(r.Context(), proj.ID, r.PathValue("nodeId"), body.Action,
		h.actorRoleID(r, proj.ID, body.ActorRole), "")
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"node": node})
}

func (h *Handler) knowledgeHistory(w http.ResponseWriter, r *http.Request) {
	history, err := h.svc.GetKnowledgeHistory(r.Context(), r.PathValue("projectId"), r.PathValue("nodeId"))
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"history": history})
}

func (h *Handler) knowledgeSubgraph(w http.ResponseWriter, r *http.Request) {
	depth, _ := strconv.Atoi(r.URL.Query().Get("depth"))
	nodes, edges, links, err := h.svc.GetKnowledgeSubgraph(r.Context(), r.PathValue("projectId"), r.PathValue("nodeId"), depth, 100)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"nodes": nodes, "edges": edges, "dag_links": links})
}

func (h *Handler) upsertKnowledgeEdge(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		FromID    string `json:"from_id"`
		ToID      string `json:"to_id"`
		Relation  string `json:"relation"`
		Note      string `json:"note"`
		ActorRole string `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	edge, err := h.svc.UpsertKnowledgeEdge(r.Context(), proj.ID, body.FromID, body.ToID, body.Relation, body.Note,
		h.actorRoleID(r, proj.ID, body.ActorRole), "")
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"edge": edge})
}

func (h *Handler) linkDAGKnowledge(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		DAGNodeID       string `json:"dag_node_id"`
		KnowledgeNodeID string `json:"knowledge_node_id"`
		Relation        string `json:"relation"`
		ActorRole       string `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	link, err := h.svc.LinkDAGKnowledge(r.Context(), proj.ID, body.DAGNodeID, body.KnowledgeNodeID, body.Relation,
		h.actorRoleID(r, proj.ID, body.ActorRole), "")
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"link": link})
}

func (h *Handler) listBlackboard(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	limit, _ := strconv.Atoi(q.Get("limit"))
	posts, err := h.svc.ListBlackboardPosts(r.Context(), r.PathValue("projectId"), q.Get("pinned_only") == "true", limit)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"posts": posts})
}

func (h *Handler) createBlackboardPost(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		ParentPostID string   `json:"parent_post_id"`
		Title        string   `json:"title"`
		Content      string   `json:"content"`
		Pinned       bool     `json:"pinned"`
		Tags         []string `json:"tags"`
		ActorRole    string   `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	post, err := h.svc.CreateBlackboardPost(r.Context(), service.CreateBlackboardPostInput{
		ProjectID:    proj.ID,
		ParentPostID: body.ParentPostID,
		Title:        body.Title,
		Content:      body.Content,
		Pinned:       body.Pinned,
		Tags:         body.Tags,
		ActorRoleID:  h.actorRoleID(r, proj.ID, body.ActorRole),
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"post": post})
}

func (h *Handler) pinBlackboardPost(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Pinned    bool   `json:"pinned"`
		ActorRole string `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	if err := h.svc.SetBlackboardPin(r.Context(), proj.ID, r.PathValue("postId"), body.Pinned,
		h.actorRoleID(r, proj.ID, body.ActorRole), ""); err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"pinned": body.Pinned})
}

func (h *Handler) listMentions(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	limit, _ := strconv.Atoi(q.Get("limit"))
	page, err := h.svc.QueryMentions(r.Context(), service.QueryMentionsInput{
		ProjectID:   r.PathValue("projectId"),
		TargetRole:  q.Get("role_id"),
		Participant: q.Get("participant"),
		Status:      q.Get("status"),
		BeforeID:    q.Get("before_id"),
		Limit:       limit,
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"mentions":       page.Mentions,
		"has_more":       page.HasMore,
		"next_before_id": page.NextBeforeID,
	})
}

func (h *Handler) sendMention(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		TargetRole  string   `json:"target_role"`
		TargetRoles []string `json:"target_roles"`
		Message     string   `json:"message"`
		SourceType  string   `json:"source_type"`
		SourceID    string   `json:"source_id"`
		ActorRole   string   `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}

	rawTargets := body.TargetRoles
	if len(rawTargets) == 0 && strings.TrimSpace(body.TargetRole) != "" {
		rawTargets = []string{body.TargetRole}
	}
	seen := make(map[string]struct{}, len(rawTargets))
	targets := make([]string, 0, len(rawTargets))
	hasAll := false
	for _, t := range rawTargets {
		clean := strings.ToLower(strings.TrimPrefix(strings.TrimSpace(t), "@"))
		if clean == "" {
			continue
		}
		if clean == "all" {
			hasAll = true
			break
		}
		if _, ok := seen[clean]; !ok {
			seen[clean] = struct{}{}
			targets = append(targets, clean)
		}
	}
	if hasAll || len(targets) == 0 {
		targets = []string{"all"}
	}

	actorRoleID := h.actorRoleID(r, proj.ID, body.ActorRole)
	for _, target := range targets {
		if err := h.svc.SendMention(r.Context(), service.SendMentionInput{
			ProjectID:   proj.ID,
			TargetRole:  target,
			Message:     body.Message,
			SourceType:  body.SourceType,
			SourceID:    body.SourceID,
			ActorRoleID: actorRoleID,
		}); err != nil {
			writeError(w, err)
			return
		}
	}
	writeJSON(w, http.StatusCreated, map[string]any{"sent": true, "targets": targets})
}

func (h *Handler) updateMention(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Status    string `json:"status"`
		Reply     string `json:"reply"`
		ActorRole string `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	m, err := h.svc.UpdateMentionStatus(r.Context(), proj.ID, r.PathValue("mentionId"),
		domain.MentionStatus(body.Status), body.Reply, h.actorRoleID(r, proj.ID, body.ActorRole), "")
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"mention": m})
}

func (h *Handler) bulkUpdateMentions(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		MentionIDs []string `json:"mention_ids"`
		TargetRole string   `json:"target_role"`
		AllUnread  bool     `json:"all_unread"`
		Status     string   `json:"status"`
		ActorRole  string   `json:"actor_role"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	n, err := h.svc.BulkUpdateMentions(r.Context(), service.BulkUpdateMentionsInput{
		ProjectID:   proj.ID,
		MentionIDs:  body.MentionIDs,
		TargetRole:  body.TargetRole,
		AllUnread:   body.AllUnread,
		Status:      domain.MentionStatus(body.Status),
		ActorRoleID: h.actorRoleID(r, proj.ID, body.ActorRole),
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"updated": n})
}

func (h *Handler) listActivity(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	limit, _ := strconv.Atoi(q.Get("limit"))
	items, err := h.svc.ListActivity(r.Context(), r.PathValue("projectId"), q.Get("cross_domain") == "true", limit)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"activity": items})
}

func (h *Handler) streamEvents(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.WriteHeader(http.StatusOK)
	_, _ = fmt.Fprintf(w, "event: connected\ndata: {\"project_id\":%q}\n\n", proj.ID)
	flusher.Flush()

	ch, unsub := h.hub.Subscribe(proj.ID)
	defer unsub()

	ticker := time.NewTicker(20 * time.Second)
	defer ticker.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
			_, _ = fmt.Fprint(w, ": heartbeat\n\n")
			flusher.Flush()
		case ev, open := <-ch:
			if !open {
				return
			}
			b, _ := json.Marshal(ev)
			_, _ = fmt.Fprintf(w, "event: activity\ndata: %s\n\n", string(b))
			flusher.Flush()
		}
	}
}

func (h *Handler) inboxCheck(w http.ResponseWriter, r *http.Request) {
	check, err := h.svc.GetRoleInboxCheck(r.Context(), r.PathValue("projectId"), r.PathValue("roleId"))
	if err != nil {
		writeError(w, err)
		return
	}
	if r.URL.Query().Get("format") == "hook-text" {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		if check.UnreadCount == 0 {
			w.WriteHeader(http.StatusOK)
			return
		}
		var b strings.Builder
		fmt.Fprintf(&b, "[dub-namattara] @%s has %d unread mention(s) in %s:\n", check.RoleSlug, check.UnreadCount, check.ProjectSlug)
		for _, m := range check.Mentions {
			from := m.FromRoleSlug
			if from == "" {
				from = "system"
			}
			fmt.Fprintf(&b, "- from @%s (%s): %s\n", from, m.SourceType, m.Message)
		}
		fmt.Fprint(&b, "Call inbox_list and handle these mentions with inbox_update before finishing.")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(b.String()))
		return
	}
	writeJSON(w, http.StatusOK, check)
}

func (h *Handler) publishTmuxUpdated(projectID, summary string) {
	if h.hub == nil || projectID == "" {
		return
	}
	h.hub.Publish(domain.ActivityEvent{
		ID:         fmt.Sprintf("tmux-%d", time.Now().UnixNano()),
		ProjectID:  projectID,
		Action:     "tmux.updated",
		TargetType: "tmux",
		TargetID:   projectID,
		Summary:    summary,
		CreatedAt:  time.Now().UTC(),
	})
}

func (h *Handler) tmuxStatus(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	roles, err := h.svc.ListRoles(r.Context(), proj.ID)
	if err != nil {
		writeError(w, err)
		return
	}
	hasHistory, _ := h.svc.RoleSessionHistoryMap(r.Context(), proj.ID)
	st := h.tmux.Status(r.Context(), proj, roles, hasHistory)
	writeJSON(w, http.StatusOK, st)
}

func (h *Handler) tmuxStart(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Role   string `json:"role"`
		Resume *bool  `json:"resume"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	resume := true
	if body.Resume != nil {
		resume = *body.Resume
	}
	roles, err := h.svc.ListRoles(r.Context(), proj.ID)
	if err != nil {
		writeError(w, err)
		return
	}
	hasHistory, _ := h.svc.RoleSessionHistoryMap(r.Context(), proj.ID)
	opts := tmux.StartOptions{
		Resume:     resume,
		HasHistory: hasHistory,
		OnSessionIDAssigned: func(roleID, cliSessionID string) {
			saveCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			if err := h.svc.SetRoleLastSessionID(saveCtx, proj.ID, roleID, cliSessionID); err == nil {
				h.publishTmuxUpdated(proj.ID, fmt.Sprintf("saved session id for role %s", roleID))
			}
		},
	}

	if roleKey := strings.TrimSpace(body.Role); roleKey != "" {
		role, err := h.svc.GetRole(r.Context(), proj.ID, roleKey)
		if err != nil {
			writeError(w, err)
			return
		}
		stBefore := h.tmux.Status(r.Context(), proj, []domain.Role{role}, hasHistory)
		if !tmuxWindowRunning(stBefore, role.ID) {
			_, _ = h.svc.DetachSessionsByLabel(r.Context(), proj.ID, role.ID, "tmux-"+role.Slug)
		}
		action, err := h.tmux.StartRole(r.Context(), proj, role, opts)
		if err != nil {
			writeError(w, err)
			return
		}
		rolesAfter, _ := h.svc.ListRoles(r.Context(), proj.ID)
		if rolesAfter == nil {
			rolesAfter = roles
		}
		st := h.tmux.Status(r.Context(), proj, rolesAfter, hasHistory)
		res := tmux.StartResult{
			Started: make([]string, 0),
			Resumed: make([]string, 0),
			Skipped: make([]string, 0),
			Status:  st,
		}
		switch action {
		case "started":
			res.Started = append(res.Started, role.Slug)
		case "resumed":
			res.Resumed = append(res.Resumed, role.Slug)
		default:
			res.Skipped = append(res.Skipped, role.Slug)
		}
		h.publishTmuxUpdated(proj.ID, fmt.Sprintf("tmux %s @%s", action, role.Slug))
		writeJSON(w, http.StatusOK, res)
		return
	}

	stBefore := h.tmux.Status(r.Context(), proj, roles, hasHistory)
	for _, role := range roles {
		if tmux.IsLaunchableRole(role) && !tmuxWindowRunning(stBefore, role.ID) {
			_, _ = h.svc.DetachSessionsByLabel(r.Context(), proj.ID, role.ID, "tmux-"+role.Slug)
		}
	}
	res, err := h.tmux.StartAll(r.Context(), proj, roles, opts)
	if err != nil {
		writeError(w, err)
		return
	}
	if updatedRoles, rErr := h.svc.ListRoles(r.Context(), proj.ID); rErr == nil {
		res.Status = h.tmux.Status(r.Context(), proj, updatedRoles, hasHistory)
	}
	h.publishTmuxUpdated(proj.ID, "tmux start all")
	writeJSON(w, http.StatusOK, res)
}

func (h *Handler) tmuxStop(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Role  string `json:"role"`
		Force bool   `json:"force"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	roles, err := h.svc.ListRoles(r.Context(), proj.ID)
	if err != nil {
		writeError(w, err)
		return
	}
	hasHistory, _ := h.svc.RoleSessionHistoryMap(r.Context(), proj.ID)

	if roleKey := strings.TrimSpace(body.Role); roleKey != "" {
		role, err := h.svc.GetRole(r.Context(), proj.ID, roleKey)
		if err != nil {
			writeError(w, err)
			return
		}
		res, err := h.tmux.StopRole(r.Context(), proj, role, roles, hasHistory, body.Force)
		if err != nil {
			writeError(w, err)
			return
		}
		if len(res.Stopped) > 0 || body.Force {
			_, _ = h.svc.DetachSessionsByLabel(r.Context(), proj.ID, role.ID, "tmux-"+role.Slug)
		}
		h.publishTmuxUpdated(proj.ID, fmt.Sprintf("tmux stop @%s (force=%v)", role.Slug, body.Force))
		writeJSON(w, http.StatusOK, res)
		return
	}

	res, err := h.tmux.StopAll(r.Context(), proj, roles, hasHistory, body.Force)
	if err != nil {
		writeError(w, err)
		return
	}
	if body.Force {
		_, _ = h.svc.DetachSessionsByLabel(r.Context(), proj.ID, "", "")
	} else if len(res.Stopped) > 0 {
		bySlug := make(map[string]string, len(roles))
		for _, role := range roles {
			bySlug[role.Slug] = role.ID
		}
		for _, slug := range res.Stopped {
			if rID := bySlug[slug]; rID != "" {
				_, _ = h.svc.DetachSessionsByLabel(r.Context(), proj.ID, rID, "tmux-"+slug)
			}
		}
	}
	h.publishTmuxUpdated(proj.ID, fmt.Sprintf("tmux stop all (force=%v)", body.Force))
	writeJSON(w, http.StatusOK, res)
}

func (h *Handler) tmuxLogs(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	roleKey := strings.TrimSpace(r.URL.Query().Get("role"))
	if roleKey == "" {
		writeError(w, fmt.Errorf("%w: role query param is required", domain.ErrInvalidInput))
		return
	}
	role, err := h.svc.GetRole(r.Context(), proj.ID, roleKey)
	if err != nil {
		writeError(w, err)
		return
	}
	lines, _ := strconv.Atoi(r.URL.Query().Get("lines"))
	logs, err := h.tmux.CapturePane(r.Context(), proj, role, lines)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"role":         role.Slug,
		"session_name": tmux.SessionName(proj.Slug),
		"logs":         logs,
	})
}

func (h *Handler) tmuxSendKeys(w http.ResponseWriter, r *http.Request) {
	proj, err := h.svc.ResolveProject(r.Context(), r.PathValue("projectId"))
	if err != nil {
		writeError(w, err)
		return
	}
	var body struct {
		Role  string `json:"role"`
		Text  string `json:"text"`
		Key   string `json:"key"`
		Enter bool   `json:"enter"`
		Lines int    `json:"lines"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	roleKey := strings.TrimSpace(body.Role)
	if roleKey == "" {
		writeError(w, fmt.Errorf("%w: role is required", domain.ErrInvalidInput))
		return
	}
	role, err := h.svc.GetRole(r.Context(), proj.ID, roleKey)
	if err != nil {
		writeError(w, err)
		return
	}
	if err := h.tmux.SendKeys(r.Context(), proj, role, tmux.SendKeysOptions{
		Text:  body.Text,
		Key:   body.Key,
		Enter: body.Enter,
	}); err != nil {
		writeError(w, err)
		return
	}
	select {
	case <-time.After(150 * time.Millisecond):
	case <-r.Context().Done():
	}
	logs, _ := h.tmux.CapturePane(r.Context(), proj, role, body.Lines)
	label := body.Key
	if label == "" {
		if body.Text != "" {
			label = "text"
		} else {
			label = "Enter"
		}
	}
	h.publishTmuxUpdated(proj.ID, fmt.Sprintf("tmux send-keys @%s (%s)", role.Slug, label))
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":           true,
		"role":         role.Slug,
		"session_name": tmux.SessionName(proj.Slug),
		"logs":         logs,
	})
}

func (h *Handler) listTeamPresets(w http.ResponseWriter, r *http.Request) {
	presets, err := h.svc.ListTeamPresets(r.Context())
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"presets": presets})
}

func (h *Handler) saveTeamPreset(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name          string                  `json:"name"`
		Description   string                  `json:"description"`
		FromProjectID string                  `json:"from_project_id"`
		Roles         []domain.TeamPresetRole `json:"roles"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, fmt.Errorf("%w: %v", domain.ErrInvalidInput, err))
		return
	}
	preset, err := h.svc.SaveTeamPreset(r.Context(), service.SaveTeamPresetInput{
		Name:          body.Name,
		Description:   body.Description,
		FromProjectID: body.FromProjectID,
		Roles:         body.Roles,
	})
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"preset": preset})
}

func (h *Handler) deleteTeamPreset(w http.ResponseWriter, r *http.Request) {
	if err := h.svc.DeleteTeamPreset(r.Context(), r.PathValue("presetId")); err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) applyTeamPreset(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Overwrite bool `json:"overwrite"`
	}
	_ = decodeJSON(r, &body)
	res, err := h.svc.ApplyTeamPreset(r.Context(), r.PathValue("projectId"), r.PathValue("presetId"), body.Overwrite)
	if err != nil {
		writeError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, res)
}
