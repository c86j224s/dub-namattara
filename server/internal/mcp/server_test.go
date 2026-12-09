package mcpserver_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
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

	// Distinct roles: 'backend', 'frontend', and 'architect'
	codex := connect("codex", baseURL+"?project=alpha&role=backend&client=codex&label=codex-1")
	claude := connect("claude-code", baseURL+"?project=alpha&role=frontend&client=claude-code&label=claude-2")
	agy := connect("antigravity", baseURL+"?project=alpha&role=architect&client=antigravity&label=agy-arch")

	// Verify all 25 tools are registered
	toolsRes, err := codex.ListTools(ctx, nil)
	if err != nil {
		t.Fatalf("ListTools: %v", err)
	}
	if len(toolsRes.Tools) != 25 {
		t.Fatalf("expected 25 MCP tools, got %d", len(toolsRes.Tools))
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

func TestMCPTokenOptimizedQueries(t *testing.T) {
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

	be := connect("http://localhost:8787/mcp?project=tok-proj&role=backend", "codex")
	arch := connect("http://localhost:8787/mcp?project=tok-proj&role=architect", "claude-code")

	longDesc := strings.Repeat("detailed requirement specification ", 10)
	longContent := strings.Repeat("architecture knowledge body ", 15)

	_ = callToolJSON(t, be, "dag_node_upsert", map[string]any{
		"kind": "task", "title": "Finished Task", "status": "done",
	})
	activeOut := callToolJSON(t, be, "dag_node_upsert", map[string]any{
		"kind": "task", "title": "Active Long Task", "description": longDesc,
	})
	activeID := activeOut["node"].(map[string]any)["id"].(string)
	_ = callToolJSON(t, be, "work_log_add", map[string]any{
		"dag_node_id": activeID, "kind": "progress", "content": "Initial draft complete",
	})

	// dag_query hides done by default and returns compact preview
	dq := callToolJSON(t, be, "dag_query", map[string]any{})
	dNodes := dq["nodes"].([]any)
	if len(dNodes) != 1 {
		t.Fatalf("expected 1 active node (done excluded), got %d", len(dNodes))
	}
	firstNode := dNodes[0].(map[string]any)
	if firstNode["truncated"] != true || firstNode["description_preview"] == nil || firstNode["description"] != nil {
		t.Fatalf("expected compact preview on dag_query, got %+v", firstNode)
	}

	// dag_node_get fetches full description + work logs
	dGet := callToolJSON(t, be, "dag_node_get", map[string]any{"node_id": activeID})
	fullNode := dGet["node"].(map[string]any)
	if fullNode["description"] == nil || len(dGet["work_logs"].([]any)) != 1 {
		t.Fatalf("expected full description & 1 work_log in dag_node_get, got %+v", dGet)
	}

	// Knowledge: superseded excluded + preview in search + full in knowledge_get
	kOld := callToolJSON(t, arch, "knowledge_upsert", map[string]any{
		"scope": "project", "kind": "spec", "title": "Auth v1", "content": longContent,
	})
	kOldID := kOld["knowledge_node"].(map[string]any)["id"].(string)
	kNew := callToolJSON(t, arch, "knowledge_upsert", map[string]any{
		"node_id": kOldID, "mode": "supersede", "scope": "project", "kind": "spec",
		"title": "Auth v2", "content": longContent,
	})
	kNewID := kNew["knowledge_node"].(map[string]any)["id"].(string)

	ks := callToolJSON(t, be, "knowledge_search", map[string]any{"query": "architecture"})
	kNodes := ks["nodes"].([]any)
	if len(kNodes) != 1 || kNodes[0].(map[string]any)["id"] != kNewID {
		t.Fatalf("expected only active Auth v2 in search, got %+v", kNodes)
	}
	if kNodes[0].(map[string]any)["truncated"] != true || kNodes[0].(map[string]any)["content"] != nil {
		t.Fatalf("expected compact preview in knowledge_search, got %+v", kNodes[0])
	}

	kGet := callToolJSON(t, be, "knowledge_get", map[string]any{"node_id": kNewID})
	if kGet["knowledge_node"].(map[string]any)["content"] == nil {
		t.Fatalf("expected full content in knowledge_get, got %+v", kGet)
	}

	// Compact _inbox preview check
	_ = callToolJSON(t, arch, "mention_send", map[string]any{
		"target_role": "backend",
		"message":     strings.Repeat("Please review long specification text ", 6),
	})
	ov := callToolJSON(t, be, "workspace_overview", map[string]any{})
	inbox := ov["_inbox"].(map[string]any)
	latest := inbox["latest"].([]any)[0].(map[string]any)
	if latest["preview"] == nil || latest["message"] != nil {
		t.Fatalf("expected compact preview in _inbox piggyback, got %+v", latest)
	}
}

func TestMCPRequiresRoleAttachAfterReconnect(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	svc := service.New(db, events.NewHub())
	if _, _, err := svc.CreateProject(ctx, service.CreateProjectInput{
		Slug: "reconn-proj",
		Name: "Reconnect Project",
	}); err != nil {
		t.Fatalf("CreateProject: %v", err)
	}

	mcpSrv := mcpserver.New(svc)
	httpClient := &http.Client{Transport: handlerRoundTripper{handler: mcpSrv}}

	client := mcp.NewClient(&mcp.Implementation{Name: "codex", Version: "1.0.0"}, nil)
	cs, err := client.Connect(ctx, &mcp.StreamableClientTransport{
		Endpoint:             "http://localhost:8787/mcp?project=reconn-proj",
		HTTPClient:           httpClient,
		DisableStandaloneSSE: true,
	}, nil)
	if err != nil {
		t.Fatalf("connect: %v", err)
	}
	t.Cleanup(func() { _ = cs.Close() })

	// Read-only discovery succeeds with _warning prompting role_attach
	rolesOut := callToolJSON(t, cs, "role_list", map[string]any{})
	warn, _ := rolesOut["_warning"].(string)
	if !strings.Contains(warn, "role_attach") {
		t.Fatalf("expected _warning mentioning role_attach, got %+v", rolesOut)
	}

	// Mutating / inbox tools must fail loudly with actionable role_attach guidance
	assertRequiresAttach := func(tool string, args map[string]any) {
		t.Helper()
		res, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: tool, Arguments: args})
		var msg string
		if err != nil {
			msg = err.Error()
		} else if res != nil && res.IsError && len(res.Content) > 0 {
			if tc, ok := res.Content[0].(*mcp.TextContent); ok {
				msg = tc.Text
			}
		} else {
			t.Fatalf("expected error calling %s without role_attach, got %+v", tool, res)
		}
		if !strings.Contains(msg, "role_attach") || !strings.Contains(msg, "not attached") {
			t.Fatalf("expected error for %s to mention role_attach and 'not attached', got %q", tool, msg)
		}
	}

	assertRequiresAttach("inbox_wait", map[string]any{"timeout_seconds": 1})
	assertRequiresAttach("inbox_list", map[string]any{})
	assertRequiresAttach("mention_send", map[string]any{"target_role": "human", "message": "hi"})
	assertRequiresAttach("dag_node_upsert", map[string]any{"kind": "task", "title": "Unattached task"})

	// After calling role_attach, _actor appears without _warning and protected tools succeed
	_ = callToolJSON(t, cs, "role_attach", map[string]any{
		"role":             "backend",
		"model":            "test-model",
		"reasoning_effort": "high",
		"auto_create":       true,
	})

	rolesAfter := callToolJSON(t, cs, "role_list", map[string]any{})
	if _, hasWarn := rolesAfter["_warning"]; hasWarn {
		t.Fatalf("expected no _warning after role_attach, got %+v", rolesAfter)
	}
	actorMap, ok := rolesAfter["_actor"].(map[string]any)
	if !ok || actorMap["role"] != "backend" {
		t.Fatalf("expected _actor role=backend after role_attach, got %+v", rolesAfter)
	}

	_ = callToolJSON(t, cs, "dag_node_upsert", map[string]any{"kind": "task", "title": "Attached task"})
	_ = callToolJSON(t, cs, "inbox_list", map[string]any{})
}

func TestMCPChiefProxyAndAutopilot(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	svc := service.New(db, events.NewHub())
	proj, humanRole, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "auto-mcp", Name: "Auto MCP"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	if _, err := svc.SetProjectAutopilot(ctx, proj.ID, true, humanRole.ID, ""); err != nil {
		t.Fatalf("SetProjectAutopilot: %v", err)
	}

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

	chief := connect("http://localhost:8787/mcp?project=auto-mcp&role=chief", "claude-code")
	be := connect("http://localhost:8787/mcp?project=auto-mcp&role=backend", "codex")

	_ = callToolJSON(t, chief, "workspace_overview", map[string]any{})
	_ = callToolJSON(t, be, "workspace_overview", map[string]any{})

	go func() {
		time.Sleep(80 * time.Millisecond)
		_ = callToolJSON(t, be, "mention_send", map[string]any{
			"target_role": "human",
			"message":     "Need decision on cache TTL",
		})
	}()

	waitOut := callToolJSON(t, chief, "inbox_wait", map[string]any{"timeout_seconds": 5})
	if waitOut["woke"] != true || waitOut["autopilot"] != true {
		t.Fatalf("expected woke=true and autopilot=true, got %+v", waitOut)
	}
	hUnread, ok := waitOut["human_unread_mentions"].([]any)
	if !ok || len(hUnread) != 1 {
		t.Fatalf("expected 1 human_unread_mentions entry, got %+v", waitOut)
	}

	bulkOut := callToolJSON(t, chief, "inbox_update", map[string]any{
		"all_unread_for_role": "human",
		"status":              "resolved",
	})
	if int(bulkOut["updated"].(float64)) != 1 {
		t.Fatalf("expected updated=1 from bulk inbox_update, got %+v", bulkOut)
	}
}

func TestMCPSingleActiveSessionPerRoleRejectsDuplicate(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	svc := service.New(db, events.NewHub())
	mcpSrv := mcpserver.New(svc)
	httpClient := &http.Client{Transport: handlerRoundTripper{handler: mcpSrv}}

	connect := func(url, clientName string) *mcp.ClientSession {
		client := mcp.NewClient(&mcp.Implementation{Name: clientName, Version: "1.0.0"}, nil)
		cs, err := client.Connect(ctx, &mcp.StreamableClientTransport{
			Endpoint:             url,
			HTTPClient:           httpClient,
			DisableStandaloneSSE: true,
		}, nil)
		if err != nil {
			t.Fatalf("connect %s: %v", clientName, err)
		}
		t.Cleanup(func() { _ = cs.Close() })
		return cs
	}

	assertOccupiedError := func(cs *mcp.ClientSession, tool string, args map[string]any) {
		t.Helper()
		res, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: tool, Arguments: args})
		var msg string
		if err != nil {
			msg = err.Error()
		} else if res != nil && res.IsError && len(res.Content) > 0 {
			if tc, ok := res.Content[0].(*mcp.TextContent); ok {
				msg = tc.Text
			}
		} else {
			t.Fatalf("expected occupied error for %s, got %+v", tool, res)
		}
		if !strings.Contains(msg, "already occupied") {
			t.Fatalf("expected 'already occupied' in error for %s, got %q", tool, msg)
		}
	}

	agent1 := connect("http://localhost:8787/mcp?project=alpha&role=backend", "codex")
	_ = callToolJSON(t, agent1, "workspace_overview", map[string]any{})

	// Stray agent configured with the same URL role hints must be blocked immediately
	agent2 := connect("http://localhost:8787/mcp?project=alpha&role=backend", "stray-claude")
	assertOccupiedError(agent2, "workspace_overview", map[string]any{})

	// Shared-URL agent attached to @frontend fails to hijack @backend and retains @frontend
	agent3 := connect("http://localhost:8787/mcp?project=alpha", "claude-code")
	_ = callToolJSON(t, agent3, "role_attach", map[string]any{"role": "frontend", "auto_create": true})
	assertOccupiedError(agent3, "role_attach", map[string]any{"role": "backend"})

	ov := callToolJSON(t, agent3, "workspace_overview", map[string]any{})
	actor, ok := ov["_actor"].(map[string]any)
	if !ok || actor["role"] != "frontend" {
		t.Fatalf("expected agent3 to retain @frontend session after failed switch, got %+v", ov)
	}

	// Once agent1 detaches, agent3 can take @backend
	_ = callToolJSON(t, agent1, "role_detach", map[string]any{})
	att := callToolJSON(t, agent3, "role_attach", map[string]any{"role": "backend"})
	if att["attached"] != true {
		t.Fatalf("expected agent3 to attach to @backend after agent1 detach, got %+v", att)
	}
}
