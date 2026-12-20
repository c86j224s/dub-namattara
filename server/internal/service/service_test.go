package service_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/events"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/store/sqlite"
)

func newTestService(t *testing.T) (*service.Service, *events.Hub) {
	t.Helper()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	hub := events.NewHub()
	return service.New(db, hub), hub
}

func TestProjectRolesSingleSessionPolicy(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, human, err := svc.CreateProject(ctx, service.CreateProjectInput{
		Slug:        "my-app",
		Name:        "My App",
		Description: "Multi-agent project",
	})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	if human.Slug != "human" || !human.IsHuman {
		t.Fatalf("expected auto human role, got %+v", human)
	}

	backend, err := svc.UpsertRole(ctx, service.UpsertRoleInput{
		ProjectID:   proj.ID,
		Slug:        "backend",
		Name:        "Backend Engineer",
		Description: "Owns Go API & SQLite",
		Scope:       domain.RoleScope{Paths: []string{"server/"}, Tags: []string{"go", "sqlite"}},
	})
	if err != nil {
		t.Fatalf("UpsertRole: %v", err)
	}

	// Single active session per role: first attach succeeds
	_, _, sess1, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project:      "my-app",
		Role:         "backend",
		MCPSessionID: "mcp-1",
		ClientType:   "codex",
		ClientLabel:  "codex-1",
	})
	if err != nil {
		t.Fatalf("AttachSession 1: %v", err)
	}

	// Second distinct client trying to attach to the same occupied role must fail with ErrRoleOccupied
	_, _, _, err = svc.AttachSession(ctx, service.AttachSessionInput{
		Project:      "my-app",
		Role:         "backend",
		MCPSessionID: "mcp-2",
		ClientType:   "claude-code",
		ClientLabel:  "claude-2",
		SourceInfo:   "client=claude-code@2.1",
	})
	if !errors.Is(err, domain.ErrRoleOccupied) {
		t.Fatalf("expected ErrRoleOccupied when attaching second active session, got %v", err)
	}

	// Verify activity timeline logged the rejected attach with caller identity
	acts, err := svc.ListActivity(ctx, proj.ID, false, 20)
	if err != nil {
		t.Fatalf("ListActivity: %v", err)
	}
	foundRejected := false
	for _, a := range acts {
		if a.Action == "session.attach_rejected" {
			foundRejected = true
			if a.Summary == "" || !containsSubstring(a.Summary, "claude-2") || !containsSubstring(a.Summary, "codex-1") {
				t.Fatalf("unexpected attach_rejected summary: %q", a.Summary)
			}
		}
	}
	if !foundRejected {
		t.Fatalf("expected session.attach_rejected activity event, got %+v", acts)
	}

	// Idempotent self-reattach with same MCPSessionID succeeds cleanly with 1 active session
	_, _, sess1Reattached, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project:      "my-app",
		Role:         "backend",
		MCPSessionID: "mcp-1",
		ClientType:   "codex",
		ClientLabel:  "codex-1",
	})
	if err != nil {
		t.Fatalf("same-MCP reattach failed: %v", err)
	}
	if sess1Reattached.ID == sess1.ID {
		t.Fatalf("expected new session ID on same-MCP reattach")
	}

	roles, err := svc.ListRoles(ctx, proj.ID)
	if err != nil {
		t.Fatalf("ListRoles: %v", err)
	}
	var foundBackend *domain.Role
	for i := range roles {
		if roles[i].ID == backend.ID {
			foundBackend = &roles[i]
		}
	}
	if foundBackend == nil || len(foundBackend.Sessions) != 1 {
		t.Fatalf("expected exactly 1 active session on backend role, got %+v", foundBackend)
	}

	if _, err := svc.DetachSession(ctx, sess1Reattached.ID); err != nil {
		t.Fatalf("DetachSession: %v", err)
	}
	if _, err := svc.CheckSessionActive(ctx, sess1Reattached.ID); !errors.Is(err, domain.ErrSessionDetached) {
		t.Fatalf("expected ErrSessionDetached, got %v", err)
	}

	// Now that backend is free, another client can attach
	_, _, sess2, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project:      "my-app",
		Role:         "backend",
		MCPSessionID: "mcp-2",
		ClientType:   "claude-code",
		ClientLabel:  "claude-2",
	})
	if err != nil {
		t.Fatalf("AttachSession 2 after detach: %v", err)
	}
	if n, err := svc.DetachAllActiveSessions(ctx); err != nil || n != 1 {
		t.Fatalf("expected DetachAllActiveSessions=1, got %d (err=%v)", n, err)
	}
	if _, err := svc.CheckSessionActive(ctx, sess2.ID); !errors.Is(err, domain.ErrSessionDetached) {
		t.Fatalf("expected sess2 detached after startup cleanup, got %v", err)
	}
}

func containsSubstring(haystack, needle string) bool {
	return len(needle) == 0 || (len(haystack) >= len(needle) && func() bool {
		for i := 0; i <= len(haystack)-len(needle); i++ {
			if haystack[i:i+len(needle)] == needle {
				return true
			}
		}
		return false
	}())
}

func TestDAGCycleAndReadyProgression(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "dag-proj", Name: "DAG Project"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "backend", Name: "Backend"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "qa", Name: "QA"})
	_, _, sessB, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "backend", ClientType: "codex"})

	nodeA, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Build API", OwnerRole: "backend", ActorSessionID: sessB.ID,
	})
	if err != nil {
		t.Fatalf("UpsertDAGNode A: %v", err)
	}
	nodeB, _ := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Write Tests", OwnerRole: "qa", ActorSessionID: sessB.ID,
	})
	nodeC, _ := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Deploy", OwnerRole: "backend", ActorSessionID: sessB.ID,
	})

	// B depends on A; C depends on B
	if _, err := svc.AddDAGEdge(ctx, proj.ID, nodeB.ID, nodeA.ID, domain.DAGRelDependsOn, "", sessB.ID); err != nil {
		t.Fatalf("AddDAGEdge B->A: %v", err)
	}
	if _, err := svc.AddDAGEdge(ctx, proj.ID, nodeC.ID, nodeB.ID, domain.DAGRelDependsOn, "", sessB.ID); err != nil {
		t.Fatalf("AddDAGEdge C->B: %v", err)
	}

	// Cycle: A depends on C must fail
	if _, err := svc.AddDAGEdge(ctx, proj.ID, nodeA.ID, nodeC.ID, domain.DAGRelDependsOn, "", sessB.ID); !errors.Is(err, domain.ErrCycleDetected) {
		t.Fatalf("expected ErrCycleDetected, got %v", err)
	}

	// B should be todo until A is done
	gotB, _ := svc.GetDAGNode(ctx, proj.ID, nodeB.ID)
	if gotB.Status != domain.DAGStatusTodo {
		t.Fatalf("expected B status todo, got %s", gotB.Status)
	}

	// Claim A in_progress, add WorkLog mentioning @qa, then mark A done -> B becomes ready
	if _, err := svc.ClaimDAGTask(ctx, proj.ID, nodeA.ID, domain.DAGStatusInProgress, true, "", sessB.ID); err != nil {
		t.Fatalf("ClaimDAGTask in_progress: %v", err)
	}
	if _, err := svc.AddWorkLog(ctx, service.AddWorkLogInput{
		ProjectID: proj.ID, DAGNodeID: nodeA.ID, Kind: domain.WorkLogHandoff,
		Content: "API ready, @qa please verify", Artifacts: []string{"server/api.go"}, ActorSessionID: sessB.ID,
	}); err != nil {
		t.Fatalf("AddWorkLog: %v", err)
	}
	if _, err := svc.ClaimDAGTask(ctx, proj.ID, nodeA.ID, domain.DAGStatusDone, false, "", sessB.ID); err != nil {
		t.Fatalf("ClaimDAGTask done: %v", err)
	}

	gotB, _ = svc.GetDAGNode(ctx, proj.ID, nodeB.ID)
	if gotB.Status != domain.DAGStatusReady {
		t.Fatalf("expected B status ready after A done, got %s", gotB.Status)
	}

	qaInbox, err := svc.ListMentions(ctx, proj.ID, "qa", "unread", 10)
	if err != nil || len(qaInbox) != 1 {
		t.Fatalf("expected 1 unread mention for qa, got %d (err=%v)", len(qaInbox), err)
	}
}

func TestKnowledgeGraphRevisionSupersedeFTSAndSoftOwnership(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, _ := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "kg-proj", Name: "KG Project"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "architect", Name: "Architect"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "frontend", Name: "Frontend"})

	_, _, sessArch, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "architect", ClientType: "claude-code"})
	_, _, sessFE, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "frontend", ClientType: "grok-build"})

	// Role-scoped memory created by frontend, then promoted to project scope
	mem, err := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, Scope: domain.ScopeRole, Kind: domain.KnowledgeMemory,
		Title: "SSE EventSource Note", Content: "Use browser EventSource for Flutter Web SSE streams",
		Tags: []string{"flutter", "sse"}, ActorSessionID: sessFE.ID,
	})
	if err != nil {
		t.Fatalf("create role memory: %v", err)
	}
	if mem.Scope != domain.ScopeRole {
		t.Fatalf("expected role scope, got %s", mem.Scope)
	}

	promoted, err := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, NodeID: mem.ID, Mode: "update",
		PromoteToProject: true, ExpectedRevision: mem.Revision, ActorSessionID: sessFE.ID,
	})
	if err != nil {
		t.Fatalf("promote knowledge: %v", err)
	}
	if promoted.Scope != domain.ScopeProject || promoted.Revision != 2 {
		t.Fatalf("expected project scope rev 2, got scope=%s rev=%d", promoted.Scope, promoted.Revision)
	}

	// Optimistic conflict on stale revision
	if _, err := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, NodeID: mem.ID, Mode: "update",
		Content: "Stale edit", ExpectedRevision: 1, ActorSessionID: sessFE.ID,
	}); !errors.Is(err, domain.ErrConflict) {
		t.Fatalf("expected ErrConflict, got %v", err)
	}

	// Cross-domain supersede by architect on frontend's node -> triggers soft_ownership_edit mention + cross_domain activity
	sup, err := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, NodeID: mem.ID, Mode: "supersede",
		Title: "SSE + Fallback Polling Architecture", Content: "Use EventSource with 15s polling fallback",
		Tags: []string{"flutter", "sse", "architecture"}, ActorSessionID: sessArch.ID,
	})
	if err != nil {
		t.Fatalf("supersede: %v", err)
	}
	if sup.SupersedesID != mem.ID {
		t.Fatalf("expected supersedes_id=%s, got %s", mem.ID, sup.SupersedesID)
	}

	history, err := svc.GetKnowledgeHistory(ctx, proj.ID, sup.ID)
	if err != nil || len(history) != 2 {
		t.Fatalf("expected 2 nodes in history, got %d (err=%v)", len(history), err)
	}
	if history[0].Status != domain.KnowledgeSuperseded || history[1].Status != domain.KnowledgeActive {
		t.Fatalf("unexpected history statuses: %s, %s", history[0].Status, history[1].Status)
	}

	// Mark stale and verify
	if st, err := svc.MarkKnowledgeStatus(ctx, proj.ID, sup.ID, "stale", "", sessArch.ID); err != nil || st.Status != domain.KnowledgeStale {
		t.Fatalf("expected stale, got %+v err=%v", st, err)
	}
	if vf, err := svc.MarkKnowledgeStatus(ctx, proj.ID, sup.ID, "verify", "", sessArch.ID); err != nil || vf.Status != domain.KnowledgeActive || vf.VerifiedAt == nil {
		t.Fatalf("expected verified active, got %+v err=%v", vf, err)
	}

	// FTS5 search
	found, _, err := svc.SearchKnowledge(ctx, service.SearchKnowledgeInput{
		ProjectID: proj.ID, Query: "EventSource polling", Status: "active",
	})
	if err != nil || len(found) != 1 || found[0].ID != sup.ID {
		t.Fatalf("expected FTS search hit for sup, got %+v err=%v", found, err)
	}

	// Subgraph & DAG link
	dagNode, _ := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{ProjectID: proj.ID, Kind: domain.DAGKindGoal, Title: "Live UI", ActorSessionID: sessFE.ID})
	if _, err := svc.LinkDAGKnowledge(ctx, proj.ID, dagNode.ID, sup.ID, "decided_by", "", sessArch.ID); err != nil {
		t.Fatalf("LinkDAGKnowledge: %v", err)
	}
	subNodes, subEdges, subLinks, err := svc.GetKnowledgeSubgraph(ctx, proj.ID, sup.ID, 1, 25)
	if err != nil || len(subNodes) != 2 || len(subEdges) != 1 || len(subLinks) != 1 {
		t.Fatalf("unexpected subgraph: nodes=%d edges=%d links=%d err=%v", len(subNodes), len(subEdges), len(subLinks), err)
	}

	// Verify soft ownership cross-domain mention & activity
	feMentions, _ := svc.ListMentions(ctx, proj.ID, "frontend", "unread", 10)
	if len(feMentions) != 1 || feMentions[0].SourceType != "soft_ownership_edit" {
		t.Fatalf("expected soft_ownership_edit mention for frontend, got %+v", feMentions)
	}
	crossEvents, _ := svc.ListActivity(ctx, proj.ID, true, 10)
	if len(crossEvents) == 0 {
		t.Fatalf("expected at least 1 cross_domain activity event")
	}
}

func TestBlackboardMentionsAndInbox(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, _ := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "bb-proj", Name: "BB Project"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "backend", Name: "Backend"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "qa", Name: "QA"})
	_, _, sessArch, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "human", ClientType: "human"})
	_, _, sessBE, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "backend", ClientType: "antigravity"})

	post, err := svc.CreateBlackboardPost(ctx, service.CreateBlackboardPostInput{
		ProjectID: proj.ID, Title: "Kickoff", Content: "API contract frozen. @all please review.", Pinned: true, ActorSessionID: sessArch.ID,
	})
	if err != nil || !post.Pinned {
		t.Fatalf("CreateBlackboardPost: %+v err=%v", post, err)
	}

	beSummary, err := svc.GetUnreadInboxSummary(ctx, proj.ID, sessBE.RoleID)
	if err != nil || beSummary.UnreadCount != 1 {
		t.Fatalf("expected 1 unread mention for backend, got %+v err=%v", beSummary, err)
	}

	// Ack with reply back to @human
	m := beSummary.Latest[0]
	updatedM, err := svc.UpdateMentionStatus(ctx, proj.ID, m.ID, domain.MentionResolved, "Acknowledged and reviewing", "", sessBE.ID)
	if err != nil || updatedM.Status != domain.MentionResolved {
		t.Fatalf("UpdateMentionStatus: %+v err=%v", updatedM, err)
	}

	humanMentions, _ := svc.ListMentions(ctx, proj.ID, "human", "unread", 10)
	if len(humanMentions) != 1 {
		t.Fatalf("expected 1 reply mention to human, got %d", len(humanMentions))
	}
}

func TestWaitForInboxEvents(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, _ := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "wait-proj", Name: "Wait Project"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "backend", Name: "Backend"})
	_, _ = svc.UpsertRole(ctx, service.UpsertRoleInput{ProjectID: proj.ID, Slug: "architect", Name: "Architect"})
	_, _, sessBE, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "backend", ClientType: "codex"})
	_, _, sessArch, _ := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "architect", ClientType: "claude-code"})

	// 1. Timeout when nothing happens
	resTimeout, err := svc.WaitForInboxEvents(ctx, service.WaitInboxInput{
		ProjectID: proj.ID, TimeoutSeconds: 1, WatchBlackboard: true, WatchDAG: true, ActorSessionID: sessBE.ID,
	})
	if err != nil || resTimeout.Woke || resTimeout.Reason != "timeout" {
		t.Fatalf("expected timeout, got %+v err=%v", resTimeout, err)
	}

	// 2. Wake immediately when another role sends a mention while waiting
	go func() {
		time.Sleep(80 * time.Millisecond)
		_ = svc.SendMention(context.Background(), service.SendMentionInput{
			ProjectID: proj.ID, TargetRole: "backend", Message: "Please check schema", ActorSessionID: sessArch.ID,
		})
	}()
	resWake, err := svc.WaitForInboxEvents(ctx, service.WaitInboxInput{
		ProjectID: proj.ID, TimeoutSeconds: 5, WatchBlackboard: true, WatchDAG: true, ActorSessionID: sessBE.ID,
	})
	if err != nil || !resWake.Woke || len(resWake.UnreadMentions) != 1 {
		t.Fatalf("expected wake with 1 unread mention, got %+v err=%v", resWake, err)
	}

	// 3. Immediate return if unread mentions already exist
	resImmediate, err := svc.WaitForInboxEvents(ctx, service.WaitInboxInput{
		ProjectID: proj.ID, TimeoutSeconds: 5, ActorSessionID: sessBE.ID,
	})
	if err != nil || !resImmediate.Woke || resImmediate.Reason != "unread_mentions" {
		t.Fatalf("expected immediate unread_mentions wake, got %+v err=%v", resImmediate, err)
	}

	// 4. RoleInboxCheck reports unread_count=1
	chk, err := svc.GetRoleInboxCheck(ctx, proj.ID, "backend")
	if err != nil || chk.UnreadCount != 1 || !chk.HasUnread {
		t.Fatalf("expected unread_count=1, got %+v err=%v", chk, err)
	}
}

func TestTokenOptimizedQueriesAndSubgraphCap(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, _ := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "opt-proj", Name: "Opt Project"})
	_, _, sess, _ := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true,
	})

	// Create 3 tasks: 1 done, 2 active, with an edge between done and active
	tDone, _ := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Done Task", Status: domain.DAGStatusDone, ActorSessionID: sess.ID,
	})
	t1, _ := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Active Task 1", Description: "Full description here", ActorSessionID: sess.ID,
	})
	t2, _ := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Active Task 2", ActorSessionID: sess.ID,
	})
	_, _ = svc.AddDAGEdge(ctx, proj.ID, t1.ID, tDone.ID, domain.DAGRelDependsOn, "", sess.ID)
	_, _ = svc.AddDAGEdge(ctx, proj.ID, t2.ID, t1.ID, domain.DAGRelDependsOn, "", sess.ID)

	// QueryDAG excludes done by default and scopes edges strictly to returned nodes
	qRes, err := svc.QueryDAG(ctx, service.QueryDAGInput{ProjectID: proj.ID, Limit: 10})
	if err != nil || len(qRes.Nodes) != 2 || len(qRes.Edges) != 1 || qRes.TotalMatching != 2 {
		t.Fatalf("unexpected QueryDAG result: %+v err=%v", qRes, err)
	}

	// QueryDAG with limit=1 sets Truncated=true
	qLim, err := svc.QueryDAG(ctx, service.QueryDAGInput{ProjectID: proj.ID, Limit: 1})
	if err != nil || len(qLim.Nodes) != 1 || !qLim.Truncated || qLim.TotalMatching != 2 {
		t.Fatalf("unexpected limited QueryDAG: %+v err=%v", qLim, err)
	}

	// Knowledge: superseded exclusion + matched-only edges + subgraph maxNodes cap
	kOld, _ := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, Scope: domain.ScopeProject, Kind: domain.KnowledgeSpec,
		Title: "Old Spec", Content: "token cache v1", ActorSessionID: sess.ID,
	})
	kNew, _ := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, NodeID: kOld.ID, Mode: "supersede", Scope: domain.ScopeProject, Kind: domain.KnowledgeSpec,
		Title: "New Spec", Content: "token cache v2", ActorSessionID: sess.ID,
	})
	kOther, _ := svc.UpsertKnowledgeNode(ctx, service.UpsertKnowledgeInput{
		ProjectID: proj.ID, Scope: domain.ScopeProject, Kind: domain.KnowledgeFact,
		Title: "Unrelated Fact", Content: "something else", ActorSessionID: sess.ID,
	})
	_, _ = svc.UpsertKnowledgeEdge(ctx, proj.ID, kNew.ID, kOther.ID, "relates_to", "", "", sess.ID)

	sNodes, sEdges, err := svc.SearchKnowledge(ctx, service.SearchKnowledgeInput{
		ProjectID: proj.ID, Query: "cache", ExcludeSuperseded: true, EdgesForMatchedOnly: true, Limit: 10,
	})
	if err != nil || len(sNodes) != 1 || sNodes[0].ID != kNew.ID || len(sEdges) != 0 {
		t.Fatalf("expected only kNew and 0 matched edges, got nodes=%d edges=%d err=%v", len(sNodes), len(sEdges), err)
	}

	subNodes, _, _, err := svc.GetKnowledgeSubgraph(ctx, proj.ID, kNew.ID, 2, 2)
	if err != nil || len(subNodes) != 2 {
		t.Fatalf("expected subgraph capped at maxNodes=2, got %d err=%v", len(subNodes), err)
	}
}

func TestQueryMentionsPaginationAndParticipant(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "chat-proj", Name: "Chat Project"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	humanRole, err := svc.GetRole(ctx, proj.ID, "human")
	if err != nil {
		t.Fatalf("GetRole(human): %v", err)
	}
	_, _, sessBE, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession(backend): %v", err)
	}
	if _, _, _, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "frontend", ClientType: "claude_code", AutoCreate: true,
	}); err != nil {
		t.Fatalf("AttachSession(frontend): %v", err)
	}

	send := func(in service.SendMentionInput) {
		t.Helper()
		if err := svc.SendMention(ctx, in); err != nil {
			t.Fatalf("SendMention(%+v): %v", in, err)
		}
	}

	// Human <-> backend messages + one unrelated backend -> frontend message
	send(service.SendMentionInput{ProjectID: proj.ID, TargetRole: "human", Message: "msg-1", ActorSessionID: sessBE.ID})
	send(service.SendMentionInput{ProjectID: proj.ID, TargetRole: "frontend", Message: "unrelated", ActorSessionID: sessBE.ID})
	send(service.SendMentionInput{ProjectID: proj.ID, TargetRole: "backend", Message: "msg-2", ActorRoleID: humanRole.ID})
	send(service.SendMentionInput{ProjectID: proj.ID, TargetRole: "human", Message: "msg-3", ActorSessionID: sessBE.ID})
	send(service.SendMentionInput{ProjectID: proj.ID, TargetRole: "backend", Message: "msg-4", ActorRoleID: humanRole.ID})
	send(service.SendMentionInput{ProjectID: proj.ID, TargetRole: "human", Message: "msg-5", ActorSessionID: sessBE.ID})

	p1, err := svc.QueryMentions(ctx, service.QueryMentionsInput{
		ProjectID: proj.ID, Participant: "human", Limit: 2,
	})
	if err != nil || len(p1.Mentions) != 2 || !p1.HasMore || p1.NextBeforeID == "" {
		t.Fatalf("unexpected page 1: %+v err=%v", p1, err)
	}
	if p1.Mentions[0].Message != "msg-5" || p1.Mentions[1].Message != "msg-4" {
		t.Fatalf("unexpected page 1 messages: %+v", p1.Mentions)
	}

	p2, err := svc.QueryMentions(ctx, service.QueryMentionsInput{
		ProjectID: proj.ID, Participant: "human", BeforeID: p1.NextBeforeID, Limit: 2,
	})
	if err != nil || len(p2.Mentions) != 2 || !p2.HasMore || p2.NextBeforeID == "" {
		t.Fatalf("unexpected page 2: %+v err=%v", p2, err)
	}
	if p2.Mentions[0].Message != "msg-3" || p2.Mentions[1].Message != "msg-2" {
		t.Fatalf("unexpected page 2 messages: %+v", p2.Mentions)
	}

	p3, err := svc.QueryMentions(ctx, service.QueryMentionsInput{
		ProjectID: proj.ID, Participant: "human", BeforeID: p2.NextBeforeID, Limit: 2,
	})
	if err != nil || len(p3.Mentions) != 1 || p3.HasMore || p3.NextBeforeID != "" {
		t.Fatalf("unexpected page 3: %+v err=%v", p3, err)
	}
	if p3.Mentions[0].Message != "msg-1" {
		t.Fatalf("unexpected page 3 message: %+v", p3.Mentions)
	}
}

func TestDAGSpawnedFromAndOneShotUpsert(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "dag-one-shot", Name: "DAG One Shot"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	_, _, sess, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession: %v", err)
	}

	goal, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindGoal, Title: "Ship Feature", ActorSessionID: sess.ID,
	})
	if err != nil {
		t.Fatalf("create goal: %v", err)
	}
	t1, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Initial Task", GoalID: goal.ID, ActorSessionID: sess.ID,
	})
	if err != nil {
		t.Fatalf("create t1: %v", err)
	}

	// Blocking one-shot depends_on -> status becomes todo
	tDep, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Blocked Followup",
		GoalID: goal.ID, DependsOn: []string{t1.ID}, ActorSessionID: sess.ID,
	})
	if err != nil {
		t.Fatalf("create tDep: %v", err)
	}
	if tDep.Status != domain.DAGStatusTodo {
		t.Fatalf("expected tDep status todo while t1 unfinished, got %s", tDep.Status)
	}

	// Non-blocking one-shot spawned_from -> status stays ready
	tSpawn, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Parallel Followup",
		GoalID: goal.ID, SpawnedFrom: []string{t1.ID}, ActorSessionID: sess.ID,
	})
	if err != nil {
		t.Fatalf("create tSpawn: %v", err)
	}
	if tSpawn.Status != domain.DAGStatusReady {
		t.Fatalf("expected tSpawn status ready for non-blocking spawned_from, got %s", tSpawn.Status)
	}

	_, edges, err := svc.ListDAG(ctx, proj.ID, "", "", "")
	if err != nil {
		t.Fatalf("ListDAG: %v", err)
	}
	hasEdge := func(from, to string, rel domain.DAGRelation) bool {
		for _, e := range edges {
			if e.FromNodeID == from && e.ToNodeID == to && e.Relation == rel {
				return true
			}
		}
		return false
	}
	if !hasEdge(goal.ID, tDep.ID, domain.DAGRelParentOf) ||
		!hasEdge(tDep.ID, t1.ID, domain.DAGRelDependsOn) ||
		!hasEdge(goal.ID, tSpawn.ID, domain.DAGRelParentOf) ||
		!hasEdge(tSpawn.ID, t1.ID, domain.DAGRelSpawnedFrom) {
		t.Fatalf("missing expected one-shot edges: %+v", edges)
	}

	if _, err := svc.AddDAGEdge(ctx, proj.ID, t1.ID, tSpawn.ID, domain.DAGRelSpawnedFrom, "", sess.ID); !errors.Is(err, domain.ErrCycleDetected) {
		t.Fatalf("expected ErrCycleDetected on spawned_from cycle, got %v", err)
	}
	if _, err := svc.AddDAGEdge(ctx, proj.ID, t1.ID, tSpawn.ID, domain.DAGRelation("bogus"), "", sess.ID); !errors.Is(err, domain.ErrInvalidInput) {
		t.Fatalf("expected ErrInvalidInput on bogus relation, got %v", err)
	}
}

func TestMentionReadReceipts(t *testing.T) {
	ctx := context.Background()
	svc, hub := newTestService(t)

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "read-proj", Name: "Read Receipts"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	humanRole, err := svc.GetRole(ctx, proj.ID, "human")
	if err != nil {
		t.Fatalf("GetRole(human): %v", err)
	}
	_, roleBE, sessBE, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession(backend): %v", err)
	}
	_, roleFE, sessFE, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "frontend", ClientType: "claude_code", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession(frontend): %v", err)
	}

	evCh, unsub := hub.Subscribe(proj.ID)
	defer unsub()

	if err := svc.SendMention(ctx, service.SendMentionInput{
		ProjectID: proj.ID, TargetRole: "backend", Message: "Please deploy v2", ActorRoleID: humanRole.ID,
	}); err != nil {
		t.Fatalf("SendMention: %v", err)
	}

	// Consume mention.created event from hub
	<-evCh

	// Verify initial ReadAt is nil
	before, err := svc.ListMentions(ctx, proj.ID, "backend", "unread", 10)
	if err != nil || len(before) != 1 || before[0].ReadAt != nil || before[0].Status != domain.MentionUnread {
		t.Fatalf("expected 1 unread mention with nil ReadAt, got %+v err=%v", before, err)
	}

	// Different role calling MarkMentionsRead must NOT mark backend's mention read
	affected, err := svc.MarkMentionsRead(ctx, proj.ID, []string{before[0].ID}, roleFE.ID, sessFE.ID)
	if err != nil || affected != 0 {
		t.Fatalf("expected 0 affected when wrong role marks read, got %d err=%v", affected, err)
	}

	// Backend consumes via WaitForInboxEvents -> ReadAt stamped, Status stays unread, mention.read published
	res, err := svc.WaitForInboxEvents(ctx, service.WaitInboxInput{
		ProjectID: proj.ID, TimeoutSeconds: 1, ActorSessionID: sessBE.ID,
	})
	if err != nil || !res.Woke || len(res.UnreadMentions) != 1 || res.UnreadMentions[0].ReadAt == nil {
		t.Fatalf("expected WaitForInboxEvents to stamp ReadAt, got %+v err=%v", res, err)
	}
	if res.UnreadMentions[0].Status != domain.MentionUnread {
		t.Fatalf("expected status to remain unread until explicit inbox_update, got %s", res.UnreadMentions[0].Status)
	}

	select {
	case ev := <-evCh:
		if ev.Action != "mention.read" || ev.ActorRoleID != roleBE.ID {
			t.Fatalf("expected mention.read event from backend, got %+v", ev)
		}
	case <-time.After(500 * time.Millisecond):
		t.Fatal("timed out waiting for mention.read SSE hub event")
	}

	// Resolve sets/preserves ReadAt
	resolved, err := svc.UpdateMentionStatus(ctx, proj.ID, before[0].ID, domain.MentionResolved, "", roleBE.ID, sessBE.ID)
	if err != nil || resolved.Status != domain.MentionResolved || resolved.ReadAt == nil {
		t.Fatalf("expected resolved mention to preserve ReadAt, got %+v err=%v", resolved, err)
	}
}

func TestSessionMetadataAndToolActivity(t *testing.T) {
	ctx := context.Background()
	svc, hub := newTestService(t)

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "meta-proj", Name: "Session Meta"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}

	evCh, unsub := hub.Subscribe(proj.ID)
	defer unsub()

	_, role, sess, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project:         proj.ID,
		Role:            "architect",
		ClientType:      "claude-code",
		ClientLabel:     "Main Agent",
		Model:           "claude-opus-4-6",
		ReasoningEffort: "high",
		AutoCreate:      true,
	})
	if err != nil {
		t.Fatalf("AttachSession: %v", err)
	}
	if sess.Model != "claude-opus-4-6" || sess.ReasoningEffort != "high" || sess.LastTool != "role_attach" || sess.LastActionAt == nil {
		t.Fatalf("unexpected attached session metadata: %+v", sess)
	}

	svc.RecordSessionToolCall(ctx, proj.ID, sess.ID, "dag_node_upsert")

	sessions, err := svc.ListSessions(ctx, proj.ID, role.ID, true)
	if err != nil || len(sessions) != 1 {
		t.Fatalf("ListSessions: len=%d err=%v", len(sessions), err)
	}
	got := sessions[0]
	if got.Model != "claude-opus-4-6" || got.ReasoningEffort != "high" || got.LastTool != "dag_node_upsert" || got.LastActionAt == nil {
		t.Fatalf("unexpected updated session telemetry: %+v", got)
	}

	sawActivity := false
	timeout := time.After(500 * time.Millisecond)
	for !sawActivity {
		select {
		case ev := <-evCh:
			if ev.Action == "session.activity" && ev.TargetID == sess.ID {
				sawActivity = true
			}
		case <-timeout:
			t.Fatal("timed out waiting for session.activity SSE event")
		}
	}
}

func TestChiefAutopilotAndBulkMentions(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, humanRole, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "chief-proj", Name: "Chief Project"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	if proj.Autopilot {
		t.Fatalf("expected initial Autopilot=false")
	}
	roles, err := svc.ListRoles(ctx, proj.ID)
	if err != nil {
		t.Fatalf("ListRoles: %v", err)
	}
	hasChief := false
	for _, r := range roles {
		if r.Slug == "chief" {
			hasChief = true
			break
		}
	}
	if !hasChief {
		t.Fatalf("expected default chief role on CreateProject, got %+v", roles)
	}

	updatedProj, err := svc.SetProjectAutopilot(ctx, proj.ID, true, humanRole.ID, "")
	if err != nil || !updatedProj.Autopilot {
		t.Fatalf("SetProjectAutopilot(true): %+v err=%v", updatedProj, err)
	}
	resolved, err := svc.ResolveProject(ctx, proj.ID)
	if err != nil || !resolved.Autopilot {
		t.Fatalf("ResolveProject expected Autopilot=true, got %+v err=%v", resolved, err)
	}

	_, _, sessChief, err := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "chief", ClientType: "claude-code"})
	if err != nil {
		t.Fatalf("attach chief: %v", err)
	}
	_, _, sessBE, err := svc.AttachSession(ctx, service.AttachSessionInput{Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true})
	if err != nil {
		t.Fatalf("attach backend: %v", err)
	}

	// Backend sends mention to @human; @chief in autopilot wakes and sees it without stamping ReadAt on @human's mention
	go func() {
		time.Sleep(80 * time.Millisecond)
		_ = svc.SendMention(context.Background(), service.SendMentionInput{
			ProjectID: proj.ID, TargetRole: "human", Message: "Approve DB migration?", ActorSessionID: sessBE.ID,
		})
	}()
	waitRes, err := svc.WaitForInboxEvents(ctx, service.WaitInboxInput{
		ProjectID: proj.ID, TimeoutSeconds: 5, WatchBlackboard: true, WatchDAG: true, ActorSessionID: sessChief.ID,
	})
	if err != nil {
		t.Fatalf("WaitForInboxEvents: %v", err)
	}
	if !waitRes.Woke || !waitRes.Autopilot || len(waitRes.HumanUnreadMentions) != 1 {
		t.Fatalf("expected chief autopilot wake with 1 human unread mention, got %+v", waitRes)
	}
	if waitRes.HumanUnreadMentions[0].ReadAt != nil {
		t.Fatalf("expected @human mention ReadAt to remain nil when inspected by @chief")
	}

	// Add second unread mention to @human and bulk-resolve all unread for @human
	if err := svc.SendMention(ctx, service.SendMentionInput{
		ProjectID: proj.ID, TargetRole: "human", Message: "Second ping", ActorSessionID: sessBE.ID,
	}); err != nil {
		t.Fatalf("SendMention: %v", err)
	}
	n, err := svc.BulkUpdateMentions(ctx, service.BulkUpdateMentionsInput{
		ProjectID: proj.ID, TargetRole: "human", AllUnread: true, Status: domain.MentionResolved, ActorSessionID: sessChief.ID,
	})
	if err != nil || n != 2 {
		t.Fatalf("expected BulkUpdateMentions to update 2 rows, got %d err=%v", n, err)
	}
	remaining, err := svc.ListMentions(ctx, proj.ID, "human", "unread", 10)
	if err != nil || len(remaining) != 0 {
		t.Fatalf("expected 0 unread human mentions after bulk resolve, got %d err=%v", len(remaining), err)
	}
}

func TestLongKoreanBlackboardMentionNotTruncated(t *testing.T) {
	ctx := context.Background()
	db, err := sqlite.Open(":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	svc := service.New(db, events.NewHub())

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "kr-msg", Name: "Korean Msg"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	_, _, sessBE, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession: %v", err)
	}

	tailMarker := "[끝부분-검증]"
	longBody := "@human " + strings.Repeat("긴 한국어 대화 카드 내용이 중간에 잘리지 않고 전체가 보여야 합니다. ", 12) + tailMarker
	post, err := svc.CreateBlackboardPost(ctx, service.CreateBlackboardPostInput{
		ProjectID:      proj.ID,
		Title:          "긴 보고서",
		Content:        longBody,
		ActorSessionID: sessBE.ID,
	})
	if err != nil {
		t.Fatalf("CreateBlackboardPost: %v", err)
	}

	page, err := svc.QueryMentions(ctx, service.QueryMentionsInput{ProjectID: proj.ID, TargetRole: "human"})
	if err != nil || len(page.Mentions) != 1 {
		t.Fatalf("QueryMentions: len=%d err=%v", len(page.Mentions), err)
	}
	got := page.Mentions[0]
	if !strings.Contains(got.Message, tailMarker) || strings.HasSuffix(got.Message, "...") {
		t.Fatalf("expected full untruncated Korean message, got %q", got.Message)
	}

	// Simulate a legacy truncated mention row and confirm QueryMentions recovers full text from blackboard_posts
	if _, err := db.ExecContext(ctx, `UPDATE mentions SET message = ? WHERE id = ?`, "긴 보고서\n@human truncated...", got.ID); err != nil {
		t.Fatalf("simulate legacy truncated mention: %v", err)
	}
	recovered, err := svc.QueryMentions(ctx, service.QueryMentionsInput{ProjectID: proj.ID, TargetRole: "human"})
	if err != nil || len(recovered.Mentions) != 1 {
		t.Fatalf("QueryMentions legacy recovery: len=%d err=%v", len(recovered.Mentions), err)
	}
	if recovered.Mentions[0].Message != post.Title+"\n"+longBody {
		t.Fatalf("expected recovered full post text %q, got %q", post.Title+"\n"+longBody, recovered.Mentions[0].Message)
	}
}

func TestDAGHandoffNonBlockingAndDetachRoleSessions(t *testing.T) {
	ctx := context.Background()
	svc, _ := newTestService(t)

	proj, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "handoff-proj", Name: "Handoff Project"})
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	_, _, sessCore, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "backend", ClientType: "codex", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession(backend): %v", err)
	}
	_, _, sessQA, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project: proj.ID, Role: "qa", ClientType: "claude_code", AutoCreate: true,
	})
	if err != nil {
		t.Fatalf("AttachSession(qa): %v", err)
	}

	reqNode, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "API Requirements", Status: domain.DAGStatusDone, ActorSessionID: sessCore.ID,
	})
	if err != nil {
		t.Fatalf("create reqNode: %v", err)
	}
	coreNode, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "Core Engine", Status: domain.DAGStatusInProgress,
		SpawnedFrom: []string{reqNode.ID}, ActorSessionID: sessCore.ID,
	})
	if err != nil {
		t.Fatalf("create coreNode: %v", err)
	}

	// QA starts with a handoff from in_progress Core -> must become ready immediately (non-blocking).
	qaNode, err := svc.UpsertDAGNode(ctx, service.UpsertDAGNodeInput{
		ProjectID: proj.ID, Kind: domain.DAGKindTask, Title: "QA Harness", Status: domain.DAGStatusTodo,
		HandoffFrom: []string{coreNode.ID}, ActorSessionID: sessQA.ID,
	})
	if err != nil {
		t.Fatalf("create qaNode: %v", err)
	}
	if qaNode.Status != domain.DAGStatusReady {
		t.Fatalf("expected non-blocking handoff task to transition to ready, got %s", qaNode.Status)
	}

	// Reverse handoff edge would form a cycle and must be rejected.
	if _, err := svc.AddDAGEdge(ctx, proj.ID, coreNode.ID, qaNode.ID, domain.DAGRelHandoff, "", sessCore.ID); !errors.Is(err, domain.ErrCycleDetected) {
		t.Fatalf("expected ErrCycleDetected on reverse handoff edge, got %v", err)
	}

	// DetachRoleSessions detaches only @backend without disturbing @qa.
	beRole, _ := svc.GetRole(ctx, proj.ID, "backend")
	qaRole, _ := svc.GetRole(ctx, proj.ID, "qa")
	detached, err := svc.DetachRoleSessions(ctx, proj.ID, beRole.ID, "", sessQA.ID, "stale session")
	if err != nil || detached != 1 {
		t.Fatalf("expected DetachRoleSessions=1, got %d err=%v", detached, err)
	}
	beActive, _ := svc.ListSessions(ctx, proj.ID, beRole.ID, true)
	qaActive, _ := svc.ListSessions(ctx, proj.ID, qaRole.ID, true)
	if len(beActive) != 0 || len(qaActive) != 1 {
		t.Fatalf("expected 0 active @backend and 1 active @qa sessions, got be=%d qa=%d", len(beActive), len(qaActive))
	}
}

func TestTeamPresetsLifecycleAndApply(t *testing.T) {
	svc, _ := newTestService(t)
	ctx := context.Background()

	// Built-in presets available immediately
	initial, err := svc.ListTeamPresets(ctx)
	if err != nil {
		t.Fatalf("ListTeamPresets: %v", err)
	}
	if len(initial) < 3 || !initial[0].Builtin {
		t.Fatalf("expected built-in presets, got %+v", initial)
	}
	if err := svc.DeleteTeamPreset(ctx, "builtin-fullstack"); !errors.Is(err, domain.ErrInvalidInput) {
		t.Fatalf("expected ErrInvalidInput deleting built-in preset, got %v", err)
	}

	// Source project with configured roles + saved LastSessionID
	src, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "src", Name: "Source"})
	if err != nil {
		t.Fatalf("create src project: %v", err)
	}
	beLauncher := domain.RoleLauncher{Agent: "codex", Model: "gpt-6.3-astra", Effort: "high", LastSessionID: "secret-src-sess"}
	if _, err := svc.UpsertRole(ctx, service.UpsertRoleInput{
		ProjectID:   src.ID,
		Slug:        "backend",
		Name:        "Core Backend",
		Description: "Go API server",
		Scope:       domain.RoleScope{Paths: []string{"server/"}},
		Launcher:    &beLauncher,
	}); err != nil {
		t.Fatalf("upsert backend: %v", err)
	}
	qaLauncher := domain.RoleLauncher{Agent: "claude", Effort: "medium"}
	if _, err := svc.UpsertRole(ctx, service.UpsertRoleInput{
		ProjectID:   src.ID,
		Slug:        "qa",
		Name:        "QA Lead",
		Description: "Verification",
		Launcher:    &qaLauncher,
	}); err != nil {
		t.Fatalf("upsert qa: %v", err)
	}

	saved, err := svc.SaveTeamPreset(ctx, service.SaveTeamPresetInput{
		Name:          "My API Team",
		Description:   "Reusable backend + QA setup",
		FromProjectID: src.ID,
	})
	if err != nil {
		t.Fatalf("SaveTeamPreset: %v", err)
	}
	if saved.Builtin || len(saved.Roles) != 3 {
		t.Fatalf("unexpected saved preset (expected backend, chief, qa): %+v", saved)
	}
	for _, r := range saved.Roles {
		if r.Launcher.LastSessionID != "" {
			t.Fatalf("expected LastSessionID stripped from preset role %s, got %q", r.Slug, r.Launcher.LastSessionID)
		}
	}

	// Apply to target project where @backend already exists with its own LastSessionID (plus seeded @chief)
	dst, _, err := svc.CreateProject(ctx, service.CreateProjectInput{Slug: "dst", Name: "Target"})
	if err != nil {
		t.Fatalf("create dst project: %v", err)
	}
	dstBeLauncher := domain.RoleLauncher{Agent: "claude", LastSessionID: "dst-keep-me"}
	if _, err := svc.UpsertRole(ctx, service.UpsertRoleInput{
		ProjectID: dst.ID,
		Slug:      "backend",
		Name:      "Old Backend",
		Launcher:  &dstBeLauncher,
	}); err != nil {
		t.Fatalf("upsert dst backend: %v", err)
	}

	resNoOverwrite, err := svc.ApplyTeamPreset(ctx, dst.ID, saved.ID, false)
	if err != nil {
		t.Fatalf("ApplyTeamPreset overwrite=false: %v", err)
	}
	if len(resNoOverwrite.Created) != 1 || resNoOverwrite.Created[0] != "qa" ||
		len(resNoOverwrite.Skipped) != 2 ||
		len(resNoOverwrite.Updated) != 0 {
		t.Fatalf("unexpected apply(false) result: %+v", resNoOverwrite)
	}

	resOverwrite, err := svc.ApplyTeamPreset(ctx, dst.ID, saved.ID, true)
	if err != nil {
		t.Fatalf("ApplyTeamPreset overwrite=true: %v", err)
	}
	if len(resOverwrite.Updated) != 3 || len(resOverwrite.Created) != 0 {
		t.Fatalf("unexpected apply(true) result: %+v", resOverwrite)
	}
	updatedBe, err := svc.GetRole(ctx, dst.ID, "backend")
	if err != nil {
		t.Fatalf("GetRole dst backend: %v", err)
	}
	if updatedBe.Name != "Core Backend" || updatedBe.Launcher.Agent != "codex" || updatedBe.Launcher.LastSessionID != "dst-keep-me" {
		t.Fatalf("expected updated metadata with preserved LastSessionID, got %+v", updatedBe)
	}

	// Delete custom preset
	if err := svc.DeleteTeamPreset(ctx, saved.ID); err != nil {
		t.Fatalf("DeleteTeamPreset: %v", err)
	}
	if err := svc.DeleteTeamPreset(ctx, saved.ID); !errors.Is(err, domain.ErrNotFound) {
		t.Fatalf("expected ErrNotFound deleting missing preset, got %v", err)
	}
}
