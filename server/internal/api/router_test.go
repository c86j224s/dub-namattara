package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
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
