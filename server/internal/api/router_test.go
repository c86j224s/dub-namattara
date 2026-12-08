package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"dub-namattara/server/internal/api"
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
