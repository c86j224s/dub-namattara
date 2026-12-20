package service

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
	"time"

	"dub-namattara/server/internal/domain"
)

type SaveTeamPresetInput struct {
	Name          string
	Description   string
	FromProjectID string
	Roles         []domain.TeamPresetRole
}

func builtinTeamPresets() []domain.TeamPreset {
	baseTime := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	return []domain.TeamPreset{
		{
			ID:          "builtin-fullstack",
			Name:        "Fullstack Core",
			Description: "Chief + Architect + Backend + Frontend + QA",
			Builtin:     true,
			CreatedAt:   baseTime,
			UpdatedAt:   baseTime,
			Roles: []domain.TeamPresetRole{
				{
					Slug:        "chief",
					Name:        "Chief Orchestrator",
					Description: "Breaks goals down, delegates tasks, resolves blockers, and coordinates @human approvals.",
					Scope:       domain.RoleScope{Tags: []string{"orchestration", "planning"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "architect",
					Name:        "System Architect",
					Description: "Owns architecture specs, API contracts, ADRs, and cross-domain design reviews.",
					Scope:       domain.RoleScope{Paths: []string{"docs/"}, Tags: []string{"arch", "spec"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "backend",
					Name:        "Backend Engineer",
					Description: "Implements server APIs, business logic, persistence, and backend tests.",
					Scope:       domain.RoleScope{Paths: []string{"server/"}, Tags: []string{"api", "db"}},
					Launcher:    domain.RoleLauncher{Agent: "codex", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "frontend",
					Name:        "Frontend Engineer",
					Description: "Implements UI components, client state, responsive layouts, and widget tests.",
					Scope:       domain.RoleScope{Paths: []string{"app/"}, Tags: []string{"ui", "web"}},
					Launcher:    domain.RoleLauncher{Agent: "codex", Effort: "medium", PermissionMode: "unattended"},
				},
				{
					Slug:        "qa",
					Name:        "QA Engineer",
					Description: "Validates edge cases, integration flows, regressions, and release readiness.",
					Scope:       domain.RoleScope{Tags: []string{"qa", "test"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "medium", PermissionMode: "unattended"},
				},
			},
		},
		{
			ID:          "builtin-backend-qa",
			Name:        "Backend + QA",
			Description: "Lean API/server delivery team with dedicated verification",
			Builtin:     true,
			CreatedAt:   baseTime,
			UpdatedAt:   baseTime,
			Roles: []domain.TeamPresetRole{
				{
					Slug:        "chief",
					Name:        "Chief Orchestrator",
					Description: "Coordinates goals, reviews status, and communicates with @human.",
					Scope:       domain.RoleScope{Tags: []string{"orchestration"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "backend",
					Name:        "Backend Engineer",
					Description: "Owns server implementation, migrations, and unit tests.",
					Scope:       domain.RoleScope{Paths: []string{"server/"}, Tags: []string{"api", "backend"}},
					Launcher:    domain.RoleLauncher{Agent: "codex", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "qa",
					Name:        "QA Engineer",
					Description: "Runs integration verification, edge-case testing, and regression checks.",
					Scope:       domain.RoleScope{Tags: []string{"qa", "verification"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "medium", PermissionMode: "unattended"},
				},
			},
		},
		{
			ID:          "builtin-research-arch",
			Name:        "Research & Architecture",
			Description: "Technical research, spike prototyping, and specification drafting",
			Builtin:     true,
			CreatedAt:   baseTime,
			UpdatedAt:   baseTime,
			Roles: []domain.TeamPresetRole{
				{
					Slug:        "chief",
					Name:        "Chief Orchestrator",
					Description: "Guides exploration priorities and summarizes decisions for @human.",
					Scope:       domain.RoleScope{Tags: []string{"orchestration"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "architect",
					Name:        "Lead Architect",
					Description: "Synthesizes findings into ADRs, system boundaries, and implementation plans.",
					Scope:       domain.RoleScope{Paths: []string{"docs/"}, Tags: []string{"adr", "design"}},
					Launcher:    domain.RoleLauncher{Agent: "claude", Effort: "high", PermissionMode: "unattended"},
				},
				{
					Slug:        "researcher",
					Name:        "Technical Researcher",
					Description: "Investigates libraries, benchmarks, prior art, and constraints.",
					Scope:       domain.RoleScope{Tags: []string{"research", "spike"}},
					Launcher:    domain.RoleLauncher{Agent: "codex", Effort: "medium", PermissionMode: "unattended"},
				},
			},
		},
	}
}

func findBuiltinTeamPreset(idOrName string) (domain.TeamPreset, bool) {
	key := strings.TrimSpace(idOrName)
	for _, p := range builtinTeamPresets() {
		if p.ID == key || strings.EqualFold(p.Name, key) {
			return p, true
		}
	}
	return domain.TeamPreset{}, false
}

func sanitizePresetRoles(roles []domain.TeamPresetRole) []domain.TeamPresetRole {
	out := make([]domain.TeamPresetRole, 0, len(roles))
	seen := make(map[string]struct{}, len(roles))
	for _, r := range roles {
		slug := normalizeSlug(r.Slug)
		if slug == "" || slug == "human" {
			continue
		}
		if _, dup := seen[slug]; dup {
			continue
		}
		seen[slug] = struct{}{}
		name := strings.TrimSpace(r.Name)
		if name == "" {
			name = slug
		}
		launcher := r.Launcher
		launcher.LastSessionID = ""
		out = append(out, domain.TeamPresetRole{
			Slug:        slug,
			Name:        name,
			Description: strings.TrimSpace(r.Description),
			Scope:       r.Scope,
			Launcher:    launcher,
		})
	}
	return out
}

func (s *Service) ListTeamPresets(ctx context.Context) ([]domain.TeamPreset, error) {
	presets := builtinTeamPresets()

	rows, err := s.db.QueryContext(ctx,
		`SELECT id, name, description, roles_json, created_at, updated_at
		 FROM team_presets
		 ORDER BY updated_at DESC, name ASC`,
	)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()

	for rows.Next() {
		var p domain.TeamPreset
		var rolesJSON, createdAt, updatedAt string
		if err := rows.Scan(&p.ID, &p.Name, &p.Description, &rolesJSON, &createdAt, &updatedAt); err != nil {
			return nil, err
		}
		unmarshalJSON(rolesJSON, &p.Roles)
		if p.Roles == nil {
			p.Roles = []domain.TeamPresetRole{}
		}
		p.Builtin = false
		p.CreatedAt = parseTime(createdAt)
		p.UpdatedAt = parseTime(updatedAt)
		presets = append(presets, p)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return presets, nil
}

func (s *Service) getTeamPreset(ctx context.Context, presetID string) (domain.TeamPreset, error) {
	id := strings.TrimSpace(presetID)
	if id == "" {
		return domain.TeamPreset{}, fmt.Errorf("%w: preset id is required", domain.ErrInvalidInput)
	}
	for _, p := range builtinTeamPresets() {
		if p.ID == id {
			return p, nil
		}
	}
	var p domain.TeamPreset
	var rolesJSON, createdAt, updatedAt string
	err := s.db.QueryRowContext(ctx,
		`SELECT id, name, description, roles_json, created_at, updated_at FROM team_presets WHERE id = ?`,
		id,
	).Scan(&p.ID, &p.Name, &p.Description, &rolesJSON, &createdAt, &updatedAt)
	if err == sql.ErrNoRows {
		return domain.TeamPreset{}, fmt.Errorf("%w: team preset %s", domain.ErrNotFound, id)
	}
	if err != nil {
		return domain.TeamPreset{}, err
	}
	unmarshalJSON(rolesJSON, &p.Roles)
	p.Builtin = false
	p.CreatedAt = parseTime(createdAt)
	p.UpdatedAt = parseTime(updatedAt)
	return p, nil
}

func (s *Service) SaveTeamPreset(ctx context.Context, in SaveTeamPresetInput) (domain.TeamPreset, error) {
	name := strings.TrimSpace(in.Name)
	if name == "" {
		return domain.TeamPreset{}, fmt.Errorf("%w: preset name is required", domain.ErrInvalidInput)
	}
	if _, collides := findBuiltinTeamPreset(name); collides {
		return domain.TeamPreset{}, fmt.Errorf("%w: preset name %q conflicts with a built-in preset", domain.ErrConflict, name)
	}

	rawRoles := in.Roles
	if fromProj := strings.TrimSpace(in.FromProjectID); fromProj != "" {
		proj, err := s.ResolveProject(ctx, fromProj)
		if err != nil {
			return domain.TeamPreset{}, err
		}
		roles, err := s.ListRoles(ctx, proj.ID)
		if err != nil {
			return domain.TeamPreset{}, err
		}
		rawRoles = make([]domain.TeamPresetRole, 0, len(roles))
		for _, r := range roles {
			if r.IsHuman || r.Slug == "human" {
				continue
			}
			l := r.Launcher
			l.LastSessionID = ""
			rawRoles = append(rawRoles, domain.TeamPresetRole{
				Slug:        r.Slug,
				Name:        r.Name,
				Description: r.Description,
				Scope:       r.Scope,
				Launcher:    l,
			})
		}
	}

	roles := sanitizePresetRoles(rawRoles)
	if len(roles) == 0 {
		return domain.TeamPreset{}, fmt.Errorf("%w: preset must contain at least one non-human role", domain.ErrInvalidInput)
	}

	now := nowUTC()
	desc := strings.TrimSpace(in.Description)
	rolesJSON := marshalJSON(roles, "[]")

	var existingID, existingCreated string
	err := s.db.QueryRowContext(ctx, `SELECT id, created_at FROM team_presets WHERE name = ?`, name).Scan(&existingID, &existingCreated)
	if err == nil {
		if _, err := s.db.ExecContext(ctx,
			`UPDATE team_presets SET description = ?, roles_json = ?, updated_at = ? WHERE id = ?`,
			desc, rolesJSON, formatTime(now), existingID,
		); err != nil {
			return domain.TeamPreset{}, err
		}
		return domain.TeamPreset{
			ID:          existingID,
			Name:        name,
			Description: desc,
			Roles:       roles,
			Builtin:     false,
			CreatedAt:   parseTime(existingCreated),
			UpdatedAt:   now,
		}, nil
	}
	if err != sql.ErrNoRows {
		return domain.TeamPreset{}, err
	}

	id := newID()
	if _, err := s.db.ExecContext(ctx,
		`INSERT INTO team_presets (id, name, description, roles_json, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		id, name, desc, rolesJSON, formatTime(now), formatTime(now),
	); err != nil {
		return domain.TeamPreset{}, err
	}
	return domain.TeamPreset{
		ID:          id,
		Name:        name,
		Description: desc,
		Roles:       roles,
		Builtin:     false,
		CreatedAt:   now,
		UpdatedAt:   now,
	}, nil
}

func (s *Service) DeleteTeamPreset(ctx context.Context, presetID string) error {
	id := strings.TrimSpace(presetID)
	if id == "" {
		return fmt.Errorf("%w: preset id is required", domain.ErrInvalidInput)
	}
	if _, isBuiltin := findBuiltinTeamPreset(id); isBuiltin {
		return fmt.Errorf("%w: built-in presets cannot be deleted", domain.ErrInvalidInput)
	}
	res, err := s.db.ExecContext(ctx, `DELETE FROM team_presets WHERE id = ?`, id)
	if err != nil {
		return err
	}
	affected, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		return fmt.Errorf("%w: team preset %s", domain.ErrNotFound, id)
	}
	return nil
}

func (s *Service) ApplyTeamPreset(ctx context.Context, projectID, presetID string, overwrite bool) (domain.ApplyTeamPresetResult, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.ApplyTeamPresetResult{}, err
	}
	preset, err := s.getTeamPreset(ctx, presetID)
	if err != nil {
		return domain.ApplyTeamPresetResult{}, err
	}
	existingRoles, err := s.ListRoles(ctx, proj.ID)
	if err != nil {
		return domain.ApplyTeamPresetResult{}, err
	}
	existingBySlug := make(map[string]domain.Role, len(existingRoles))
	for _, r := range existingRoles {
		existingBySlug[r.Slug] = r
	}

	result := domain.ApplyTeamPresetResult{
		PresetName: preset.Name,
		Created:    make([]string, 0),
		Updated:    make([]string, 0),
		Skipped:    make([]string, 0),
	}

	for _, pr := range preset.Roles {
		slug := normalizeSlug(pr.Slug)
		if slug == "" || slug == "human" {
			continue
		}
		if ex, exists := existingBySlug[slug]; exists {
			if !overwrite {
				result.Skipped = append(result.Skipped, slug)
				continue
			}
			launcher := pr.Launcher
			launcher.LastSessionID = ex.Launcher.LastSessionID
			if _, err := s.UpsertRole(ctx, UpsertRoleInput{
				ProjectID:   proj.ID,
				RoleID:      ex.ID,
				Slug:        slug,
				Name:        pr.Name,
				Description: pr.Description,
				Scope:       pr.Scope,
				Launcher:    &launcher,
			}); err != nil {
				return domain.ApplyTeamPresetResult{}, err
			}
			result.Updated = append(result.Updated, slug)
			continue
		}

		launcher := pr.Launcher
		launcher.LastSessionID = ""
		if _, err := s.UpsertRole(ctx, UpsertRoleInput{
			ProjectID:   proj.ID,
			Slug:        slug,
			Name:        pr.Name,
			Description: pr.Description,
			Scope:       pr.Scope,
			Launcher:    &launcher,
		}); err != nil {
			return domain.ApplyTeamPresetResult{}, err
		}
		result.Created = append(result.Created, slug)
	}

	if s.hub != nil {
		s.hub.Publish(domain.ActivityEvent{
			ID:         newID(),
			ProjectID:  proj.ID,
			Action:     "roles.updated",
			TargetType: "project",
			TargetID:   proj.ID,
			Summary:    fmt.Sprintf("Applied team preset %q", preset.Name),
			Payload: map[string]any{
				"preset_name": preset.Name,
				"created":     result.Created,
				"updated":     result.Updated,
				"skipped":     result.Skipped,
			},
			CreatedAt: nowUTC(),
		})
	}
	return result, nil
}
