package service

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"

	"dub-namattara/server/internal/domain"
)

type UpsertDAGNodeInput struct {
	ProjectID        string
	NodeID           string
	Kind             domain.DAGKind
	Title            string
	Description      string
	Status           domain.DAGStatus
	Priority         int
	OwnerRole        string   // role ID or slug
	GoalID           string   // optional: creates parent_of(goal -> node)
	DependsOn        []string // optional: creates depends_on(node -> dep) (blocking)
	SpawnedFrom      []string // optional: creates spawned_from(node -> origin) (non-blocking)
	HandoffFrom      []string // optional: creates handoff(node -> producer) (non-blocking intermediate artifact handoff)
	ExpectedRevision int
	ActorRoleID      string
	ActorSessionID   string
}

func (s *Service) UpsertDAGNode(ctx context.Context, in UpsertDAGNodeInput) (domain.DAGNode, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return domain.DAGNode{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return domain.DAGNode{}, err
	}

	var ownerRoleID string
	if strings.TrimSpace(in.OwnerRole) != "" {
		r, err := s.GetRole(ctx, proj.ID, in.OwnerRole)
		if err != nil {
			return domain.DAGNode{}, err
		}
		ownerRoleID = r.ID
	} else if in.NodeID == "" {
		ownerRoleID = actor.RoleID
	}

	if strings.TrimSpace(in.GoalID) != "" {
		if _, err := s.GetDAGNode(ctx, proj.ID, strings.TrimSpace(in.GoalID)); err != nil {
			return domain.DAGNode{}, err
		}
	}
	for _, depID := range in.DependsOn {
		if id := strings.TrimSpace(depID); id != "" {
			if _, err := s.GetDAGNode(ctx, proj.ID, id); err != nil {
				return domain.DAGNode{}, err
			}
		}
	}
	for _, originID := range in.SpawnedFrom {
		if id := strings.TrimSpace(originID); id != "" {
			if _, err := s.GetDAGNode(ctx, proj.ID, id); err != nil {
				return domain.DAGNode{}, err
			}
		}
	}
	for _, producerID := range in.HandoffFrom {
		if id := strings.TrimSpace(producerID); id != "" {
			if _, err := s.GetDAGNode(ctx, proj.ID, id); err != nil {
				return domain.DAGNode{}, err
			}
		}
	}

	now := nowUTC()
	if in.NodeID == "" {
		if strings.TrimSpace(in.Title) == "" {
			return domain.DAGNode{}, fmt.Errorf("%w: title is required", domain.ErrInvalidInput)
		}
		kind := in.Kind
		if kind == "" {
			kind = domain.DAGKindTask
		}
		status := in.Status
		if status == "" {
			status = domain.DAGStatusReady
		}
		node := domain.DAGNode{
			ID:          newID(),
			ProjectID:   proj.ID,
			Kind:        kind,
			Title:       strings.TrimSpace(in.Title),
			Description: strings.TrimSpace(in.Description),
			Status:      status,
			Priority:    in.Priority,
			OwnerRoleID: ownerRoleID,
			Revision:    1,
			CreatedAt:   now,
			UpdatedAt:   now,
		}
		_, err = s.db.ExecContext(ctx,
			`INSERT INTO dag_nodes (id, project_id, kind, title, description, status, priority, owner_role_id, revision, created_at, updated_at)
			 VALUES (?, ?, ?, ?, ?, ?, ?, NULLIF(?, ''), 1, ?, ?)`,
			node.ID, node.ProjectID, string(node.Kind), node.Title, node.Description, string(node.Status),
			node.Priority, node.OwnerRoleID, formatTime(now), formatTime(now),
		)
		if err != nil {
			return domain.DAGNode{}, err
		}
		if err := s.applyOneShotLinks(ctx, proj.ID, node.ID, in.GoalID, in.DependsOn, in.SpawnedFrom, in.HandoffFrom, actor.RoleID, actor.SessionID); err != nil {
			return domain.DAGNode{}, err
		}
		_ = s.recomputeReadyStatus(ctx, proj.ID)
		created, err := s.GetDAGNode(ctx, proj.ID, node.ID)
		if err != nil {
			return domain.DAGNode{}, err
		}
		s.recordActivity(ctx, proj.ID, actor, "dag_node.created", "dag_node", created.ID, false,
			fmt.Sprintf("Created %s %q", created.Kind, created.Title), nil)
		_ = s.createMentionsFromText(ctx, proj.ID, actor, "dag_node", created.ID, created.Description)
		return created, nil
	}

	existing, err := s.GetDAGNode(ctx, proj.ID, in.NodeID)
	if err != nil {
		return domain.DAGNode{}, err
	}
	if in.ExpectedRevision > 0 && existing.Revision != in.ExpectedRevision {
		return domain.DAGNode{}, fmt.Errorf("%w: dag node revision mismatch (expected %d, current %d)",
			domain.ErrConflict, in.ExpectedRevision, existing.Revision)
	}

	title := existing.Title
	if strings.TrimSpace(in.Title) != "" {
		title = strings.TrimSpace(in.Title)
	}
	desc := existing.Description
	if in.Description != "" {
		desc = strings.TrimSpace(in.Description)
	}
	status := existing.Status
	if in.Status != "" {
		status = in.Status
	}
	kind := existing.Kind
	if in.Kind != "" {
		kind = in.Kind
	}
	priority := existing.Priority
	if in.Priority != 0 {
		priority = in.Priority
	}
	if ownerRoleID == "" {
		ownerRoleID = existing.OwnerRoleID
	}

	_, err = s.db.ExecContext(ctx,
		`UPDATE dag_nodes SET kind = ?, title = ?, description = ?, status = ?, priority = ?, owner_role_id = NULLIF(?, ''), revision = revision + 1, updated_at = ?
		 WHERE id = ? AND project_id = ?`,
		string(kind), title, desc, string(status), priority, ownerRoleID, formatTime(now), existing.ID, proj.ID,
	)
	if err != nil {
		return domain.DAGNode{}, err
	}
	if err := s.applyOneShotLinks(ctx, proj.ID, existing.ID, in.GoalID, in.DependsOn, in.SpawnedFrom, in.HandoffFrom, actor.RoleID, actor.SessionID); err != nil {
		return domain.DAGNode{}, err
	}
	_ = s.recomputeReadyStatus(ctx, proj.ID)
	updated, err := s.GetDAGNode(ctx, proj.ID, existing.ID)
	if err != nil {
		return domain.DAGNode{}, err
	}

	crossDomain := existing.OwnerRoleID != "" && actor.RoleID != "" && existing.OwnerRoleID != actor.RoleID
	s.recordActivity(ctx, proj.ID, actor, "dag_node.updated", "dag_node", updated.ID, crossDomain,
		fmt.Sprintf("Updated %s %q (%s)", updated.Kind, updated.Title, updated.Status), nil)
	if crossDomain {
		_ = s.insertMention(ctx, proj.ID, actor, existing.OwnerRoleID, existing.OwnerRoleSlug, "soft_ownership_edit", updated.ID,
			fmt.Sprintf("@%s updated your %s %q", actor.RoleSlug, updated.Kind, updated.Title))
	}
	if in.Description != "" && in.Description != existing.Description {
		_ = s.createMentionsFromText(ctx, proj.ID, actor, "dag_node", updated.ID, updated.Description)
	}
	return updated, nil
}

func (s *Service) applyOneShotLinks(ctx context.Context, projectID, nodeID, goalID string, dependsOn, spawnedFrom, handoffFrom []string, actorRoleID, actorSessID string) error {
	addIgnoreConflict := func(fromID, toID string, rel domain.DAGRelation) error {
		_, err := s.AddDAGEdge(ctx, projectID, fromID, toID, rel, actorRoleID, actorSessID)
		if err != nil && !errors.Is(err, domain.ErrConflict) {
			return err
		}
		return nil
	}
	if gid := strings.TrimSpace(goalID); gid != "" && gid != nodeID {
		if err := addIgnoreConflict(gid, nodeID, domain.DAGRelParentOf); err != nil {
			return err
		}
	}
	seenDep := make(map[string]bool)
	for _, raw := range dependsOn {
		id := strings.TrimSpace(raw)
		if id == "" || seenDep[id] {
			continue
		}
		seenDep[id] = true
		if err := addIgnoreConflict(nodeID, id, domain.DAGRelDependsOn); err != nil {
			return err
		}
	}
	seenSpawn := make(map[string]bool)
	for _, raw := range spawnedFrom {
		id := strings.TrimSpace(raw)
		if id == "" || seenSpawn[id] {
			continue
		}
		seenSpawn[id] = true
		if err := addIgnoreConflict(nodeID, id, domain.DAGRelSpawnedFrom); err != nil {
			return err
		}
	}
	seenHandoff := make(map[string]bool)
	for _, raw := range handoffFrom {
		id := strings.TrimSpace(raw)
		if id == "" || seenHandoff[id] {
			continue
		}
		seenHandoff[id] = true
		if err := addIgnoreConflict(nodeID, id, domain.DAGRelHandoff); err != nil {
			return err
		}
	}
	return nil
}

func (s *Service) GetDAGNode(ctx context.Context, projectID, nodeID string) (domain.DAGNode, error) {
	var n domain.DAGNode
	var kind, status, ca, ua string
	var ownerID, ownerSlug, claimed sql.NullString
	err := s.db.QueryRowContext(ctx,
		`SELECT d.id, d.project_id, d.kind, d.title, d.description, d.status, d.priority,
		        d.owner_role_id, r.slug, d.claimed_by_session_id, d.revision, d.created_at, d.updated_at
		 FROM dag_nodes d LEFT JOIN roles r ON r.id = d.owner_role_id
		 WHERE d.project_id = ? AND d.id = ?`,
		projectID, nodeID,
	).Scan(&n.ID, &n.ProjectID, &kind, &n.Title, &n.Description, &status, &n.Priority,
		&ownerID, &ownerSlug, &claimed, &n.Revision, &ca, &ua)
	if err == sql.ErrNoRows {
		return domain.DAGNode{}, fmt.Errorf("%w: dag node %s", domain.ErrNotFound, nodeID)
	}
	if err != nil {
		return domain.DAGNode{}, err
	}
	n.Kind = domain.DAGKind(kind)
	n.Status = domain.DAGStatus(status)
	n.OwnerRoleID = ownerID.String
	n.OwnerRoleSlug = ownerSlug.String
	n.ClaimedBySessionID = claimed.String
	n.CreatedAt = parseTime(ca)
	n.UpdatedAt = parseTime(ua)
	return n, nil
}

func (s *Service) ListDAG(ctx context.Context, projectID, statusFilter, kindFilter, ownerRoleFilter string) ([]domain.DAGNode, []domain.DAGEdge, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, nil, err
	}
	q := `SELECT d.id, d.project_id, d.kind, d.title, d.description, d.status, d.priority,
	             d.owner_role_id, r.slug, d.claimed_by_session_id, d.revision, d.created_at, d.updated_at
	      FROM dag_nodes d LEFT JOIN roles r ON r.id = d.owner_role_id WHERE d.project_id = ?`
	args := []any{proj.ID}
	if statusFilter != "" {
		q += ` AND d.status = ?`
		args = append(args, statusFilter)
	}
	if kindFilter != "" {
		q += ` AND d.kind = ?`
		args = append(args, kindFilter)
	}
	if ownerRoleFilter != "" {
		r, err := s.GetRole(ctx, proj.ID, ownerRoleFilter)
		if err != nil {
			return nil, nil, err
		}
		q += ` AND d.owner_role_id = ?`
		args = append(args, r.ID)
	}
	q += ` ORDER BY d.priority DESC, d.created_at ASC`

	rows, err := s.db.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	nodes := make([]domain.DAGNode, 0)
	for rows.Next() {
		var n domain.DAGNode
		var kind, status, ca, ua string
		var ownerID, ownerSlug, claimed sql.NullString
		if err := rows.Scan(&n.ID, &n.ProjectID, &kind, &n.Title, &n.Description, &status, &n.Priority,
			&ownerID, &ownerSlug, &claimed, &n.Revision, &ca, &ua); err != nil {
			return nil, nil, err
		}
		n.Kind = domain.DAGKind(kind)
		n.Status = domain.DAGStatus(status)
		n.OwnerRoleID = ownerID.String
		n.OwnerRoleSlug = ownerSlug.String
		n.ClaimedBySessionID = claimed.String
		n.CreatedAt = parseTime(ca)
		n.UpdatedAt = parseTime(ua)
		nodes = append(nodes, n)
	}
	if err := rows.Err(); err != nil {
		return nil, nil, err
	}

	eRows, err := s.db.QueryContext(ctx,
		`SELECT id, project_id, from_node_id, to_node_id, relation, created_at FROM dag_edges WHERE project_id = ? ORDER BY created_at ASC`,
		proj.ID,
	)
	if err != nil {
		return nil, nil, err
	}
	defer eRows.Close()
	edges := make([]domain.DAGEdge, 0)
	for eRows.Next() {
		var e domain.DAGEdge
		var rel, ca string
		if err := eRows.Scan(&e.ID, &e.ProjectID, &e.FromNodeID, &e.ToNodeID, &rel, &ca); err != nil {
			return nil, nil, err
		}
		e.Relation = domain.DAGRelation(rel)
		e.CreatedAt = parseTime(ca)
		edges = append(edges, e)
	}
	return nodes, edges, eRows.Err()
}

func (s *Service) AddDAGEdge(ctx context.Context, projectID, fromID, toID string, relation domain.DAGRelation, actorRoleID, actorSessID string) (domain.DAGEdge, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.DAGEdge{}, err
	}
	if fromID == "" || toID == "" {
		return domain.DAGEdge{}, fmt.Errorf("%w: from_node_id and to_node_id are required", domain.ErrInvalidInput)
	}
	if fromID == toID {
		return domain.DAGEdge{}, domain.ErrCycleDetected
	}
	if relation == "" {
		relation = domain.DAGRelDependsOn
	}
	switch relation {
	case domain.DAGRelDependsOn, domain.DAGRelParentOf, domain.DAGRelSpawnedFrom, domain.DAGRelHandoff:
	default:
		return domain.DAGEdge{}, fmt.Errorf("%w: invalid dag relation %q", domain.ErrInvalidInput, relation)
	}
	if _, err := s.GetDAGNode(ctx, proj.ID, fromID); err != nil {
		return domain.DAGEdge{}, err
	}
	if _, err := s.GetDAGNode(ctx, proj.ID, toID); err != nil {
		return domain.DAGEdge{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.DAGEdge{}, err
	}

	// Cycle check: if adding fromID -> toID creates a path toID ->* fromID, reject.
	if reachable, err := s.dagReachable(ctx, proj.ID, toID, fromID); err != nil {
		return domain.DAGEdge{}, err
	} else if reachable {
		return domain.DAGEdge{}, domain.ErrCycleDetected
	}

	edge := domain.DAGEdge{
		ID:         newID(),
		ProjectID:  proj.ID,
		FromNodeID: fromID,
		ToNodeID:   toID,
		Relation:   relation,
		CreatedAt:  nowUTC(),
	}
	_, err = s.db.ExecContext(ctx,
		`INSERT INTO dag_edges (id, project_id, from_node_id, to_node_id, relation, created_at) VALUES (?, ?, ?, ?, ?, ?)`,
		edge.ID, edge.ProjectID, edge.FromNodeID, edge.ToNodeID, string(edge.Relation), formatTime(edge.CreatedAt),
	)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return domain.DAGEdge{}, fmt.Errorf("%w: edge already exists", domain.ErrConflict)
		}
		return domain.DAGEdge{}, err
	}
	_ = s.recomputeReadyStatus(ctx, proj.ID)
	s.recordActivity(ctx, proj.ID, actor, "dag_edge.added", "dag_edge", edge.ID, false,
		fmt.Sprintf("Added DAG %s edge", edge.Relation), map[string]any{"from": fromID, "to": toID})
	return edge, nil
}

func (s *Service) RemoveDAGEdge(ctx context.Context, projectID, edgeID, actorRoleID, actorSessID string) error {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return err
	}
	res, err := s.db.ExecContext(ctx, `DELETE FROM dag_edges WHERE id = ? AND project_id = ?`, edgeID, proj.ID)
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return fmt.Errorf("%w: dag edge %s", domain.ErrNotFound, edgeID)
	}
	_ = s.recomputeReadyStatus(ctx, proj.ID)
	s.recordActivity(ctx, proj.ID, actor, "dag_edge.removed", "dag_edge", edgeID, false, "Removed DAG edge", nil)
	return nil
}

func (s *Service) dagReachable(ctx context.Context, projectID, start, target string) (bool, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT from_node_id, to_node_id FROM dag_edges WHERE project_id = ?`, projectID)
	if err != nil {
		return false, err
	}
	defer rows.Close()
	adj := make(map[string][]string)
	for rows.Next() {
		var f, t string
		if err := rows.Scan(&f, &t); err != nil {
			return false, err
		}
		adj[f] = append(adj[f], t)
	}
	if err := rows.Err(); err != nil {
		return false, err
	}
	visited := map[string]bool{start: true}
	queue := []string{start}
	for len(queue) > 0 {
		curr := queue[0]
		queue = queue[1:]
		if curr == target {
			return true, nil
		}
		for _, nxt := range adj[curr] {
			if !visited[nxt] {
				visited[nxt] = true
				queue = append(queue, nxt)
			}
		}
	}
	return false, nil
}

func (s *Service) recomputeReadyStatus(ctx context.Context, projectID string) error {
	rows, err := s.db.QueryContext(ctx, `SELECT id, status FROM dag_nodes WHERE project_id = ?`, projectID)
	if err != nil {
		return err
	}
	statuses := make(map[string]domain.DAGStatus)
	for rows.Next() {
		var id, st string
		if err := rows.Scan(&id, &st); err != nil {
			rows.Close()
			return err
		}
		statuses[id] = domain.DAGStatus(st)
	}
	rows.Close()

	eRows, err := s.db.QueryContext(ctx, `SELECT from_node_id, to_node_id FROM dag_edges WHERE project_id = ? AND relation = 'depends_on'`, projectID)
	if err != nil {
		return err
	}
	deps := make(map[string][]string)
	for eRows.Next() {
		var f, t string
		if err := eRows.Scan(&f, &t); err != nil {
			eRows.Close()
			return err
		}
		deps[f] = append(deps[f], t)
	}
	eRows.Close()

	now := formatTime(nowUTC())
	for id, st := range statuses {
		if st != domain.DAGStatusTodo && st != domain.DAGStatusReady {
			continue
		}
		allDone := true
		for _, depID := range deps[id] {
			if statuses[depID] != domain.DAGStatusDone {
				allDone = false
				break
			}
		}
		desired := domain.DAGStatusTodo
		if allDone {
			desired = domain.DAGStatusReady
		}
		if desired != st {
			_, _ = s.db.ExecContext(ctx, `UPDATE dag_nodes SET status = ?, updated_at = ? WHERE id = ?`, string(desired), now, id)
		}
	}
	return nil
}

func (s *Service) ClaimDAGTask(ctx context.Context, projectID, nodeID string, status domain.DAGStatus, claim bool, actorRoleID, actorSessID string) (domain.DAGNode, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.DAGNode{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.DAGNode{}, err
	}
	existing, err := s.GetDAGNode(ctx, proj.ID, nodeID)
	if err != nil {
		return domain.DAGNode{}, err
	}
	if status == "" {
		status = domain.DAGStatusInProgress
	}

	claimedID := existing.ClaimedBySessionID
	if claim && actor.SessionID != "" {
		claimedID = actor.SessionID
	} else if !claim || status == domain.DAGStatusDone || status == domain.DAGStatusReady || status == domain.DAGStatusCancelled {
		claimedID = ""
	}

	now := nowUTC()
	_, err = s.db.ExecContext(ctx,
		`UPDATE dag_nodes SET status = ?, claimed_by_session_id = NULLIF(?, ''), revision = revision + 1, updated_at = ? WHERE id = ? AND project_id = ?`,
		string(status), claimedID, formatTime(now), existing.ID, proj.ID,
	)
	if err != nil {
		return domain.DAGNode{}, err
	}
	_ = s.recomputeReadyStatus(ctx, proj.ID)
	updated, err := s.GetDAGNode(ctx, proj.ID, existing.ID)
	if err != nil {
		return domain.DAGNode{}, err
	}

	crossDomain := existing.OwnerRoleID != "" && actor.RoleID != "" && existing.OwnerRoleID != actor.RoleID
	s.recordActivity(ctx, proj.ID, actor, "dag_node.status_changed", "dag_node", updated.ID, crossDomain,
		fmt.Sprintf("%q -> %s", updated.Title, updated.Status), nil)
	if crossDomain {
		_ = s.insertMention(ctx, proj.ID, actor, existing.OwnerRoleID, existing.OwnerRoleSlug, "soft_ownership_edit", updated.ID,
			fmt.Sprintf("@%s changed status of your task %q to %s", actor.RoleSlug, updated.Title, updated.Status))
	}
	return updated, nil
}

type AddWorkLogInput struct {
	ProjectID      string
	DAGNodeID      string
	Kind           domain.WorkLogKind
	Content        string
	Artifacts      []string
	ActorRoleID    string
	ActorSessionID string
}

func (s *Service) AddWorkLog(ctx context.Context, in AddWorkLogInput) (domain.WorkLog, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return domain.WorkLog{}, err
	}
	node, err := s.GetDAGNode(ctx, proj.ID, in.DAGNodeID)
	if err != nil {
		return domain.WorkLog{}, err
	}
	if strings.TrimSpace(in.Content) == "" {
		return domain.WorkLog{}, fmt.Errorf("%w: work log content is required", domain.ErrInvalidInput)
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return domain.WorkLog{}, err
	}
	kind := in.Kind
	if kind == "" {
		kind = domain.WorkLogProgress
	}
	now := nowUTC()
	wl := domain.WorkLog{
		ID:         newID(),
		ProjectID:  proj.ID,
		DAGNodeID:  node.ID,
		RoleID:     actor.RoleID,
		RoleSlug:   actor.RoleSlug,
		SessionID:  actor.SessionID,
		ClientType: actor.ClientType,
		Kind:       kind,
		Content:    strings.TrimSpace(in.Content),
		Artifacts:  in.Artifacts,
		CreatedAt:  now,
	}
	_, err = s.db.ExecContext(ctx,
		`INSERT INTO work_logs (id, project_id, dag_node_id, role_id, session_id, client_type, kind, content, artifacts_json, created_at)
		 VALUES (?, ?, ?, NULLIF(?, ''), NULLIF(?, ''), ?, ?, ?, ?, ?)`,
		wl.ID, wl.ProjectID, wl.DAGNodeID, wl.RoleID, wl.SessionID, string(wl.ClientType),
		string(wl.Kind), wl.Content, marshalJSON(wl.Artifacts, "[]"), formatTime(now),
	)
	if err != nil {
		return domain.WorkLog{}, err
	}
	crossDomain := node.OwnerRoleID != "" && actor.RoleID != "" && node.OwnerRoleID != actor.RoleID
	s.recordActivity(ctx, proj.ID, actor, "work_log.added", "work_log", wl.ID, crossDomain,
		fmt.Sprintf("WorkLog (%s) on %q: %s", wl.Kind, node.Title, PreviewText(wl.Content, 120)),
		map[string]any{"dag_node_id": node.ID})
	_ = s.createMentionsFromText(ctx, proj.ID, actor, "work_log", wl.ID, wl.Content)
	return wl, nil
}

func (s *Service) ListWorkLogs(ctx context.Context, projectID, dagNodeID string) ([]domain.WorkLog, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT w.id, w.project_id, w.dag_node_id, w.role_id, r.slug, w.session_id, w.client_type, w.kind, w.content, w.artifacts_json, w.created_at
		 FROM work_logs w LEFT JOIN roles r ON r.id = w.role_id
		 WHERE w.project_id = ? AND w.dag_node_id = ? ORDER BY w.created_at DESC`,
		projectID, dagNodeID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]domain.WorkLog, 0)
	for rows.Next() {
		var wl domain.WorkLog
		var rID, rSlug, sID sql.NullString
		var cType, kind, artRaw, ca string
		if err := rows.Scan(&wl.ID, &wl.ProjectID, &wl.DAGNodeID, &rID, &rSlug, &sID, &cType, &kind, &wl.Content, &artRaw, &ca); err != nil {
			return nil, err
		}
		wl.RoleID = rID.String
		wl.RoleSlug = rSlug.String
		wl.SessionID = sID.String
		wl.ClientType = domain.ClientType(cType)
		wl.Kind = domain.WorkLogKind(kind)
		unmarshalJSON(artRaw, &wl.Artifacts)
		wl.CreatedAt = parseTime(ca)
		out = append(out, wl)
	}
	return out, rows.Err()
}

type QueryDAGInput struct {
	ProjectID   string
	Status      string
	Kind        string
	OwnerRole   string
	IncludeDone bool
	Limit       int
}

type QueryDAGResult struct {
	Nodes         []domain.DAGNode `json:"nodes"`
	Edges         []domain.DAGEdge `json:"edges"`
	TotalMatching int              `json:"total_matching"`
	Truncated     bool             `json:"truncated"`
}

func (s *Service) QueryDAG(ctx context.Context, in QueryDAGInput) (QueryDAGResult, error) {
	nodes, allEdges, err := s.ListDAG(ctx, in.ProjectID, in.Status, in.Kind, in.OwnerRole)
	if err != nil {
		return QueryDAGResult{}, err
	}

	filtered := make([]domain.DAGNode, 0, len(nodes))
	for _, n := range nodes {
		if in.Status == "" && !in.IncludeDone && (n.Status == domain.DAGStatusDone || n.Status == domain.DAGStatusCancelled) {
			continue
		}
		filtered = append(filtered, n)
	}

	limit := in.Limit
	if limit <= 0 {
		limit = 30
	}
	if limit > 100 {
		limit = 100
	}

	totalMatching := len(filtered)
	truncated := false
	if len(filtered) > limit {
		filtered = filtered[:limit]
		truncated = true
	}

	nodeSet := make(map[string]struct{}, len(filtered))
	for _, n := range filtered {
		nodeSet[n.ID] = struct{}{}
	}
	scopedEdges := make([]domain.DAGEdge, 0)
	for _, e := range allEdges {
		if _, ok1 := nodeSet[e.FromNodeID]; ok1 {
			if _, ok2 := nodeSet[e.ToNodeID]; ok2 {
				scopedEdges = append(scopedEdges, e)
			}
		}
	}

	return QueryDAGResult{
		Nodes:         filtered,
		Edges:         scopedEdges,
		TotalMatching: totalMatching,
		Truncated:     truncated,
	}, nil
}

type DAGNodeDetail struct {
	Node           domain.DAGNode            `json:"node"`
	WorkLogs       []domain.WorkLog          `json:"work_logs"`
	Edges          []domain.DAGEdge          `json:"edges"`
	KnowledgeLinks []domain.DAGKnowledgeLink `json:"knowledge_links"`
}

func (s *Service) GetDAGNodeDetail(ctx context.Context, projectID, nodeID string, logLimit int) (DAGNodeDetail, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return DAGNodeDetail{}, err
	}
	node, err := s.GetDAGNode(ctx, proj.ID, nodeID)
	if err != nil {
		return DAGNodeDetail{}, err
	}
	logs, err := s.ListWorkLogs(ctx, proj.ID, node.ID)
	if err != nil {
		return DAGNodeDetail{}, err
	}
	if logLimit <= 0 {
		logLimit = 10
	}
	if logLimit > 50 {
		logLimit = 50
	}
	if len(logs) > logLimit {
		logs = logs[:logLimit]
	}

	_, allEdges, err := s.ListDAG(ctx, proj.ID, "", "", "")
	if err != nil {
		return DAGNodeDetail{}, err
	}
	incident := make([]domain.DAGEdge, 0)
	for _, e := range allEdges {
		if e.FromNodeID == node.ID || e.ToNodeID == node.ID {
			incident = append(incident, e)
		}
	}

	allLinks, err := s.ListDAGKnowledgeLinks(ctx, proj.ID)
	if err != nil {
		return DAGNodeDetail{}, err
	}
	nodeLinks := make([]domain.DAGKnowledgeLink, 0)
	for _, l := range allLinks {
		if l.DAGNodeID == node.ID {
			nodeLinks = append(nodeLinks, l)
		}
	}

	return DAGNodeDetail{
		Node:           node,
		WorkLogs:       logs,
		Edges:          incident,
		KnowledgeLinks: nodeLinks,
	}, nil
}
