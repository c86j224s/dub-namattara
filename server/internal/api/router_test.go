package api_test

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"dub-namattara/server/internal/api"
	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/events"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/store/sqlite"
)

func TestRESTEndpoints(t *testing.T) {
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	hub := events.NewHub()
	svc := service.New(db, hub)
	router := api.NewRouter(svc, hub)

	doReq := func(method, path string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	if rec := doReq(http.MethodGet, "/api/v1/health", nil); rec.Code != http.StatusOK {
		t.Fatalf("health expected 200, got %d", rec.Code)
	}

	rec := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "demo", "name": "Demo"})
	if rec.Code != http.StatusCreated {
		t.Fatalf("create project expected 201, got %d (%s)", rec.Code, rec.Body.String())
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/demo/roles", map[string]any{
		"slug": "backend", "name": "Backend",
	}); rec.Code != http.StatusOK {
		t.Fatalf("create role expected 200, got %d (%s)", rec.Code, rec.Body.String())
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/demo/dag/nodes", map[string]any{
		"kind": "goal", "title": "Launch MVP", "owner_role": "backend",
	}); rec.Code != http.StatusOK {
		t.Fatalf("create dag node expected 200, got %d (%s)", rec.Code, rec.Body.String())
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/demo/knowledge/nodes", map[string]any{
		"scope": "project", "kind": "decision", "title": "Use Go", "content": "Go + SQLite FTS5",
	}); rec.Code != http.StatusOK {
		t.Fatalf("create knowledge node expected 200, got %d (%s)", rec.Code, rec.Body.String())
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/demo/blackboard", map[string]any{
		"title": "Hello", "content": "Notify @backend", "pinned": true,
	}); rec.Code != http.StatusCreated {
		t.Fatalf("create blackboard expected 201, got %d (%s)", rec.Code, rec.Body.String())
	}

	if rec := doReq(http.MethodGet, "/api/v1/projects/demo/mentions?role_id=backend", nil); rec.Code != http.StatusOK {
		t.Fatalf("list mentions expected 200, got %d", rec.Code)
	} else if !bytes.Contains(rec.Body.Bytes(), []byte("Notify @backend")) {
		t.Fatalf("expected mention in response, got %s", rec.Body.String())
	}

	if rec := doReq(http.MethodGet, "/api/v1/projects/demo/roles/backend/inbox-check", nil); rec.Code != http.StatusOK {
		t.Fatalf("inbox-check json expected 200, got %d", rec.Code)
	} else if !bytes.Contains(rec.Body.Bytes(), []byte(`"unread_count":1`)) {
		t.Fatalf("expected unread_count:1 in inbox-check, got %s", rec.Body.String())
	}

	if rec := doReq(http.MethodGet, "/api/v1/projects/demo/roles/backend/inbox-check?format=hook-text", nil); rec.Code != http.StatusOK {
		t.Fatalf("inbox-check hook-text expected 200, got %d", rec.Code)
	} else if !bytes.Contains(rec.Body.Bytes(), []byte("1 unread mention(s)")) {
		t.Fatalf("expected hook-text message, got %s", rec.Body.String())
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/demo/mentions", map[string]any{
		"target_roles": []string{"backend", "human", "backend"},
		"message":      "Multi-target ping",
		"actor_role":   "human",
	}); rec.Code != http.StatusCreated {
		t.Fatalf("multi-target mention expected 201, got %d (%s)", rec.Code, rec.Body.String())
	} else if !bytes.Contains(rec.Body.Bytes(), []byte(`"targets":["backend","human"]`)) {
		t.Fatalf("expected deduplicated targets, got %s", rec.Body.String())
	}

	if rec := doReq(http.MethodPatch, "/api/v1/projects/demo", map[string]any{
		"autopilot": true,
	}); rec.Code != http.StatusOK {
		t.Fatalf("patch autopilot expected 200, got %d (%s)", rec.Code, rec.Body.String())
	} else if !bytes.Contains(rec.Body.Bytes(), []byte(`"autopilot":true`)) {
		t.Fatalf("expected autopilot:true in response, got %s", rec.Body.String())
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/demo/mentions/bulk", map[string]any{
		"target_role": "human",
		"all_unread":  true,
		"status":      "resolved",
	}); rec.Code != http.StatusOK {
		t.Fatalf("bulk mentions expected 200, got %d (%s)", rec.Code, rec.Body.String())
	} else if !bytes.Contains(rec.Body.Bytes(), []byte(`"updated":1`)) {
		t.Fatalf("expected updated:1 in bulk response, got %s", rec.Body.String())
	}
}

func TestFilesystemBrowseAndProjectRootPath(t *testing.T) {
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	hub := events.NewHub()
	svc := service.New(db, hub)
	router := api.NewRouter(svc, hub)

	doReq := func(method, path string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	tmp := t.TempDir()
	if err := os.Mkdir(filepath.Join(tmp, "alpha"), 0o755); err != nil {
		t.Fatalf("mkdir alpha: %v", err)
	}
	if err := os.Mkdir(filepath.Join(tmp, ".hidden-dir"), 0o755); err != nil {
		t.Fatalf("mkdir .hidden-dir: %v", err)
	}
	readmePath := filepath.Join(tmp, "readme.md")
	if err := os.WriteFile(readmePath, []byte("hello"), 0o644); err != nil {
		t.Fatalf("write readme.md: %v", err)
	}
	if err := os.WriteFile(filepath.Join(tmp, ".env"), []byte("KEY=1"), 0o644); err != nil {
		t.Fatalf("write .env: %v", err)
	}

	// 1. Default browse hides dotfiles and sorts dirs first
	rec := doReq(http.MethodGet, "/api/v1/fs/browse?path="+tmp, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("browse expected 200, got %d (%s)", rec.Code, rec.Body.String())
	}
	var out struct {
		CurrentPath string `json:"current_path"`
		Entries     []struct {
			Name  string `json:"name"`
			Path  string `json:"path"`
			IsDir bool   `json:"is_dir"`
		} `json:"entries"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatalf("unmarshal browse: %v", err)
	}
	if len(out.Entries) != 2 || out.Entries[0].Name != "alpha" || !out.Entries[0].IsDir || out.Entries[1].Name != "readme.md" || out.Entries[1].IsDir {
		t.Fatalf("unexpected default browse entries: %+v", out.Entries)
	}

	// 2. show_hidden=true reveals hidden dir and file, sorted dirs-first
	recHidden := doReq(http.MethodGet, "/api/v1/fs/browse?path="+tmp+"&show_hidden=true", nil)
	if recHidden.Code != http.StatusOK {
		t.Fatalf("browse hidden expected 200, got %d (%s)", recHidden.Code, recHidden.Body.String())
	}
	out.Entries = nil
	if err := json.Unmarshal(recHidden.Body.Bytes(), &out); err != nil {
		t.Fatalf("unmarshal hidden browse: %v", err)
	}
	if len(out.Entries) != 4 || !out.Entries[0].IsDir || !out.Entries[1].IsDir {
		t.Fatalf("expected 4 entries (2 dirs first) with show_hidden=true, got %+v", out.Entries)
	}

	// 3. Non-existent path -> 404, file path -> 400
	if rec404 := doReq(http.MethodGet, "/api/v1/fs/browse?path="+filepath.Join(tmp, "missing-dir"), nil); rec404.Code != http.StatusNotFound {
		t.Fatalf("missing path expected 404, got %d", rec404.Code)
	}
	if rec400 := doReq(http.MethodGet, "/api/v1/fs/browse?path="+readmePath, nil); rec400.Code != http.StatusBadRequest {
		t.Fatalf("file path expected 400, got %d", rec400.Code)
	}

	// 4. PATCH /api/v1/projects/demo sets root_path and persists in listProjects
	if recCreate := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "demo", "name": "Demo"}); recCreate.Code != http.StatusCreated {
		t.Fatalf("create project: %d (%s)", recCreate.Code, recCreate.Body.String())
	}
	recPatch := doReq(http.MethodPatch, "/api/v1/projects/demo", map[string]any{"root_path": tmp})
	if recPatch.Code != http.StatusOK {
		t.Fatalf("patch root_path expected 200, got %d (%s)", recPatch.Code, recPatch.Body.String())
	}
	if !bytes.Contains(recPatch.Body.Bytes(), []byte(filepath.Clean(tmp))) {
		t.Fatalf("expected cleaned tmp root_path in patch response, got %s", recPatch.Body.String())
	}

	recList := doReq(http.MethodGet, "/api/v1/projects", nil)
	if recList.Code != http.StatusOK || !bytes.Contains(recList.Body.Bytes(), []byte(filepath.Clean(tmp))) {
		t.Fatalf("expected persisted root_path in GET /projects, got %d (%s)", recList.Code, recList.Body.String())
	}
}

func TestRoleLauncherPersistenceAndTmuxStatusExcludesHumanAndChief(t *testing.T) {
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	hub := events.NewHub()
	svc := service.New(db, hub)
	router := api.NewRouter(svc, hub)

	doReq := func(method, path string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "fleet", "name": "Fleet"}); rec.Code != http.StatusCreated {
		t.Fatalf("create project: %d (%s)", rec.Code, rec.Body.String())
	}
	if rec := doReq(http.MethodPost, "/api/v1/projects/fleet/roles", map[string]any{
		"slug": "qa",
		"name": "QA",
		"launcher": map[string]any{
			"agent":           "antigravity",
			"model":           "gemini-3-pro",
			"effort":          "high",
			"permission_mode": "unattended",
			"last_session_id": "conv-abc-123",
		},
	}); rec.Code != http.StatusOK {
		t.Fatalf("upsert qa role: %d (%s)", rec.Code, rec.Body.String())
	} else if !bytes.Contains(rec.Body.Bytes(), []byte(`"antigravity"`)) || !bytes.Contains(rec.Body.Bytes(), []byte(`"conv-abc-123"`)) {
		t.Fatalf("expected persisted launcher in response, got %s", rec.Body.String())
	}

	recTmux := doReq(http.MethodGet, "/api/v1/projects/fleet/tmux", nil)
	if recTmux.Code != http.StatusOK {
		t.Fatalf("GET tmux status expected 200, got %d (%s)", recTmux.Code, recTmux.Body.String())
	}
	var st struct {
		SessionName string `json:"session_name"`
		Windows     []struct {
			RoleSlug string `json:"role_slug"`
			Agent    string `json:"agent"`
			CanResume bool  `json:"can_resume"`
		} `json:"windows"`
	}
	if err := json.Unmarshal(recTmux.Body.Bytes(), &st); err != nil {
		t.Fatalf("unmarshal tmux status: %v", err)
	}
	if st.SessionName != "dub-fleet" {
		t.Fatalf("expected session_name dub-fleet, got %q", st.SessionName)
	}
	if len(st.Windows) != 1 || st.Windows[0].RoleSlug != "qa" || st.Windows[0].Agent != "antigravity" || !st.Windows[0].CanResume {
		t.Fatalf("expected only qa window with antigravity & can_resume=true (excluding human & chief), got %+v", st.Windows)
	}
}

func TestProjectConnectionSummaryAndDetachAll(t *testing.T) {
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	hub := events.NewHub()
	svc := service.New(db, hub)
	router := api.NewRouter(svc, hub)
	ctx := t.Context()

	doReq := func(method, path string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "alpha", "name": "Alpha"}); rec.Code != http.StatusCreated {
		t.Fatalf("create alpha: %d (%s)", rec.Code, rec.Body.String())
	}
	if rec := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "beta", "name": "Beta"}); rec.Code != http.StatusCreated {
		t.Fatalf("create beta: %d (%s)", rec.Code, rec.Body.String())
	}
	if rec := doReq(http.MethodPost, "/api/v1/projects/alpha/roles", map[string]any{"slug": "backend", "name": "Backend"}); rec.Code != http.StatusOK {
		t.Fatalf("create alpha/backend: %d", rec.Code)
	}
	if rec := doReq(http.MethodPost, "/api/v1/projects/alpha/roles", map[string]any{"slug": "frontend", "name": "Frontend"}); rec.Code != http.StatusOK {
		t.Fatalf("create alpha/frontend: %d", rec.Code)
	}
	if rec := doReq(http.MethodPost, "/api/v1/projects/beta/roles", map[string]any{"slug": "qa", "name": "QA"}); rec.Code != http.StatusOK {
		t.Fatalf("create beta/qa: %d", rec.Code)
	}

	if _, _, _, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: "alpha", Role: "backend", ClientType: "claude-code", ClientLabel: "claude-1",
	}); err != nil {
		t.Fatalf("attach alpha/backend #1: %v", err)
	}
	if _, _, _, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: "alpha", Role: "backend", ClientType: "claude-code", ClientLabel: "claude-2",
	}); !errors.Is(err, domain.ErrRoleOccupied) {
		t.Fatalf("expected ErrRoleOccupied for duplicate alpha/backend attach, got %v", err)
	}
	if _, _, _, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: "alpha", Role: "frontend", ClientType: "codex", ClientLabel: "codex-1",
	}); err != nil {
		t.Fatalf("attach alpha/frontend: %v", err)
	}
	if _, _, _, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: "beta", Role: "qa", ClientType: "antigravity", ClientLabel: "agy-1",
	}); err != nil {
		t.Fatalf("attach beta/qa: %v", err)
	}

	if rec := doReq(http.MethodPost, "/api/v1/projects/alpha/mentions", map[string]any{
		"target_roles": []string{"human"},
		"message":      "Need review",
		"actor_role":   "chief",
	}); rec.Code != http.StatusCreated {
		t.Fatalf("create human mention: %d (%s)", rec.Code, rec.Body.String())
	}

	type projectDTO struct {
		Slug               string   `json:"slug"`
		ActiveRoles        int      `json:"active_roles"`
		ActiveSessions     int      `json:"active_sessions"`
		ConnectedRoleSlugs []string `json:"connected_role_slugs"`
		HumanUnread        int      `json:"human_unread"`
	}
	fetchProjects := func() map[string]projectDTO {
		rec := doReq(http.MethodGet, "/api/v1/projects", nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("list projects expected 200, got %d (%s)", rec.Code, rec.Body.String())
		}
		var out struct {
			Projects []projectDTO `json:"projects"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("unmarshal projects: %v", err)
		}
		m := make(map[string]projectDTO, len(out.Projects))
		for _, p := range out.Projects {
			m[p.Slug] = p
		}
		return m
	}

	bySlug := fetchProjects()
	alpha := bySlug["alpha"]
	if alpha.ActiveRoles != 2 || alpha.ActiveSessions != 2 || alpha.HumanUnread != 1 ||
		len(alpha.ConnectedRoleSlugs) != 2 || alpha.ConnectedRoleSlugs[0] != "backend" || alpha.ConnectedRoleSlugs[1] != "frontend" {
		t.Fatalf("unexpected alpha summary: %+v", alpha)
	}
	beta := bySlug["beta"]
	if beta.ActiveRoles != 1 || beta.ActiveSessions != 1 || beta.HumanUnread != 0 ||
		len(beta.ConnectedRoleSlugs) != 1 || beta.ConnectedRoleSlugs[0] != "qa" {
		t.Fatalf("unexpected beta summary: %+v", beta)
	}

	// Bodyless POST to detach-all for alpha
	req := httptest.NewRequest(http.MethodPost, "/api/v1/projects/alpha/sessions/detach-all", nil)
	recDetach := httptest.NewRecorder()
	router.ServeHTTP(recDetach, req)
	if recDetach.Code != http.StatusOK {
		t.Fatalf("detach-all expected 200, got %d (%s)", recDetach.Code, recDetach.Body.String())
	}
	var detachRes struct {
		Detached    int  `json:"detached"`
		TmuxStopped bool `json:"tmux_stopped"`
	}
	if err := json.Unmarshal(recDetach.Body.Bytes(), &detachRes); err != nil {
		t.Fatalf("unmarshal detach-all: %v", err)
	}
	if detachRes.Detached != 2 || detachRes.TmuxStopped {
		t.Fatalf("expected detached=2 tmux_stopped=false, got %+v", detachRes)
	}

	after := fetchProjects()
	if after["alpha"].ActiveRoles != 0 || after["alpha"].ActiveSessions != 0 || len(after["alpha"].ConnectedRoleSlugs) != 0 {
		t.Fatalf("expected alpha detached, got %+v", after["alpha"])
	}
	if after["beta"].ActiveRoles != 1 || after["beta"].ActiveSessions != 1 {
		t.Fatalf("expected beta unaffected, got %+v", after["beta"])
	}
}

func TestTeamPresetsAndTmuxSendKeysAPI(t *testing.T) {
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	hub := events.NewHub()
	svc := service.New(db, hub)
	router := api.NewRouter(svc, hub)

	doReq := func(method, path string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	// Create source project & role
	if rec := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "src-api", "name": "Src API"}); rec.Code != http.StatusCreated {
		t.Fatalf("create src project: %d %s", rec.Code, rec.Body.String())
	}
	if rec := doReq(http.MethodPost, "/api/v1/projects/src-api/roles", map[string]any{
		"slug":     "backend",
		"name":     "API Dev",
		"launcher": map[string]any{"agent": "codex", "effort": "high", "last_session_id": "strip-me"},
	}); rec.Code != http.StatusOK {
		t.Fatalf("create role: %d %s", rec.Code, rec.Body.String())
	}

	// List built-in presets
	recList := doReq(http.MethodGet, "/api/v1/team-presets", nil)
	if recList.Code != http.StatusOK {
		t.Fatalf("list presets expected 200, got %d (%s)", recList.Code, recList.Body.String())
	}
	var listOut struct {
		Presets []domain.TeamPreset `json:"presets"`
	}
	if err := json.Unmarshal(recList.Body.Bytes(), &listOut); err != nil {
		t.Fatalf("unmarshal presets: %v", err)
	}
	if len(listOut.Presets) < 3 {
		t.Fatalf("expected >=3 built-in presets, got %d", len(listOut.Presets))
	}

	// Save custom preset from project
	recSave := doReq(http.MethodPost, "/api/v1/team-presets", map[string]any{
		"name":            "Custom Squad",
		"description":     "Saved from src-api",
		"from_project_id": "src-api",
	})
	if recSave.Code != http.StatusCreated {
		t.Fatalf("save preset expected 201, got %d (%s)", recSave.Code, recSave.Body.String())
	}
	var saveOut struct {
		Preset domain.TeamPreset `json:"preset"`
	}
	if err := json.Unmarshal(recSave.Body.Bytes(), &saveOut); err != nil {
		t.Fatalf("unmarshal saved preset: %v", err)
	}

	// Apply custom preset to new project
	if rec := doReq(http.MethodPost, "/api/v1/projects", map[string]any{"slug": "dst-api", "name": "Dst API"}); rec.Code != http.StatusCreated {
		t.Fatalf("create dst project: %d %s", rec.Code, rec.Body.String())
	}
	recApply := doReq(http.MethodPost, "/api/v1/projects/dst-api/team-presets/"+saveOut.Preset.ID+"/apply", map[string]any{
		"overwrite": false,
	})
	if recApply.Code != http.StatusOK {
		t.Fatalf("apply preset expected 200, got %d (%s)", recApply.Code, recApply.Body.String())
	}
	var applyOut domain.ApplyTeamPresetResult
	if err := json.Unmarshal(recApply.Body.Bytes(), &applyOut); err != nil {
		t.Fatalf("unmarshal apply result: %v", err)
	}
	if len(applyOut.Created) != 1 || applyOut.Created[0] != "backend" {
		t.Fatalf("unexpected apply result: %+v", applyOut)
	}

	// Delete custom preset
	if recDel := doReq(http.MethodDelete, "/api/v1/team-presets/"+saveOut.Preset.ID, nil); recDel.Code != http.StatusOK {
		t.Fatalf("delete preset expected 200, got %d (%s)", recDel.Code, recDel.Body.String())
	}

	// tmux/send-keys rejects missing role parameter cleanly
	if recBad := doReq(http.MethodPost, "/api/v1/projects/dst-api/tmux/send-keys", map[string]any{"key": "Enter"}); recBad.Code != http.StatusBadRequest {
		t.Fatalf("send-keys missing role expected 400, got %d (%s)", recBad.Code, recBad.Body.String())
	}
}
