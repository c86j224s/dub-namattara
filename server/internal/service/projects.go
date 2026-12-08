package service

import (
	"context"
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"dub-namattara/server/internal/domain"
)

type CreateProjectInput struct {
	Slug        string `json:"slug"`
	Name        string `json:"name"`
	Description string `json:"description"`
	RootPath    string `json:"root_path,omitempty"`
}

func normalizeRootPath(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return ""
	}
	if trimmed == "~" || strings.HasPrefix(trimmed, "~/") {
		if home, err := os.UserHomeDir(); err == nil && home != "" {
			if trimmed == "~" {
				trimmed = home
			} else {
				trimmed = filepath.Join(home, trimmed[2:])
			}
		}
	}
	return filepath.Clean(trimmed)
}

func (s *Service) CreateProject(ctx context.Context, in CreateProjectInput) (domain.Project, domain.Role, error) {
	slug := normalizeSlug(in.Slug)
	if slug == "" {
		slug = normalizeSlug(in.Name)
	}
	name := strings.TrimSpace(in.Name)
	if name == "" {
		name = slug
	}
	if slug == "" {
		return domain.Project{}, domain.Role{}, fmt.Errorf("%w: project slug or name is required", domain.ErrInvalidInput)
	}

	now := nowUTC()
	proj := domain.Project{
		ID:          newID(),
		Slug:        slug,
		Name:        name,
		Description: strings.TrimSpace(in.Description),
		RootPath:    normalizeRootPath(in.RootPath),
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	humanRole := domain.Role{
		ID:          newID(),
		ProjectID:   proj.ID,
		Slug:        "human",
		Name:        "Human Operator",
		Description: "Project owner / human participant",
		Scope:       domain.RoleScope{Tags: []string{"oversight", "decisions"}},
		IsHuman:     true,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	chiefRole := domain.Role{
		ID:          newID(),
		ProjectID:   proj.ID,
		Slug:        "chief",
		Name:        "Chief of Staff",
		Description: "Outer-loop coordinator & human delegate — works interactively via Claude Code/Codex CLI or autonomously in Autopilot mode",
		Scope:       domain.RoleScope{Tags: []string{"orchestration", "knowledge", "delegation"}},
		IsHuman:     false,
		CreatedAt:   now,
		UpdatedAt:   now,
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return domain.Project{}, domain.Role{}, err
	}
	defer func() { _ = tx.Rollback() }()

	_, err = tx.ExecContext(ctx,
		`INSERT INTO projects (id, slug, name, description, autopilot, root_path, created_at, updated_at) VALUES (?, ?, ?, ?, 0, ?, ?, ?)`,
		proj.ID, proj.Slug, proj.Name, proj.Description, proj.RootPath, formatTime(now), formatTime(now),
	)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return domain.Project{}, domain.Role{}, fmt.Errorf("%w: project slug %q already exists", domain.ErrConflict, proj.Slug)
		}
		return domain.Project{}, domain.Role{}, err
	}

	_, err = tx.ExecContext(ctx,
		`INSERT INTO roles (id, project_id, slug, name, description, scope_json, is_human, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)`,
		humanRole.ID, humanRole.ProjectID, humanRole.Slug, humanRole.Name, humanRole.Description,
		marshalJSON(humanRole.Scope, "{}"), formatTime(now), formatTime(now),
	)
	if err != nil {
		return domain.Project{}, domain.Role{}, err
	}

	_, err = tx.ExecContext(ctx,
		`INSERT INTO roles (id, project_id, slug, name, description, scope_json, is_human, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?)`,
		chiefRole.ID, chiefRole.ProjectID, chiefRole.Slug, chiefRole.Name, chiefRole.Description,
		marshalJSON(chiefRole.Scope, "{}"), formatTime(now), formatTime(now),
	)
	if err != nil {
		return domain.Project{}, domain.Role{}, err
	}

	if err := tx.Commit(); err != nil {
		return domain.Project{}, domain.Role{}, err
	}

	s.recordActivity(ctx, proj.ID, Actor{RoleID: humanRole.ID, RoleSlug: humanRole.Slug, ClientType: domain.ClientHuman},
		"project.created", "project", proj.ID, false, fmt.Sprintf("Project %q created", proj.Name), nil)

	return proj, humanRole, nil
}

func (s *Service) ListProjects(ctx context.Context) ([]domain.Project, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, slug, name, description, autopilot, root_path, created_at, updated_at FROM projects ORDER BY created_at DESC`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]domain.Project, 0)
	for rows.Next() {
		var p domain.Project
		var autopilotInt int
		var ca, ua string
		if err := rows.Scan(&p.ID, &p.Slug, &p.Name, &p.Description, &autopilotInt, &p.RootPath, &ca, &ua); err != nil {
			return nil, err
		}
		p.Autopilot = autopilotInt == 1
		p.CreatedAt = parseTime(ca)
		p.UpdatedAt = parseTime(ua)
		out = append(out, p)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(out) == 0 {
		return out, nil
	}

	idxByID := make(map[string]int, len(out))
	for i := range out {
		idxByID[out[i].ID] = i
	}

	sessRows, err := s.db.QueryContext(ctx,
		`SELECT a.project_id, r.slug, COUNT(*)
		 FROM agent_sessions a
		 JOIN roles r ON r.id = a.role_id
		 WHERE a.status = 'active'
		 GROUP BY a.project_id, r.id, r.slug
		 ORDER BY a.project_id, r.slug`,
	)
	if err != nil {
		return nil, err
	}
	defer sessRows.Close()
	for sessRows.Next() {
		var pid, slug string
		var cnt int
		if err := sessRows.Scan(&pid, &slug, &cnt); err != nil {
			return nil, err
		}
		if idx, ok := idxByID[pid]; ok {
			out[idx].ActiveRoles++
			out[idx].ActiveSessions += cnt
			out[idx].ConnectedRoleSlugs = append(out[idx].ConnectedRoleSlugs, slug)
		}
	}
	if err := sessRows.Err(); err != nil {
		return nil, err
	}

	mentionRows, err := s.db.QueryContext(ctx,
		`SELECT m.project_id, COUNT(*)
		 FROM mentions m
		 JOIN roles r ON r.id = m.target_role_id
		 WHERE m.status = 'unread' AND r.is_human = 1
		 GROUP BY m.project_id`,
	)
	if err != nil {
		return nil, err
	}
	defer mentionRows.Close()
	for mentionRows.Next() {
		var pid string
		var cnt int
		if err := mentionRows.Scan(&pid, &cnt); err != nil {
			return nil, err
		}
		if idx, ok := idxByID[pid]; ok {
			out[idx].HumanUnread = cnt
		}
	}
	if err := mentionRows.Err(); err != nil {
		return nil, err
	}

	return out, nil
}

func (s *Service) ResolveProject(ctx context.Context, idOrSlug string) (domain.Project, error) {
	key := strings.TrimSpace(idOrSlug)
	if key == "" {
		return domain.Project{}, fmt.Errorf("%w: project identifier is required", domain.ErrInvalidInput)
	}
	var p domain.Project
	var autopilotInt int
	var ca, ua string
	err := s.db.QueryRowContext(ctx,
		`SELECT id, slug, name, description, autopilot, root_path, created_at, updated_at FROM projects WHERE id = ? OR slug = ?`,
		key, normalizeSlug(key),
	).Scan(&p.ID, &p.Slug, &p.Name, &p.Description, &autopilotInt, &p.RootPath, &ca, &ua)
	if err == sql.ErrNoRows {
		return domain.Project{}, fmt.Errorf("%w: project %q", domain.ErrNotFound, idOrSlug)
	}
	if err != nil {
		return domain.Project{}, err
	}
	p.Autopilot = autopilotInt == 1
	p.CreatedAt = parseTime(ca)
	p.UpdatedAt = parseTime(ua)
	return p, nil
}

func (s *Service) SetProjectAutopilot(ctx context.Context, projectID string, autopilot bool, actorRoleID, actorSessID string) (domain.Project, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.Project{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.Project{}, err
	}
	autoInt := 0
	if autopilot {
		autoInt = 1
	}
	now := nowUTC()
	if _, err := s.db.ExecContext(ctx,
		`UPDATE projects SET autopilot = ?, updated_at = ? WHERE id = ?`,
		autoInt, formatTime(now), proj.ID,
	); err != nil {
		return domain.Project{}, err
	}
	proj.Autopilot = autopilot
	proj.UpdatedAt = now

	s.recordActivity(ctx, proj.ID, actor, "project.autopilot_changed", "project", proj.ID, false,
		fmt.Sprintf("Project autopilot set to %v", autopilot), map[string]any{"autopilot": autopilot})
	return proj, nil
}

func (s *Service) SetProjectRootPath(ctx context.Context, projectID, rootPath, actorRoleID, actorSessID string) (domain.Project, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.Project{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.Project{}, err
	}
	cleaned := normalizeRootPath(rootPath)
	now := nowUTC()
	if _, err := s.db.ExecContext(ctx,
		`UPDATE projects SET root_path = ?, updated_at = ? WHERE id = ?`,
		cleaned, formatTime(now), proj.ID,
	); err != nil {
		return domain.Project{}, err
	}
	proj.RootPath = cleaned
	proj.UpdatedAt = now

	s.recordActivity(ctx, proj.ID, actor, "project.root_path_changed", "project", proj.ID, false,
		fmt.Sprintf("Project root path set to %q", cleaned), map[string]any{"root_path": cleaned})
	return proj, nil
}

func (s *Service) GetWorkspaceOverview(ctx context.Context, projectID string) (domain.WorkspaceOverview, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.WorkspaceOverview{}, err
	}
	roles, err := s.ListRoles(ctx, proj.ID)
	if err != nil {
		return domain.WorkspaceOverview{}, err
	}
	posts, err := s.ListBlackboardPosts(ctx, proj.ID, true, 10)
	if err != nil {
		return domain.WorkspaceOverview{}, err
	}
	nodes, _, err := s.ListDAG(ctx, proj.ID, "", "", "")
	if err != nil {
		return domain.WorkspaceOverview{}, err
	}
	stats := map[string]int{
		"todo": 0, "ready": 0, "in_progress": 0, "blocked": 0, "done": 0, "cancelled": 0,
	}
	readyNodes := make([]domain.DAGNode, 0)
	inProgNodes := make([]domain.DAGNode, 0)
	for _, n := range nodes {
		stats[string(n.Status)]++
		switch n.Status {
		case domain.DAGStatusReady:
			readyNodes = append(readyNodes, n)
		case domain.DAGStatusInProgress:
			inProgNodes = append(inProgNodes, n)
		}
	}

	var kCount, staleCount, unreadCount int
	_ = s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM knowledge_nodes WHERE project_id = ? AND status != 'superseded'`, proj.ID).Scan(&kCount)
	_ = s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM knowledge_nodes WHERE project_id = ? AND status = 'stale'`, proj.ID).Scan(&staleCount)
	_ = s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM mentions WHERE project_id = ? AND status = 'unread'`, proj.ID).Scan(&unreadCount)

	return domain.WorkspaceOverview{
		Project:         proj,
		Roles:           roles,
		PinnedPosts:     posts,
		DAGStats:        stats,
		ReadyNodes:      readyNodes,
		InProgressNodes: inProgNodes,
		KnowledgeCount:  kCount,
		StaleCount:      staleCount,
		UnreadMentions:  unreadCount,
	}, nil
}
