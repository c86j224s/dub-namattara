package service

import (
	"context"
	"database/sql"
	"fmt"
	"strings"

	"dub-namattara/server/internal/domain"
)

type UpsertRoleInput struct {
	ProjectID   string
	RoleID      string
	Slug        string
	Name        string
	Description string
	Scope       domain.RoleScope
	Launcher    *domain.RoleLauncher
	ActorRoleID string
	ActorSessID string
}

func (s *Service) UpsertRole(ctx context.Context, in UpsertRoleInput) (domain.Role, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return domain.Role{}, err
	}
	slug := normalizeSlug(in.Slug)
	name := strings.TrimSpace(in.Name)
	if slug == "" && name != "" {
		slug = normalizeSlug(name)
	}
	if name == "" {
		name = slug
	}
	if slug == "" && in.RoleID == "" {
		return domain.Role{}, fmt.Errorf("%w: role slug is required", domain.ErrInvalidInput)
	}

	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessID)
	if err != nil {
		return domain.Role{}, err
	}

	now := nowUTC()
	var existingID string
	if in.RoleID != "" {
		err = s.db.QueryRowContext(ctx, `SELECT id FROM roles WHERE id = ? AND project_id = ?`, in.RoleID, proj.ID).Scan(&existingID)
		if err == sql.ErrNoRows {
			return domain.Role{}, fmt.Errorf("%w: role %s", domain.ErrNotFound, in.RoleID)
		}
		if err != nil {
			return domain.Role{}, err
		}
	} else {
		_ = s.db.QueryRowContext(ctx, `SELECT id FROM roles WHERE project_id = ? AND slug = ?`, proj.ID, slug).Scan(&existingID)
	}

	if existingID != "" {
		if in.Launcher != nil {
			if name != "" {
				_, err = s.db.ExecContext(ctx,
					`UPDATE roles SET name = ?, description = ?, scope_json = ?, launcher_json = ?, updated_at = ? WHERE id = ?`,
					name, strings.TrimSpace(in.Description), marshalJSON(in.Scope, "{}"), marshalJSON(*in.Launcher, "{}"), formatTime(now), existingID,
				)
			} else {
				_, err = s.db.ExecContext(ctx,
					`UPDATE roles SET description = ?, scope_json = ?, launcher_json = ?, updated_at = ? WHERE id = ?`,
					strings.TrimSpace(in.Description), marshalJSON(in.Scope, "{}"), marshalJSON(*in.Launcher, "{}"), formatTime(now), existingID,
				)
			}
		} else if name != "" {
			_, err = s.db.ExecContext(ctx,
				`UPDATE roles SET name = ?, description = ?, scope_json = ?, updated_at = ? WHERE id = ?`,
				name, strings.TrimSpace(in.Description), marshalJSON(in.Scope, "{}"), formatTime(now), existingID,
			)
		} else {
			_, err = s.db.ExecContext(ctx,
				`UPDATE roles SET description = ?, scope_json = ?, updated_at = ? WHERE id = ?`,
				strings.TrimSpace(in.Description), marshalJSON(in.Scope, "{}"), formatTime(now), existingID,
			)
		}
		if err != nil {
			return domain.Role{}, err
		}
		role, err := s.GetRole(ctx, proj.ID, existingID)
		if err != nil {
			return domain.Role{}, err
		}
		s.recordActivity(ctx, proj.ID, actor, "role.updated", "role", role.ID, false,
			fmt.Sprintf("Role @%s updated", role.Slug), nil)
		return role, nil
	}

	var launcher domain.RoleLauncher
	if in.Launcher != nil {
		launcher = *in.Launcher
	}
	role := domain.Role{
		ID:          newID(),
		ProjectID:   proj.ID,
		Slug:        slug,
		Name:        name,
		Description: strings.TrimSpace(in.Description),
		Scope:       in.Scope,
		Launcher:    launcher,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	_, err = s.db.ExecContext(ctx,
		`INSERT INTO roles (id, project_id, slug, name, description, scope_json, launcher_json, is_human, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?)`,
		role.ID, role.ProjectID, role.Slug, role.Name, role.Description,
		marshalJSON(role.Scope, "{}"), marshalJSON(role.Launcher, "{}"), formatTime(now), formatTime(now),
	)
	if err != nil {
		return domain.Role{}, err
	}
	s.recordActivity(ctx, proj.ID, actor, "role.created", "role", role.ID, false,
		fmt.Sprintf("Role @%s created", role.Slug), nil)
	return role, nil
}

func (s *Service) GetRole(ctx context.Context, projectID, idOrSlug string) (domain.Role, error) {
	var r domain.Role
	var scopeRaw, launcherRaw, ca, ua string
	var isHuman int
	err := s.db.QueryRowContext(ctx,
		`SELECT id, project_id, slug, name, description, scope_json, launcher_json, is_human, created_at, updated_at
		 FROM roles WHERE project_id = ? AND (id = ? OR slug = ?)`,
		projectID, idOrSlug, normalizeSlug(idOrSlug),
	).Scan(&r.ID, &r.ProjectID, &r.Slug, &r.Name, &r.Description, &scopeRaw, &launcherRaw, &isHuman, &ca, &ua)
	if err == sql.ErrNoRows {
		return domain.Role{}, fmt.Errorf("%w: role %q", domain.ErrNotFound, idOrSlug)
	}
	if err != nil {
		return domain.Role{}, err
	}
	r.IsHuman = isHuman == 1
	r.CreatedAt = parseTime(ca)
	r.UpdatedAt = parseTime(ua)
	unmarshalJSON(scopeRaw, &r.Scope)
	unmarshalJSON(launcherRaw, &r.Launcher)
	sessions, err := s.ListSessions(ctx, projectID, r.ID, true)
	if err == nil {
		r.Sessions = sessions
	}
	return r, nil
}

func (s *Service) ListRoles(ctx context.Context, projectID string) ([]domain.Role, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, err
	}
	rows, err := s.db.QueryContext(ctx,
		`SELECT id, project_id, slug, name, description, scope_json, launcher_json, is_human, created_at, updated_at
		 FROM roles WHERE project_id = ? ORDER BY is_human DESC, slug ASC`,
		proj.ID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]domain.Role, 0)
	byID := make(map[string]int)
	for rows.Next() {
		var r domain.Role
		var scopeRaw, launcherRaw, ca, ua string
		var isHuman int
		if err := rows.Scan(&r.ID, &r.ProjectID, &r.Slug, &r.Name, &r.Description, &scopeRaw, &launcherRaw, &isHuman, &ca, &ua); err != nil {
			return nil, err
		}
		r.IsHuman = isHuman == 1
		r.CreatedAt = parseTime(ca)
		r.UpdatedAt = parseTime(ua)
		unmarshalJSON(scopeRaw, &r.Scope)
		unmarshalJSON(launcherRaw, &r.Launcher)
		r.Sessions = []domain.AgentSession{}
		byID[r.ID] = len(out)
		out = append(out, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	sessions, err := s.ListSessions(ctx, proj.ID, "", true)
	if err != nil {
		return nil, err
	}
	for _, sess := range sessions {
		if idx, ok := byID[sess.RoleID]; ok {
			out[idx].Sessions = append(out[idx].Sessions, sess)
		}
	}
	return out, nil
}

type AttachSessionInput struct {
	Project         string
	Role            string
	MCPSessionID    string
	ClientType      string
	ClientLabel     string
	Model           string
	ReasoningEffort string
	SourceInfo      string
	AutoCreate      bool
}

func (s *Service) AttachSession(ctx context.Context, in AttachSessionInput) (domain.Project, domain.Role, domain.AgentSession, error) {
	proj, err := s.ResolveProject(ctx, in.Project)
	if err != nil {
		if in.AutoCreate && strings.TrimSpace(in.Project) != "" {
			proj, _, err = s.CreateProject(ctx, CreateProjectInput{Slug: in.Project, Name: in.Project})
			if err != nil {
				return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
			}
		} else {
			return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
		}
	}

	role, err := s.GetRole(ctx, proj.ID, in.Role)
	if err != nil {
		if in.AutoCreate && strings.TrimSpace(in.Role) != "" {
			role, err = s.UpsertRole(ctx, UpsertRoleInput{
				ProjectID: proj.ID,
				Slug:      in.Role,
				Name:      in.Role,
			})
			if err != nil {
				return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
			}
		} else {
			return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
		}
	}

	now := nowUTC()
	cType := domain.ValidClientType(in.ClientType)
	label := strings.TrimSpace(in.ClientLabel)
	if label == "" {
		label = string(cType)
	}
	model := strings.TrimSpace(in.Model)
	effort := strings.TrimSpace(in.ReasoningEffort)
	sourceInfo := strings.TrimSpace(in.SourceInfo)

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
	}
	defer func() { _ = tx.Rollback() }()

	var existingID, existingMCPSessID, existingClientType, existingLabel, existingModel, existingAttachedAt string
	qErr := tx.QueryRowContext(ctx,
		`SELECT id, mcp_session_id, client_type, client_label, model, attached_at
		 FROM agent_sessions
		 WHERE project_id = ? AND role_id = ? AND status = 'active'
		 LIMIT 1`,
		proj.ID, role.ID,
	).Scan(&existingID, &existingMCPSessID, &existingClientType, &existingLabel, &existingModel, &existingAttachedAt)
	if qErr == nil {
		if in.MCPSessionID != "" && existingMCPSessID == in.MCPSessionID {
			if _, dErr := tx.ExecContext(ctx,
				`UPDATE agent_sessions SET status = 'detached', detached_at = ? WHERE id = ?`,
				formatTime(now), existingID,
			); dErr != nil {
				return domain.Project{}, domain.Role{}, domain.AgentSession{}, dErr
			}
		} else {
			_ = tx.Rollback()
			sourceSuffix := ""
			if sourceInfo != "" {
				sourceSuffix = fmt.Sprintf(" [%s]", sourceInfo)
			}
			s.recordActivity(ctx, proj.ID, Actor{RoleID: role.ID, RoleSlug: role.Slug, ClientType: cType},
				"session.attach_rejected", "role", role.ID, false,
				fmt.Sprintf("Rejected duplicate attach to @%s from %s (%s)%s — already occupied by %s (%s)",
					role.Slug, label, cType, sourceSuffix, existingLabel, existingClientType),
				map[string]any{
					"role_slug":               role.Slug,
					"attempt_client_type":     cType,
					"attempt_client_label":    label,
					"attempt_model":           model,
					"attempt_mcp_session_id":  in.MCPSessionID,
					"attempt_source":          sourceInfo,
					"occupied_by_session_id":  existingID,
					"occupied_by_label":       existingLabel,
					"occupied_by_client_type": existingClientType,
					"occupied_by_model":       existingModel,
				},
			)
			return domain.Project{}, domain.Role{}, domain.AgentSession{}, fmt.Errorf(
				"%w: role @%s is already occupied by active session %s (%s / %s, attached at %s); only one active session per role is allowed — stop retrying until the human operator detaches the existing session in the console",
				domain.ErrRoleOccupied, role.Slug, existingID, existingLabel, existingClientType, existingAttachedAt,
			)
		}
	} else if qErr != sql.ErrNoRows {
		return domain.Project{}, domain.Role{}, domain.AgentSession{}, qErr
	}

	sess := domain.AgentSession{
		ID:              newID(),
		ProjectID:       proj.ID,
		RoleID:          role.ID,
		RoleSlug:        role.Slug,
		MCPSessionID:    in.MCPSessionID,
		ClientType:      cType,
		ClientLabel:     label,
		Model:           model,
		ReasoningEffort: effort,
		LastTool:        "role_attach",
		LastActionAt:    &now,
		Status:          domain.SessionActive,
		AttachedAt:      now,
		LastSeenAt:      now,
	}

	_, err = tx.ExecContext(ctx,
		`INSERT INTO agent_sessions (id, project_id, role_id, mcp_session_id, client_type, client_label, model, reasoning_effort, last_tool, last_action_at, status, attached_at, last_seen_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?)`,
		sess.ID, sess.ProjectID, sess.RoleID, sess.MCPSessionID, string(sess.ClientType), sess.ClientLabel,
		sess.Model, sess.ReasoningEffort, sess.LastTool, formatTime(now), formatTime(now), formatTime(now),
	)
	if err != nil {
		_ = tx.Rollback()
		if strings.Contains(err.Error(), "UNIQUE") {
			return domain.Project{}, domain.Role{}, domain.AgentSession{}, fmt.Errorf("%w: role @%s already has an active session", domain.ErrRoleOccupied, role.Slug)
		}
		return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
	}
	if err := tx.Commit(); err != nil {
		return domain.Project{}, domain.Role{}, domain.AgentSession{}, err
	}

	meta := map[string]any{
		"role_slug":    role.Slug,
		"client_type":  sess.ClientType,
		"client_label": sess.ClientLabel,
	}
	if sourceInfo != "" {
		meta["source"] = sourceInfo
	}
	s.recordActivity(ctx, proj.ID, Actor{RoleID: role.ID, RoleSlug: role.Slug, SessionID: sess.ID, ClientType: sess.ClientType},
		"session.attached", "agent_session", sess.ID, false,
		fmt.Sprintf("%s (%s) attached to @%s", sess.ClientLabel, sess.ClientType, role.Slug),
		meta,
	)
	return proj, role, sess, nil
}

func (s *Service) DetachSession(ctx context.Context, sessionID string) (domain.AgentSession, error) {
	var sess domain.AgentSession
	var aa, ls string
	var da, la sql.NullString
	var cType, status string
	err := s.db.QueryRowContext(ctx,
		`SELECT a.id, a.project_id, a.role_id, r.slug, a.mcp_session_id, a.client_type, a.client_label,
		        a.model, a.reasoning_effort, a.last_tool, a.last_action_at,
		        a.status, a.attached_at, a.last_seen_at, a.detached_at
		 FROM agent_sessions a JOIN roles r ON r.id = a.role_id WHERE a.id = ?`,
		sessionID,
	).Scan(&sess.ID, &sess.ProjectID, &sess.RoleID, &sess.RoleSlug, &sess.MCPSessionID, &cType, &sess.ClientLabel,
		&sess.Model, &sess.ReasoningEffort, &sess.LastTool, &la,
		&status, &aa, &ls, &da)
	if err == sql.ErrNoRows {
		return domain.AgentSession{}, fmt.Errorf("%w: session %s", domain.ErrNotFound, sessionID)
	}
	if err != nil {
		return domain.AgentSession{}, err
	}

	now := nowUTC()
	_, err = s.db.ExecContext(ctx,
		`UPDATE agent_sessions SET status = 'detached', detached_at = ? WHERE id = ?`,
		formatTime(now), sessionID,
	)
	if err != nil {
		return domain.AgentSession{}, err
	}
	sess.ClientType = domain.ClientType(cType)
	sess.Status = domain.SessionDetached
	sess.AttachedAt = parseTime(aa)
	sess.LastSeenAt = parseTime(ls)
	sess.LastActionAt = parseNullTimePtr(la)
	sess.DetachedAt = &now

	s.recordActivity(ctx, sess.ProjectID, Actor{RoleID: sess.RoleID, RoleSlug: sess.RoleSlug, SessionID: sess.ID, ClientType: sess.ClientType},
		"session.detached", "agent_session", sess.ID, false,
		fmt.Sprintf("%s detached from @%s", sess.ClientLabel, sess.RoleSlug), nil,
	)
	return sess, nil
}

func (s *Service) ListSessions(ctx context.Context, projectID, roleID string, activeOnly bool) ([]domain.AgentSession, error) {
	q := `SELECT a.id, a.project_id, a.role_id, r.slug, a.mcp_session_id, a.client_type, a.client_label,
	             a.model, a.reasoning_effort, a.last_tool, a.last_action_at,
	             a.status, a.attached_at, a.last_seen_at, a.detached_at
	      FROM agent_sessions a JOIN roles r ON r.id = a.role_id WHERE a.project_id = ?`
	args := []any{projectID}
	if roleID != "" {
		q += ` AND a.role_id = ?`
		args = append(args, roleID)
	}
	if activeOnly {
		q += ` AND a.status = 'active'`
	}
	q += ` ORDER BY a.attached_at DESC`

	rows, err := s.db.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]domain.AgentSession, 0)
	for rows.Next() {
		var sess domain.AgentSession
		var cType, status, aa, ls string
		var da, la sql.NullString
		if err := rows.Scan(&sess.ID, &sess.ProjectID, &sess.RoleID, &sess.RoleSlug, &sess.MCPSessionID, &cType, &sess.ClientLabel,
			&sess.Model, &sess.ReasoningEffort, &sess.LastTool, &la,
			&status, &aa, &ls, &da); err != nil {
			return nil, err
		}
		sess.ClientType = domain.ClientType(cType)
		sess.Status = domain.SessionStatus(status)
		sess.AttachedAt = parseTime(aa)
		sess.LastSeenAt = parseTime(ls)
		sess.LastActionAt = parseNullTimePtr(la)
		sess.DetachedAt = parseNullTimePtr(da)
		out = append(out, sess)
	}
	return out, rows.Err()
}

func (s *Service) CheckSessionActive(ctx context.Context, sessionID string) (domain.AgentSession, error) {
	var sess domain.AgentSession
	var cType, status, aa, ls string
	var la sql.NullString
	err := s.db.QueryRowContext(ctx,
		`SELECT a.id, a.project_id, a.role_id, r.slug, a.mcp_session_id, a.client_type, a.client_label,
		        a.model, a.reasoning_effort, a.last_tool, a.last_action_at,
		        a.status, a.attached_at, a.last_seen_at
		 FROM agent_sessions a JOIN roles r ON r.id = a.role_id WHERE a.id = ?`,
		sessionID,
	).Scan(&sess.ID, &sess.ProjectID, &sess.RoleID, &sess.RoleSlug, &sess.MCPSessionID, &cType, &sess.ClientLabel,
		&sess.Model, &sess.ReasoningEffort, &sess.LastTool, &la,
		&status, &aa, &ls)
	if err == sql.ErrNoRows {
		return domain.AgentSession{}, fmt.Errorf("%w: session %s", domain.ErrNotFound, sessionID)
	}
	if err != nil {
		return domain.AgentSession{}, err
	}
	sess.ClientType = domain.ClientType(cType)
	sess.Status = domain.SessionStatus(status)
	sess.AttachedAt = parseTime(aa)
	sess.LastSeenAt = parseTime(ls)
	sess.LastActionAt = parseNullTimePtr(la)
	if sess.Status != domain.SessionActive {
		return sess, domain.ErrSessionDetached
	}
	return sess, nil
}

func (s *Service) RecordSessionToolCall(ctx context.Context, projectID, sessionID, toolName string) {
	if strings.TrimSpace(sessionID) == "" {
		return
	}
	now := nowUTC()
	nowStr := formatTime(now)
	tool := strings.TrimSpace(toolName)
	_, _ = s.db.ExecContext(ctx,
		`UPDATE agent_sessions
		 SET last_seen_at = ?, last_tool = CASE WHEN ? != '' THEN ? ELSE last_tool END, last_action_at = ?
		 WHERE id = ?`,
		nowStr, tool, tool, nowStr, sessionID,
	)
	if s.hub != nil && strings.TrimSpace(projectID) != "" {
		s.hub.Publish(domain.ActivityEvent{
			ID:             newID(),
			ProjectID:      projectID,
			ActorSessionID: sessionID,
			Action:         "session.activity",
			TargetType:     "agent_session",
			TargetID:       sessionID,
			CreatedAt:      now,
		})
	}
}

// DetachAllActiveSessions marks any previously active sessions as detached on server startup
// because in-memory MCP sessions do not survive process restarts.
func (s *Service) DetachAllActiveSessions(ctx context.Context) (int64, error) {
	res, err := s.db.ExecContext(ctx,
		`UPDATE agent_sessions SET status = 'detached', detached_at = ? WHERE status = 'active'`,
		formatTime(nowUTC()),
	)
	if err != nil {
		return 0, err
	}
	n, _ := res.RowsAffected()
	return n, nil
}

func (s *Service) SetRoleLastSessionID(ctx context.Context, projectID, roleID, sessionID string) error {
	role, err := s.GetRole(ctx, projectID, roleID)
	if err != nil {
		return err
	}
	role.Launcher.LastSessionID = strings.TrimSpace(sessionID)
	_, err = s.db.ExecContext(ctx,
		`UPDATE roles SET launcher_json = ?, updated_at = ? WHERE id = ? AND project_id = ?`,
		marshalJSON(role.Launcher, "{}"), formatTime(nowUTC()), role.ID, projectID,
	)
	return err
}

func (s *Service) RoleSessionHistoryMap(ctx context.Context, projectID string) (map[string]bool, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT DISTINCT role_id FROM agent_sessions WHERE project_id = ?`,
		projectID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make(map[string]bool)
	for rows.Next() {
		var rID string
		if err := rows.Scan(&rID); err != nil {
			return nil, err
		}
		if rID != "" {
			out[rID] = true
		}
	}
	return out, rows.Err()
}

func (s *Service) DetachSessionsByLabel(ctx context.Context, projectID, roleID, clientLabel string) (int, error) {
	nowStr := formatTime(nowUTC())
	var res sql.Result
	var err error
	if strings.TrimSpace(roleID) != "" {
		res, err = s.db.ExecContext(ctx,
			`UPDATE agent_sessions SET status = 'detached', detached_at = ?
			 WHERE project_id = ? AND role_id = ? AND client_label = ? AND status = 'active'`,
			nowStr, projectID, roleID, clientLabel,
		)
	} else {
		res, err = s.db.ExecContext(ctx,
			`UPDATE agent_sessions SET status = 'detached', detached_at = ?
			 WHERE project_id = ? AND client_label LIKE 'tmux-%' AND status = 'active'`,
			nowStr, projectID,
		)
	}
	if err != nil {
		return 0, err
	}
	n, _ := res.RowsAffected()
	return int(n), nil
}

func (s *Service) DetachProjectSessions(ctx context.Context, projectID string) (int, error) {
	nowStr := formatTime(nowUTC())
	res, err := s.db.ExecContext(ctx,
		`UPDATE agent_sessions SET status = 'detached', detached_at = ?
		 WHERE project_id = ? AND status = 'active'`,
		nowStr, projectID,
	)
	if err != nil {
		return 0, err
	}
	n, _ := res.RowsAffected()
	if n > 0 {
		s.recordActivity(ctx, projectID, Actor{RoleSlug: "human", ClientType: domain.ClientHuman},
			"sessions.detached_all", "project", projectID, false,
			fmt.Sprintf("Detached %d active session(s)", n),
			map[string]any{"detached_count": n},
		)
	}
	return int(n), nil
}

// DetachRoleSessions marks all active sessions on a single role as detached and records activity.
func (s *Service) DetachRoleSessions(ctx context.Context, projectID, roleID, actorRoleID, actorSessionID, reason string) (int, error) {
	nowStr := formatTime(nowUTC())
	res, err := s.db.ExecContext(ctx,
		`UPDATE agent_sessions SET status = 'detached', detached_at = ?
		 WHERE project_id = ? AND role_id = ? AND status = 'active'`,
		nowStr, projectID, roleID,
	)
	if err != nil {
		return 0, err
	}
	n, _ := res.RowsAffected()
	if n > 0 {
		targetSlug := roleID
		if targetRole, rErr := s.GetRole(ctx, projectID, roleID); rErr == nil {
			targetSlug = targetRole.Slug
		}
		actor, _ := s.resolveActor(ctx, projectID, actorRoleID, actorSessionID)
		reason = strings.TrimSpace(reason)
		reasonSuffix := ""
		if reason != "" {
			reasonSuffix = fmt.Sprintf(" (%s)", reason)
		}
		s.recordActivity(ctx, projectID, actor,
			"sessions.detached_role", "role", roleID, false,
			fmt.Sprintf("Detached %d active session(s) on @%s%s", n, targetSlug, reasonSuffix),
			map[string]any{
				"target_role_id":   roleID,
				"target_role_slug": targetSlug,
				"detached_count":   int(n),
				"reason":           reason,
			},
		)
	}
	return int(n), nil
}

// RecordRoleRecovery records a role recovery action triggered by @chief or @human.
func (s *Service) RecordRoleRecovery(ctx context.Context, projectID string, targetRole domain.Role, actorRoleID, actorSessionID, action, summary string, meta map[string]any) {
	actor, _ := s.resolveActor(ctx, projectID, actorRoleID, actorSessionID)
	payload := map[string]any{
		"target_role_id":   targetRole.ID,
		"target_role_slug": targetRole.Slug,
		"recovery_action":  action,
	}
	for k, v := range meta {
		payload[k] = v
	}
	s.recordActivity(ctx, projectID, actor, "role.recovered", "role", targetRole.ID, false, summary, payload)
}
