package service

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/google/uuid"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/events"
)

type Service struct {
	db  *sql.DB
	hub *events.Hub
}

func New(db *sql.DB, hub *events.Hub) *Service {
	return &Service{db: db, hub: hub}
}

func newID() string {
	return uuid.NewString()
}

func nowUTC() time.Time {
	return time.Now().UTC().Truncate(time.Millisecond)
}

func formatTime(t time.Time) string {
	return t.UTC().Format(time.RFC3339Nano)
}

func parseTime(s string) time.Time {
	if s == "" {
		return time.Time{}
	}
	t, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		t, _ = time.Parse(time.RFC3339, s)
	}
	return t
}

func normalizeSlug(s string) string {
	s = strings.TrimSpace(strings.ToLower(s))
	var b strings.Builder
	prevDash := false
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			prevDash = false
		} else if r == '-' || r == '_' || r == ' ' {
			if !prevDash && b.Len() > 0 {
				b.WriteByte('-')
				prevDash = true
			}
		}
	}
	return strings.Trim(b.String(), "-")
}

func marshalJSON(v any, fallback string) string {
	if v == nil {
		return fallback
	}
	b, err := json.Marshal(v)
	if err != nil {
		return fallback
	}
	return string(b)
}

func unmarshalJSON[T any](raw string, out *T) {
	if raw == "" {
		return
	}
	_ = json.Unmarshal([]byte(raw), out)
}

type Actor struct {
	RoleID     string
	RoleSlug   string
	SessionID  string
	ClientType domain.ClientType
}

func (s *Service) resolveActor(ctx context.Context, projectID, roleID, sessionID string) (Actor, error) {
	actor := Actor{RoleID: roleID, SessionID: sessionID}
	if sessionID != "" {
		var rID, status, cType string
		err := s.db.QueryRowContext(ctx,
			`SELECT role_id, status, client_type FROM agent_sessions WHERE id = ? AND project_id = ?`,
			sessionID, projectID,
		).Scan(&rID, &status, &cType)
		if err == sql.ErrNoRows {
			return actor, fmt.Errorf("%w: session %s", domain.ErrNotFound, sessionID)
		}
		if err != nil {
			return actor, err
		}
		if status != string(domain.SessionActive) {
			return actor, domain.ErrSessionDetached
		}
		actor.RoleID = rID
		actor.ClientType = domain.ClientType(cType)
		_, _ = s.db.ExecContext(ctx,
			`UPDATE agent_sessions SET last_seen_at = ? WHERE id = ?`,
			formatTime(nowUTC()), sessionID,
		)
	}
	if actor.RoleID != "" {
		var slug string
		var isHuman int
		err := s.db.QueryRowContext(ctx,
			`SELECT slug, is_human FROM roles WHERE id = ? AND project_id = ?`,
			actor.RoleID, projectID,
		).Scan(&slug, &isHuman)
		if err == sql.ErrNoRows {
			return actor, fmt.Errorf("%w: role %s", domain.ErrNotFound, actor.RoleID)
		}
		if err != nil {
			return actor, err
		}
		actor.RoleSlug = slug
		if actor.ClientType == "" && isHuman == 1 {
			actor.ClientType = domain.ClientHuman
		}
	}
	return actor, nil
}

func (s *Service) recordActivity(ctx context.Context, projectID string, actor Actor, action, targetType, targetID string, crossDomain bool, summary string, payload map[string]any) {
	ev := domain.ActivityEvent{
		ID:             newID(),
		ProjectID:      projectID,
		ActorRoleID:    actor.RoleID,
		ActorRoleSlug:  actor.RoleSlug,
		ActorSessionID: actor.SessionID,
		ClientType:     actor.ClientType,
		Action:         action,
		TargetType:     targetType,
		TargetID:       targetID,
		CrossDomain:    crossDomain,
		Summary:        summary,
		Payload:        payload,
		CreatedAt:      nowUTC(),
	}
	crossInt := 0
	if crossDomain {
		crossInt = 1
	}
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO activity_events (id, project_id, actor_role_id, actor_session_id, client_type, action, target_type, target_id, cross_domain, summary, payload_json, created_at)
		 VALUES (?, ?, NULLIF(?, ''), NULLIF(?, ''), ?, ?, ?, ?, ?, ?, ?, ?)`,
		ev.ID, ev.ProjectID, ev.ActorRoleID, ev.ActorSessionID, string(ev.ClientType),
		ev.Action, ev.TargetType, ev.TargetID, crossInt, ev.Summary, marshalJSON(ev.Payload, "{}"), formatTime(ev.CreatedAt),
	)
	if err == nil && s.hub != nil {
		s.hub.Publish(ev)
	}
}

var mentionTokenRe = regexp.MustCompile(`@([a-zA-Z0-9_-]+)`)

func extractMentionSlugs(text string) []string {
	matches := mentionTokenRe.FindAllStringSubmatch(text, -1)
	if len(matches) == 0 {
		return nil
	}
	seen := make(map[string]struct{}, len(matches))
	out := make([]string, 0, len(matches))
	for _, m := range matches {
		slug := strings.ToLower(m[1])
		if _, ok := seen[slug]; !ok {
			seen[slug] = struct{}{}
			out = append(out, slug)
		}
	}
	return out
}

func (s *Service) createMentionsFromText(ctx context.Context, projectID string, actor Actor, sourceType, sourceID, text string) error {
	slugs := extractMentionSlugs(text)
	if len(slugs) == 0 {
		return nil
	}
	excerpt := strings.TrimSpace(text)
	if len(excerpt) > 240 {
		excerpt = excerpt[:240] + "..."
	}
	for _, slug := range slugs {
		if err := s.createMentionBySlug(ctx, projectID, actor, slug, sourceType, sourceID, excerpt); err != nil {
			return err
		}
	}
	return nil
}

func (s *Service) createMentionBySlug(ctx context.Context, projectID string, actor Actor, targetSlug, sourceType, sourceID, message string) error {
	targetSlug = strings.ToLower(strings.TrimPrefix(strings.TrimSpace(targetSlug), "@"))
	if targetSlug == "" {
		return nil
	}
	if targetSlug == "all" {
		rows, err := s.db.QueryContext(ctx, `SELECT id, slug FROM roles WHERE project_id = ?`, projectID)
		if err != nil {
			return err
		}
		defer rows.Close()
		var targets []struct{ id, slug string }
		for rows.Next() {
			var t struct{ id, slug string }
			if err := rows.Scan(&t.id, &t.slug); err != nil {
				return err
			}
			if t.id != actor.RoleID {
				targets = append(targets, t)
			}
		}
		if err := rows.Err(); err != nil {
			return err
		}
		for _, t := range targets {
			if err := s.insertMention(ctx, projectID, actor, t.id, t.slug, sourceType, sourceID, message); err != nil {
				return err
			}
		}
		return nil
	}

	var targetID, slug string
	err := s.db.QueryRowContext(ctx,
		`SELECT id, slug FROM roles WHERE project_id = ? AND slug = ?`,
		projectID, targetSlug,
	).Scan(&targetID, &slug)
	if err == sql.ErrNoRows {
		return nil // Unknown @token in prose is ignored safely.
	}
	if err != nil {
		return err
	}
	return s.insertMention(ctx, projectID, actor, targetID, slug, sourceType, sourceID, message)
}

func previewText(s string, maxRunes int) string {
	collapsed := strings.Join(strings.Fields(strings.TrimSpace(s)), " ")
	if maxRunes <= 0 {
		return collapsed
	}
	runes := []rune(collapsed)
	if len(runes) <= maxRunes {
		return collapsed
	}
	return string(runes[:maxRunes]) + "..."
}

func (s *Service) insertMention(ctx context.Context, projectID string, actor Actor, targetRoleID, targetRoleSlug, sourceType, sourceID, message string) error {
	now := nowUTC()
	id := newID()
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO mentions (id, project_id, target_role_id, from_role_id, from_session_id, source_type, source_id, message, status, created_at, updated_at)
		 VALUES (?, ?, ?, NULLIF(?, ''), NULLIF(?, ''), ?, ?, ?, 'unread', ?, ?)`,
		id, projectID, targetRoleID, actor.RoleID, actor.SessionID, sourceType, sourceID, message, formatTime(now), formatTime(now),
	)
	if err != nil {
		return err
	}
	s.recordActivity(ctx, projectID, actor, "mention.created", "mention", id, false,
		fmt.Sprintf("@%s mentioned (%s): %s", targetRoleSlug, sourceType, previewText(message, 140)),
		map[string]any{"target_role_id": targetRoleID, "target_role_slug": targetRoleSlug, "source_type": sourceType, "source_id": sourceID, "message": message},
	)
	return nil
}
