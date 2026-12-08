package service_test

import (
	"context"
	"errors"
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

func TestProjectRolesAndMultiSession(t *testing.T) {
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

	// Policy C: multiple concurrent active sessions allowed on the same Role
	_, _, sess1, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project:     "my-app",
		Role:        "backend",
		ClientType:  "codex",
		ClientLabel: "codex-1",
	})
	if err != nil {
		t.Fatalf("AttachSession 1: %v", err)
	}
	_, _, sess2, err := svc.AttachSession(ctx, service.AttachSessionInput{
		Project:     "my-app",
		Role:        "backend",
		ClientType:  "claude-code",
		ClientLabel: "claude-2",
	})
	if err != nil {
		t.Fatalf("AttachSession 2: %v", err)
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
	if foundBackend == nil || len(foundBackend.Sessions) != 2 {
		t.Fatalf("expected 2 active sessions on backend role, got %+v", foundBackend)
	}

	if _, err := svc.DetachSession(ctx, sess1.ID); err != nil {
		t.Fatalf("DetachSession: %v", err)
	}
	if _, err := svc.CheckSessionActive(ctx, sess1.ID); !errors.Is(err, domain.ErrSessionDetached) {
		t.Fatalf("expected ErrSessionDetached, got %v", err)
	}
	if _, err := svc.CheckSessionActive(ctx, sess2.ID); err != nil {
		t.Fatalf("expected sess2 active, got %v", err)
	}
	if n, err := svc.DetachAllActiveSessions(ctx); err != nil || n != 1 {
		t.Fatalf("expected DetachAllActiveSessions=1, got %d (err=%v)", n, err)
	}
	if _, err := svc.CheckSessionActive(ctx, sess2.ID); !errors.Is(err, domain.ErrSessionDetached) {
		t.Fatalf("expected sess2 detached after startup cleanup, got %v", err)
	}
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
	subNodes, subEdges, subLinks, err := svc.GetKnowledgeSubgraph(ctx, proj.ID, sup.ID, 1)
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
