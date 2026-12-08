package service

import (
	"context"
	"database/sql"
	"fmt"
	"strings"

	"dub-namattara/server/internal/domain"
)

type UpsertKnowledgeInput struct {
	ProjectID        string
	NodeID           string
	Mode             string // "create" | "update" | "supersede"
	Scope            domain.KnowledgeScope
	OwnerRole        string
	Kind             domain.KnowledgeKind
	Title            string
	Content          string
	Tags             []string
	ExpectedRevision int
	PromoteToProject bool
	ActorRoleID      string
	ActorSessionID   string
}

func (s *Service) UpsertKnowledgeNode(ctx context.Context, in UpsertKnowledgeInput) (domain.KnowledgeNode, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}

	mode := strings.ToLower(strings.TrimSpace(in.Mode))
	if mode == "" {
		if in.NodeID == "" {
			mode = "create"
		} else {
			mode = "update"
		}
	}

	var ownerRoleID string
	if strings.TrimSpace(in.OwnerRole) != "" {
		r, err := s.GetRole(ctx, proj.ID, in.OwnerRole)
		if err != nil {
			return domain.KnowledgeNode{}, err
		}
		ownerRoleID = r.ID
	} else {
		ownerRoleID = actor.RoleID
	}

	now := nowUTC()
	if mode == "create" {
		if strings.TrimSpace(in.Title) == "" || strings.TrimSpace(in.Content) == "" {
			return domain.KnowledgeNode{}, fmt.Errorf("%w: title and content are required", domain.ErrInvalidInput)
		}
		scope := in.Scope
		if scope == "" {
			scope = domain.ScopeProject
		}
		kind := in.Kind
		if kind == "" {
			kind = domain.KnowledgeFact
		}
		node := domain.KnowledgeNode{
			ID:          newID(),
			ProjectID:   proj.ID,
			Scope:       scope,
			OwnerRoleID: ownerRoleID,
			Kind:        kind,
			Title:       strings.TrimSpace(in.Title),
			Content:     strings.TrimSpace(in.Content),
			Tags:        in.Tags,
			Status:      domain.KnowledgeActive,
			Revision:    1,
			CreatedAt:   now,
			UpdatedAt:   now,
		}
		if err := s.insertKnowledgeNode(ctx, node); err != nil {
			return domain.KnowledgeNode{}, err
		}
		created, err := s.GetKnowledgeNode(ctx, proj.ID, node.ID)
		if err != nil {
			return domain.KnowledgeNode{}, err
		}
		s.recordActivity(ctx, proj.ID, actor, "knowledge.created", "knowledge_node", created.ID, false,
			fmt.Sprintf("Knowledge %q (%s/%s)", created.Title, created.Scope, created.Kind), nil)
		_ = s.createMentionsFromText(ctx, proj.ID, actor, "knowledge_node", created.ID, created.Content)
		return created, nil
	}

	existing, err := s.GetKnowledgeNode(ctx, proj.ID, in.NodeID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	if in.ExpectedRevision > 0 && existing.Revision != in.ExpectedRevision {
		return domain.KnowledgeNode{}, fmt.Errorf("%w: knowledge revision mismatch (expected %d, current %d)",
			domain.ErrConflict, in.ExpectedRevision, existing.Revision)
	}

	title := existing.Title
	if strings.TrimSpace(in.Title) != "" {
		title = strings.TrimSpace(in.Title)
	}
	content := existing.Content
	if strings.TrimSpace(in.Content) != "" {
		content = strings.TrimSpace(in.Content)
	}
	tags := existing.Tags
	if in.Tags != nil {
		tags = in.Tags
	}
	scope := existing.Scope
	if in.Scope != "" {
		scope = in.Scope
	}
	if in.PromoteToProject {
		scope = domain.ScopeProject
	}
	kind := existing.Kind
	if in.Kind != "" {
		kind = in.Kind
	}

	crossDomain := existing.OwnerRoleID != "" && actor.RoleID != "" && existing.OwnerRoleID != actor.RoleID

	if mode == "supersede" {
		_, err = s.db.ExecContext(ctx, `UPDATE knowledge_nodes SET status = 'superseded', updated_at = ? WHERE id = ?`, formatTime(now), existing.ID)
		if err != nil {
			return domain.KnowledgeNode{}, err
		}
		nextNode := domain.KnowledgeNode{
			ID:           newID(),
			ProjectID:    proj.ID,
			Scope:        scope,
			OwnerRoleID:  ownerRoleID,
			Kind:         kind,
			Title:        title,
			Content:      content,
			Tags:         tags,
			Status:       domain.KnowledgeActive,
			Revision:     1,
			SupersedesID: existing.ID,
			CreatedAt:    now,
			UpdatedAt:    now,
		}
		if err := s.insertKnowledgeNode(ctx, nextNode); err != nil {
			return domain.KnowledgeNode{}, err
		}
		_, _ = s.UpsertKnowledgeEdge(ctx, proj.ID, nextNode.ID, existing.ID, "supersedes", "superseded previous version", actor.RoleID, actor.SessionID)
		created, err := s.GetKnowledgeNode(ctx, proj.ID, nextNode.ID)
		if err != nil {
			return domain.KnowledgeNode{}, err
		}
		s.recordActivity(ctx, proj.ID, actor, "knowledge.superseded", "knowledge_node", created.ID, crossDomain,
			fmt.Sprintf("Superseded %q -> %q", existing.Title, created.Title), map[string]any{"supersedes_id": existing.ID})
		if crossDomain {
			_ = s.insertMention(ctx, proj.ID, actor, existing.OwnerRoleID, existing.OwnerRoleSlug, "soft_ownership_edit", created.ID,
				fmt.Sprintf("@%s superseded your knowledge node %q", actor.RoleSlug, existing.Title))
		}
		_ = s.createMentionsFromText(ctx, proj.ID, actor, "knowledge_node", created.ID, created.Content)
		return created, nil
	}

	_, err = s.db.ExecContext(ctx,
		`UPDATE knowledge_nodes SET scope = ?, kind = ?, title = ?, content = ?, tags_json = ?, revision = revision + 1, updated_at = ?
		 WHERE id = ? AND project_id = ?`,
		string(scope), string(kind), title, content, marshalJSON(tags, "[]"), formatTime(now), existing.ID, proj.ID,
	)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	_ = s.syncKnowledgeFTS(ctx, existing.ID, proj.ID, title, content, tags)

	updated, err := s.GetKnowledgeNode(ctx, proj.ID, existing.ID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	action := "knowledge.updated"
	if in.PromoteToProject && existing.Scope == domain.ScopeRole {
		action = "knowledge.promoted"
	}
	s.recordActivity(ctx, proj.ID, actor, action, "knowledge_node", updated.ID, crossDomain,
		fmt.Sprintf("Updated knowledge %q (rev %d)", updated.Title, updated.Revision), nil)
	if crossDomain {
		_ = s.insertMention(ctx, proj.ID, actor, existing.OwnerRoleID, existing.OwnerRoleSlug, "soft_ownership_edit", updated.ID,
			fmt.Sprintf("@%s updated your knowledge node %q", actor.RoleSlug, updated.Title))
	}
	if content != existing.Content {
		_ = s.createMentionsFromText(ctx, proj.ID, actor, "knowledge_node", updated.ID, updated.Content)
	}
	return updated, nil
}

func (s *Service) insertKnowledgeNode(ctx context.Context, n domain.KnowledgeNode) error {
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO knowledge_nodes (id, project_id, scope, owner_role_id, kind, title, content, tags_json, status, revision, supersedes_id, created_at, updated_at)
		 VALUES (?, ?, ?, NULLIF(?, ''), ?, ?, ?, ?, ?, ?, NULLIF(?, ''), ?, ?)`,
		n.ID, n.ProjectID, string(n.Scope), n.OwnerRoleID, string(n.Kind), n.Title, n.Content,
		marshalJSON(n.Tags, "[]"), string(n.Status), n.Revision, n.SupersedesID, formatTime(n.CreatedAt), formatTime(n.UpdatedAt),
	)
	if err != nil {
		return err
	}
	return s.syncKnowledgeFTS(ctx, n.ID, n.ProjectID, n.Title, n.Content, n.Tags)
}

func (s *Service) syncKnowledgeFTS(ctx context.Context, nodeID, projectID, title, content string, tags []string) error {
	_, _ = s.db.ExecContext(ctx, `DELETE FROM knowledge_fts WHERE node_id = ?`, nodeID)
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO knowledge_fts (node_id, project_id, title, content, tags) VALUES (?, ?, ?, ?, ?)`,
		nodeID, projectID, title, content, strings.Join(tags, " "),
	)
	return err
}

func (s *Service) GetKnowledgeNode(ctx context.Context, projectID, nodeID string) (domain.KnowledgeNode, error) {
	var n domain.KnowledgeNode
	var scope, kind, status, tagsRaw, ca, ua string
	var ownerID, ownerSlug, supID, verAt, verBy sql.NullString
	err := s.db.QueryRowContext(ctx,
		`SELECT k.id, k.project_id, k.scope, k.owner_role_id, r.slug, k.kind, k.title, k.content, k.tags_json,
		        k.status, k.revision, k.supersedes_id, k.verified_at, k.verified_by_role_id, k.created_at, k.updated_at
		 FROM knowledge_nodes k LEFT JOIN roles r ON r.id = k.owner_role_id
		 WHERE k.project_id = ? AND k.id = ?`,
		projectID, nodeID,
	).Scan(&n.ID, &n.ProjectID, &scope, &ownerID, &ownerSlug, &kind, &n.Title, &n.Content, &tagsRaw,
		&status, &n.Revision, &supID, &verAt, &verBy, &ca, &ua)
	if err == sql.ErrNoRows {
		return domain.KnowledgeNode{}, fmt.Errorf("%w: knowledge node %s", domain.ErrNotFound, nodeID)
	}
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	n.Scope = domain.KnowledgeScope(scope)
	n.OwnerRoleID = ownerID.String
	n.OwnerRoleSlug = ownerSlug.String
	n.Kind = domain.KnowledgeKind(kind)
	unmarshalJSON(tagsRaw, &n.Tags)
	n.Status = domain.KnowledgeStatus(status)
	n.SupersedesID = supID.String
	if verAt.Valid && verAt.String != "" {
		t := parseTime(verAt.String)
		n.VerifiedAt = &t
	}
	n.VerifiedByRoleID = verBy.String
	n.CreatedAt = parseTime(ca)
	n.UpdatedAt = parseTime(ua)
	return n, nil
}

func (s *Service) MarkKnowledgeStatus(ctx context.Context, projectID, nodeID, action, actorRoleID, actorSessID string) (domain.KnowledgeNode, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	existing, err := s.GetKnowledgeNode(ctx, proj.ID, nodeID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	now := nowUTC()
	switch strings.ToLower(strings.TrimSpace(action)) {
	case "stale":
		_, err = s.db.ExecContext(ctx, `UPDATE knowledge_nodes SET status = 'stale', updated_at = ? WHERE id = ?`, formatTime(now), existing.ID)
	case "verify", "active":
		_, err = s.db.ExecContext(ctx,
			`UPDATE knowledge_nodes SET status = 'active', verified_at = ?, verified_by_role_id = NULLIF(?, ''), updated_at = ? WHERE id = ?`,
			formatTime(now), actor.RoleID, formatTime(now), existing.ID)
	default:
		return domain.KnowledgeNode{}, fmt.Errorf("%w: status action must be stale or verify", domain.ErrInvalidInput)
	}
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	updated, err := s.GetKnowledgeNode(ctx, proj.ID, existing.ID)
	if err != nil {
		return domain.KnowledgeNode{}, err
	}
	s.recordActivity(ctx, proj.ID, actor, "knowledge.status_"+action, "knowledge_node", updated.ID, false,
		fmt.Sprintf("Knowledge %q marked %s", updated.Title, updated.Status), nil)
	return updated, nil
}

type SearchKnowledgeInput struct {
	ProjectID           string
	Query               string
	Scope               string
	OwnerRole           string
	Kind                string
	Status              string
	Tag                 string
	Limit               int
	ExcludeSuperseded   bool
	EdgesForMatchedOnly bool
}

func sanitizeFTSQuery(q string) string {
	fields := strings.Fields(q)
	if len(fields) == 0 {
		return ""
	}
	parts := make([]string, 0, len(fields))
	for _, f := range fields {
		cleaned := strings.Map(func(r rune) rune {
			if r == '"' || r == '*' || r == '(' || r == ')' || r == ':' {
				return -1
			}
			return r
		}, f)
		if cleaned != "" {
			parts = append(parts, `"`+cleaned+`"*`)
		}
	}
	return strings.Join(parts, " ")
}

func (s *Service) SearchKnowledge(ctx context.Context, in SearchKnowledgeInput) ([]domain.KnowledgeNode, []domain.KnowledgeEdge, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return nil, nil, err
	}
	limit := in.Limit
	if limit <= 0 || limit > 200 {
		limit = 50
	}

	var args []any
	var sb strings.Builder
	sb.WriteString(`SELECT k.id, k.project_id, k.scope, k.owner_role_id, r.slug, k.kind, k.title, k.content, k.tags_json,
	                       k.status, k.revision, k.supersedes_id, k.verified_at, k.verified_by_role_id, k.created_at, k.updated_at
	                FROM knowledge_nodes k LEFT JOIN roles r ON r.id = k.owner_role_id `)

	fts := sanitizeFTSQuery(in.Query)
	if fts != "" {
		sb.WriteString(`JOIN knowledge_fts ON knowledge_fts.node_id = k.id WHERE k.project_id = ? AND knowledge_fts MATCH ? `)
		args = append(args, proj.ID, fts)
	} else {
		sb.WriteString(`WHERE k.project_id = ? `)
		args = append(args, proj.ID)
	}

	if in.Scope != "" {
		sb.WriteString(`AND k.scope = ? `)
		args = append(args, in.Scope)
	}
	if in.OwnerRole != "" {
		r, err := s.GetRole(ctx, proj.ID, in.OwnerRole)
		if err != nil {
			return nil, nil, err
		}
		sb.WriteString(`AND k.owner_role_id = ? `)
		args = append(args, r.ID)
	}
	if in.Kind != "" {
		sb.WriteString(`AND k.kind = ? `)
		args = append(args, in.Kind)
	}
	if in.Status != "" {
		sb.WriteString(`AND k.status = ? `)
		args = append(args, in.Status)
	} else if in.ExcludeSuperseded {
		sb.WriteString(`AND k.status != 'superseded' `)
	}
	if in.Tag != "" {
		sb.WriteString(`AND k.tags_json LIKE ? `)
		args = append(args, `%"`+in.Tag+`"%`)
	}
	if fts != "" {
		sb.WriteString(`ORDER BY bm25(knowledge_fts), k.updated_at DESC LIMIT ?`)
	} else {
		sb.WriteString(`ORDER BY k.updated_at DESC LIMIT ?`)
	}
	args = append(args, limit)

	rows, err := s.db.QueryContext(ctx, sb.String(), args...)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	nodes := make([]domain.KnowledgeNode, 0)
	for rows.Next() {
		var n domain.KnowledgeNode
		var scope, kind, status, tagsRaw, ca, ua string
		var ownerID, ownerSlug, supID, verAt, verBy sql.NullString
		if err := rows.Scan(&n.ID, &n.ProjectID, &scope, &ownerID, &ownerSlug, &kind, &n.Title, &n.Content, &tagsRaw,
			&status, &n.Revision, &supID, &verAt, &verBy, &ca, &ua); err != nil {
			return nil, nil, err
		}
		n.Scope = domain.KnowledgeScope(scope)
		n.OwnerRoleID = ownerID.String
		n.OwnerRoleSlug = ownerSlug.String
		n.Kind = domain.KnowledgeKind(kind)
		unmarshalJSON(tagsRaw, &n.Tags)
		n.Status = domain.KnowledgeStatus(status)
		n.SupersedesID = supID.String
		if verAt.Valid && verAt.String != "" {
			t := parseTime(verAt.String)
			n.VerifiedAt = &t
		}
		n.VerifiedByRoleID = verBy.String
		n.CreatedAt = parseTime(ca)
		n.UpdatedAt = parseTime(ua)
		nodes = append(nodes, n)
	}
	if err := rows.Err(); err != nil {
		return nil, nil, err
	}

	eRows, err := s.db.QueryContext(ctx,
		`SELECT id, project_id, from_id, to_id, relation, note, created_at FROM knowledge_edges WHERE project_id = ?`,
		proj.ID,
	)
	if err != nil {
		return nil, nil, err
	}
	defer eRows.Close()
	matchedSet := make(map[string]struct{}, len(nodes))
	if in.EdgesForMatchedOnly {
		for _, n := range nodes {
			matchedSet[n.ID] = struct{}{}
		}
	}
	edges := make([]domain.KnowledgeEdge, 0)
	for eRows.Next() {
		var e domain.KnowledgeEdge
		var ca string
		if err := eRows.Scan(&e.ID, &e.ProjectID, &e.FromID, &e.ToID, &e.Relation, &e.Note, &ca); err != nil {
			return nil, nil, err
		}
		if in.EdgesForMatchedOnly {
			if _, ok1 := matchedSet[e.FromID]; !ok1 {
				continue
			}
			if _, ok2 := matchedSet[e.ToID]; !ok2 {
				continue
			}
		}
		e.CreatedAt = parseTime(ca)
		edges = append(edges, e)
	}
	return nodes, edges, eRows.Err()
}

func (s *Service) UpsertKnowledgeEdge(ctx context.Context, projectID, fromID, toID, relation, note, actorRoleID, actorSessID string) (domain.KnowledgeEdge, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.KnowledgeEdge{}, err
	}
	if _, err := s.GetKnowledgeNode(ctx, proj.ID, fromID); err != nil {
		return domain.KnowledgeEdge{}, err
	}
	if _, err := s.GetKnowledgeNode(ctx, proj.ID, toID); err != nil {
		return domain.KnowledgeEdge{}, err
	}
	if strings.TrimSpace(relation) == "" {
		relation = "relates_to"
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.KnowledgeEdge{}, err
	}

	edge := domain.KnowledgeEdge{
		ID:        newID(),
		ProjectID: proj.ID,
		FromID:    fromID,
		ToID:      toID,
		Relation:  strings.TrimSpace(relation),
		Note:      strings.TrimSpace(note),
		CreatedAt: nowUTC(),
	}
	_, err = s.db.ExecContext(ctx,
		`INSERT INTO knowledge_edges (id, project_id, from_id, to_id, relation, note, created_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(from_id, to_id, relation) DO UPDATE SET note = excluded.note`,
		edge.ID, edge.ProjectID, edge.FromID, edge.ToID, edge.Relation, edge.Note, formatTime(edge.CreatedAt),
	)
	if err != nil {
		return domain.KnowledgeEdge{}, err
	}
	s.recordActivity(ctx, proj.ID, actor, "knowledge_edge.upserted", "knowledge_edge", edge.ID, false,
		fmt.Sprintf("Knowledge edge (%s)", edge.Relation), map[string]any{"from_id": fromID, "to_id": toID})
	return edge, nil
}

func (s *Service) LinkDAGKnowledge(ctx context.Context, projectID, dagNodeID, knowledgeNodeID, relation, actorRoleID, actorSessID string) (domain.DAGKnowledgeLink, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.DAGKnowledgeLink{}, err
	}
	if _, err := s.GetDAGNode(ctx, proj.ID, dagNodeID); err != nil {
		return domain.DAGKnowledgeLink{}, err
	}
	if _, err := s.GetKnowledgeNode(ctx, proj.ID, knowledgeNodeID); err != nil {
		return domain.DAGKnowledgeLink{}, err
	}
	if strings.TrimSpace(relation) == "" {
		relation = "references"
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.DAGKnowledgeLink{}, err
	}
	link := domain.DAGKnowledgeLink{
		ID:              newID(),
		ProjectID:       proj.ID,
		DAGNodeID:       dagNodeID,
		KnowledgeNodeID: knowledgeNodeID,
		Relation:        strings.TrimSpace(relation),
		CreatedAt:       nowUTC(),
	}
	_, err = s.db.ExecContext(ctx,
		`INSERT OR IGNORE INTO dag_knowledge_links (id, project_id, dag_node_id, knowledge_node_id, relation, created_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		link.ID, link.ProjectID, link.DAGNodeID, link.KnowledgeNodeID, link.Relation, formatTime(link.CreatedAt),
	)
	if err != nil {
		return domain.DAGKnowledgeLink{}, err
	}
	s.recordActivity(ctx, proj.ID, actor, "dag_knowledge.linked", "dag_knowledge_link", link.ID, false,
		fmt.Sprintf("Linked DAG node to knowledge (%s)", link.Relation), nil)
	return link, nil
}

func (s *Service) GetKnowledgeSubgraph(ctx context.Context, projectID, rootID string, depth, maxNodes int) ([]domain.KnowledgeNode, []domain.KnowledgeEdge, []domain.DAGKnowledgeLink, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, nil, nil, err
	}
	root, err := s.GetKnowledgeNode(ctx, proj.ID, rootID)
	if err != nil {
		return nil, nil, nil, err
	}
	if depth <= 0 {
		depth = 1
	}
	if depth > 3 {
		depth = 3
	}
	if maxNodes <= 0 {
		maxNodes = 25
	}
	if maxNodes > 100 {
		maxNodes = 100
	}

	_, allEdges, err := s.SearchKnowledge(ctx, SearchKnowledgeInput{ProjectID: proj.ID, Limit: 200})
	if err != nil {
		return nil, nil, nil, err
	}

	visited := map[string]bool{root.ID: true}
	frontier := []string{root.ID}

	for d := 0; d < depth && len(frontier) > 0 && len(visited) < maxNodes; d++ {
		var nextFrontier []string
		frontierSet := map[string]bool{}
		for _, id := range frontier {
			frontierSet[id] = true
		}
		for _, e := range allEdges {
			if len(visited) >= maxNodes {
				break
			}
			if frontierSet[e.FromID] || frontierSet[e.ToID] {
				if !visited[e.FromID] {
					visited[e.FromID] = true
					nextFrontier = append(nextFrontier, e.FromID)
					if len(visited) >= maxNodes {
						break
					}
				}
				if !visited[e.ToID] {
					visited[e.ToID] = true
					nextFrontier = append(nextFrontier, e.ToID)
				}
			}
		}
		frontier = nextFrontier
	}

	subEdges := make([]domain.KnowledgeEdge, 0)
	for _, e := range allEdges {
		if visited[e.FromID] && visited[e.ToID] {
			subEdges = append(subEdges, e)
		}
	}

	nodes := make([]domain.KnowledgeNode, 0, len(visited))
	for id := range visited {
		if n, err := s.GetKnowledgeNode(ctx, proj.ID, id); err == nil {
			nodes = append(nodes, n)
		}
	}

	lRows, err := s.db.QueryContext(ctx,
		`SELECT id, project_id, dag_node_id, knowledge_node_id, relation, created_at FROM dag_knowledge_links WHERE project_id = ?`,
		proj.ID,
	)
	if err != nil {
		return nil, nil, nil, err
	}
	defer lRows.Close()
	links := make([]domain.DAGKnowledgeLink, 0)
	for lRows.Next() {
		var l domain.DAGKnowledgeLink
		var ca string
		if err := lRows.Scan(&l.ID, &l.ProjectID, &l.DAGNodeID, &l.KnowledgeNodeID, &l.Relation, &ca); err != nil {
			return nil, nil, nil, err
		}
		if visited[l.KnowledgeNodeID] {
			l.CreatedAt = parseTime(ca)
			links = append(links, l)
		}
	}
	return nodes, subEdges, links, lRows.Err()
}

func (s *Service) GetKnowledgeHistory(ctx context.Context, projectID, nodeID string) ([]domain.KnowledgeNode, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, err
	}
	curr, err := s.GetKnowledgeNode(ctx, proj.ID, nodeID)
	if err != nil {
		return nil, err
	}

	// Walk backwards to oldest ancestor
	seen := map[string]bool{curr.ID: true}
	var chain []domain.KnowledgeNode
	walk := curr
	for walk.SupersedesID != "" && !seen[walk.SupersedesID] {
		prev, err := s.GetKnowledgeNode(ctx, proj.ID, walk.SupersedesID)
		if err != nil {
			break
		}
		seen[prev.ID] = true
		chain = append(chain, prev)
		walk = prev
	}
	// Reverse ancestors so oldest comes first
	for i, j := 0, len(chain)-1; i < j; i, j = i+1, j-1 {
		chain[i], chain[j] = chain[j], chain[i]
	}
	chain = append(chain, curr)

	// Walk forward to newer superseding versions
	headID := curr.ID
	for {
		var nextID string
		err := s.db.QueryRowContext(ctx,
			`SELECT id FROM knowledge_nodes WHERE project_id = ? AND supersedes_id = ? LIMIT 1`,
			proj.ID, headID,
		).Scan(&nextID)
		if err != nil || seen[nextID] {
			break
		}
		nxt, err := s.GetKnowledgeNode(ctx, proj.ID, nextID)
		if err != nil {
			break
		}
		seen[nxt.ID] = true
		chain = append(chain, nxt)
		headID = nxt.ID
	}
	return chain, nil
}

func (s *Service) ListDAGKnowledgeLinks(ctx context.Context, projectID string) ([]domain.DAGKnowledgeLink, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, err
	}
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, project_id, dag_node_id, knowledge_node_id, relation, created_at FROM dag_knowledge_links WHERE project_id = ? ORDER BY created_at DESC`,
		proj.ID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	links := make([]domain.DAGKnowledgeLink, 0)
	for rows.Next() {
		var l domain.DAGKnowledgeLink
		var ca string
		if err := rows.Scan(&l.ID, &l.ProjectID, &l.DAGNodeID, &l.KnowledgeNodeID, &l.Relation, &ca); err != nil {
			return nil, err
		}
		l.CreatedAt = parseTime(ca)
		links = append(links, l)
	}
	return links, rows.Err()
}
