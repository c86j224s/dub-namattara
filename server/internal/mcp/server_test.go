package mcpserver_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"dub-namattara/server/internal/events"
	mcpserver "dub-namattara/server/internal/mcp"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/store/sqlite"
)

type handlerRoundTripper struct {
	handler http.Handler
}

func (rt handlerRoundTripper) RoundTrip(req *http.Request) (*http.Response, error) {
	rec := httptest.NewRecorder()
	// Clone request for server handler so body & headers behave like net/http
	cloned := req.Clone(req.Context())
	if req.Body != nil {
		cloned.Body = req.Body
	}
	rt.handler.ServeHTTP(rec, cloned)
	resp := rec.Result()
	if resp.Body == nil {
		resp.Body = io.NopCloser(http.NoBody)
	}
	return resp, nil
}

func callToolJSON(t *testing.T, cs *mcp.ClientSession, name string, args map[string]any) map[string]any {
	t.Helper()
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{
		Name:      name,
		Arguments: args,
	})
	if err != nil {
		t.Fatalf("CallTool %s error: %v", name, err)
	}
	if res.IsError {
		t.Fatalf("CallTool %s returned tool error: %+v", name, res.Content)
	}
	if len(res.Content) == 0 {
		t.Fatalf("CallTool %s returned empty content", name)
	}
	tc, ok := res.Content[0].(*mcp.TextContent)
	if !ok {
		t.Fatalf("CallTool %s expected TextContent, got %T", name, res.Content[0])
	}
	var out map[string]any
	if err := json.Unmarshal([]byte(tc.Text), &out); err != nil {
		t.Fatalf("unmarshal %s output: %v (raw=%s)", name, err, tc.Text)
	}
	return out
}

func TestStreamableHTTPMultiAgentFlow(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	svc := service.New(db, events.NewHub())
	mcpSrv := mcpserver.New(svc)
	baseURL := "http://localhost:8787/mcp"
	httpClient := &http.Client{Transport: handlerRoundTripper{handler: mcpSrv}}

	connect := func(name, url string) *mcp.ClientSession {
		client := mcp.NewClient(&mcp.Implementation{Name: name, Version: "0.1.0"}, nil)
		cs, err := client.Connect(ctx, &mcp.StreamableClientTransport{
			Endpoint:             url,
			HTTPClient:           httpClient,
			DisableStandaloneSSE: true,
		}, nil)
		if err != nil {
			t.Fatalf("connect %s (%s): %v", name, url, err)
		}
		t.Cleanup(func() { _ = cs.Close() })
		return cs
	}

	// Two clients attached concurrently to 'backend', one to 'architect'
	codex := connect("codex", baseURL+"?project=alpha&role=backend&client=codex&label=codex-1")
	claude := connect("claude-code", baseURL+"?project=alpha&role=backend&client=claude-code&label=claude-2")
	agy := connect("antigravity", baseURL+"?project=alpha&role=architect&client=antigravity&label=agy-arch")

	// Verify all 23 tools are registered
	toolsRes, err := codex.ListTools(ctx, nil)
	if err != nil {
		t.Fatalf("ListTools: %v", err)
	}
	if len(toolsRes.Tools) != 23 {
		t.Fatalf("expected 23 MCP tools, got %d", len(toolsRes.Tools))
	}

	// Codex creates a DAG node & knowledge node (auto-attaches on first tool call)
	dagOut := callToolJSON(t, codex, "dag_node_upsert", map[string]any{
		"kind": "task", "title": "Implement MCP auth", "description": "Add token check",
	})
	nodeMap := dagOut["node"].(map[string]any)
	nodeID := nodeMap["id"].(string)

	_ = callToolJSON(t, claude, "knowledge_upsert", map[string]any{
		"scope": "project", "kind": "spec", "title": "Auth Spec", "content": "Bearer optional in dev",
	})

	// Antigravity (architect) posts on blackboard mentioning @backend
	_ = callToolJSON(t, agy, "blackboard_post", map[string]any{
		"title": "API Freeze", "content": "@backend please finalize " + nodeID, "pinned": true,
	})

	// Next tool call from codex should carry _inbox piggyback
	ovOut := callToolJSON(t, codex, "workspace_overview", map[string]any{})
	inboxMap, ok := ovOut["_inbox"].(map[string]any)
	if !ok {
		t.Fatalf("expected _inbox piggyback in codex response, got %+v", ovOut)
	}
	if int(inboxMap["unread_count"].(float64)) != 1 {
		t.Fatalf("expected unread_count=1, got %+v", inboxMap)
	}
	latest := inboxMap["latest"].([]any)
	mentionID := latest[0].(map[string]any)["id"].(string)

	// Resolve mention and confirm _inbox clears
	_ = callToolJSON(t, codex, "inbox_update", map[string]any{
		"mention_id": mentionID, "status": "resolved",
	})
	ovAfter := callToolJSON(t, codex, "workspace_overview", map[string]any{})
	if _, hasInbox := ovAfter["_inbox"]; hasInbox {
		t.Fatalf("expected _inbox to be omitted when unread_count=0, got %+v", ovAfter["_inbox"])
	}

	// Test dynamic role_detach & role_attach to another role
	detOut := callToolJSON(t, claude, "role_detach", map[string]any{})
	if detOut["detached"] != true {
		t.Fatalf("expected detached=true, got %+v", detOut)
	}
	attOut := callToolJSON(t, claude, "role_attach", map[string]any{
		"project": "alpha", "role": "qa", "client_type": "claude-code", "auto_create": true,
	})
	if attOut["attached"] != true {
		t.Fatalf("expected attached=true, got %+v", attOut)
	}
}

func TestSharedWorkspaceURLDynamicRoleAttach(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	svc := service.New(db, events.NewHub())
	mcpSrv := mcpserver.New(svc)
	sharedURL := "http://localhost:8787/mcp?project=shared-repo"
	httpClient := &http.Client{Transport: handlerRoundTripper{handler: mcpSrv}}

	connect := func(clientName string) *mcp.ClientSession {
		client := mcp.NewClient(&mcp.Implementation{Name: clientName, Version: "1.0.0"}, nil)
		cs, err := client.Connect(ctx, &mcp.StreamableClientTransport{
			Endpoint:             sharedURL,
			HTTPClient:           httpClient,
			DisableStandaloneSSE: true,
		}, nil)
		if err != nil {
			t.Fatalf("connect %s: %v", clientName, err)
		}
		t.Cleanup(func() { _ = cs.Close() })
		return cs
	}

	claude := connect("claude-code")
	codex := connect("codex")

	// Attach using only role + auto_create; project & client_type are inferred automatically
	claudeAttach := callToolJSON(t, claude, "role_attach", map[string]any{
		"role": "frontend", "auto_create": true,
	})
	claudeSess := claudeAttach["session"].(map[string]any)
	if claudeSess["client_type"] != "claude-code" || claudeSess["role_slug"] != "frontend" {
		t.Fatalf("unexpected claude session: %+v", claudeSess)
	}

	codexAttach := callToolJSON(t, codex, "role_attach", map[string]any{
		"role": "backend", "auto_create": true,
	})
	codexSess := codexAttach["session"].(map[string]any)
	if codexSess["client_type"] != "codex" || codexSess["role_slug"] != "backend" {
		t.Fatalf("unexpected codex session: %+v", codexSess)
	}

	// Verify both sessions live under the same 'shared-repo' project
	rolesOut := callToolJSON(t, claude, "role_list", map[string]any{})
	roles := rolesOut["roles"].([]any)
	if len(roles) < 3 {
		t.Fatalf("expected human + frontend + backend roles, got %d", len(roles))
	}
}

func TestMCPInboxWaitWakeup(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	svc := service.New(db, events.NewHub())
	mcpSrv := mcpserver.New(svc)
	httpClient := &http.Client{Transport: handlerRoundTripper{handler: mcpSrv}}

	connect := func(url, name string) *mcp.ClientSession {
		client := mcp.NewClient(&mcp.Implementation{Name: name, Version: "1.0.0"}, nil)
		cs, err := client.Connect(ctx, &mcp.StreamableClientTransport{
			Endpoint:             url,
			HTTPClient:           httpClient,
			DisableStandaloneSSE: true,
		}, nil)
		if err != nil {
			t.Fatalf("connect %s: %v", name, err)
		}
		t.Cleanup(func() { _ = cs.Close() })
		return cs
	}

	be := connect("http://localhost:8787/mcp?project=wait-mcp&role=backend", "codex")
	arch := connect("http://localhost:8787/mcp?project=wait-mcp&role=architect", "claude-code")

	// Initialize both bindings cleanly
	_ = callToolJSON(t, be, "workspace_overview", map[string]any{})
	_ = callToolJSON(t, arch, "workspace_overview", map[string]any{})

	// Architect sends mention shortly after backend calls inbox_wait
	go func() {
		time.Sleep(80 * time.Millisecond)
		_ = callToolJSON(t, arch, "mention_send", map[string]any{
			"target_role": "backend",
			"message":     "Wake up and check API schema",
		})
	}()

	waitOut := callToolJSON(t, be, "inbox_wait", map[string]any{"timeout_seconds": 5})
	if waitOut["woke"] != true {
		t.Fatalf("expected inbox_wait woke=true, got %+v", waitOut)
	}
	unread := waitOut["unread_mentions"].([]any)
	if len(unread) != 1 {
		t.Fatalf("expected 1 unread mention on wakeup, got %+v", unread)
	}
}
