package service

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
	"time"

	"dub-namattara/server/internal/domain"
)

type CreateBlackboardPostInput struct {
	ProjectID      string
	ParentPostID   string
	Title          string
	Content        string
	Pinned         bool
	Tags           []string
	ActorRoleID    string
	ActorSessionID string
}

func (s *Service) CreateBlackboardPost(ctx context.Context, in CreateBlackboardPostInput) (domain.BlackboardPost, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return domain.BlackboardPost{}, err
	}
	if strings.TrimSpace(in.Content) == "" {
		return domain.BlackboardPost{}, fmt.Errorf("%w: content is required", domain.ErrInvalidInput)
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return domain.BlackboardPost{}, err
	}

	now := nowUTC()
	post := domain.BlackboardPost{
		ID:            newID(),
		ProjectID:     proj.ID,
		AuthorRoleID:  actor.RoleID,
		AuthorSlug:    actor.RoleSlug,
		AuthorSession: actor.SessionID,
		ParentPostID:  strings.TrimSpace(in.ParentPostID),
		Title:         strings.TrimSpace(in.Title),
		Content:       strings.TrimSpace(in.Content),
		Pinned:        in.Pinned,
		Tags:          in.Tags,
		CreatedAt:     now,
		UpdatedAt:     now,
	}
	pinnedInt := 0
	if post.Pinned {
		pinnedInt = 1
	}
	_, err = s.db.ExecContext(ctx,
		`INSERT INTO blackboard_posts (id, project_id, author_role_id, author_session_id, parent_post_id, title, content, pinned, tags_json, created_at, updated_at)
		 VALUES (?, ?, NULLIF(?, ''), NULLIF(?, ''), NULLIF(?, ''), ?, ?, ?, ?, ?, ?)`,
		post.ID, post.ProjectID, post.AuthorRoleID, post.AuthorSession, post.ParentPostID,
		post.Title, post.Content, pinnedInt, marshalJSON(post.Tags, "[]"), formatTime(now), formatTime(now),
	)
	if err != nil {
		return domain.BlackboardPost{}, err
	}

	previewSource := post.Content
	if post.Title != "" {
		previewSource = post.Title + " — " + post.Content
	}
	s.recordActivity(ctx, proj.ID, actor, "blackboard.posted", "blackboard_post", post.ID, false,
		fmt.Sprintf("Blackboard post by @%s: %s", post.AuthorSlug, PreviewText(previewSource, 120)),
		map[string]any{"pinned": post.Pinned, "title": post.Title})
	_ = s.createMentionsFromText(ctx, proj.ID, actor, "blackboard", post.ID, post.Title+"\n"+post.Content)
	return post, nil
}

func (s *Service) SetBlackboardPin(ctx context.Context, projectID, postID string, pinned bool, actorRoleID, actorSessID string) error {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return err
	}
	pInt := 0
	if pinned {
		pInt = 1
	}
	res, err := s.db.ExecContext(ctx,
		`UPDATE blackboard_posts SET pinned = ?, updated_at = ? WHERE id = ? AND project_id = ?`,
		pInt, formatTime(nowUTC()), postID, proj.ID,
	)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return fmt.Errorf("%w: blackboard post %s", domain.ErrNotFound, postID)
	}
	s.recordActivity(ctx, proj.ID, actor, "blackboard.pinned", "blackboard_post", postID, false,
		fmt.Sprintf("Blackboard post pinned=%v", pinned), nil)
	return nil
}

func (s *Service) ListBlackboardPosts(ctx context.Context, projectID string, pinnedOnly bool, limit int) ([]domain.BlackboardPost, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, err
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	q := `SELECT b.id, b.project_id, b.author_role_id, r.slug, b.author_session_id, b.parent_post_id, b.title, b.content, b.pinned, b.tags_json, b.created_at, b.updated_at
	      FROM blackboard_posts b LEFT JOIN roles r ON r.id = b.author_role_id WHERE b.project_id = ?`
	args := []any{proj.ID}
	if pinnedOnly {
		q += ` AND b.pinned = 1`
	}
	q += ` ORDER BY b.pinned DESC, b.created_at DESC LIMIT ?`
	args = append(args, limit)

	rows, err := s.db.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]domain.BlackboardPost, 0)
	for rows.Next() {
		var p domain.BlackboardPost
		var aID, aSlug, aSess, parent sql.NullString
		var pinnedInt int
		var tagsRaw, ca, ua string
		if err := rows.Scan(&p.ID, &p.ProjectID, &aID, &aSlug, &aSess, &parent, &p.Title, &p.Content, &pinnedInt, &tagsRaw, &ca, &ua); err != nil {
			return nil, err
		}
		p.AuthorRoleID = aID.String
		p.AuthorSlug = aSlug.String
		p.AuthorSession = aSess.String
		p.ParentPostID = parent.String
		p.Pinned = pinnedInt == 1
		unmarshalJSON(tagsRaw, &p.Tags)
		p.CreatedAt = parseTime(ca)
		p.UpdatedAt = parseTime(ua)
		out = append(out, p)
	}
	return out, rows.Err()
}

type SendMentionInput struct {
	ProjectID      string
	TargetRole     string
	Message        string
	SourceType     string
	SourceID       string
	ActorRoleID    string
	ActorSessionID string
}

func (s *Service) SendMention(ctx context.Context, in SendMentionInput) error {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return err
	}
	if strings.TrimSpace(in.TargetRole) == "" || strings.TrimSpace(in.Message) == "" {
		return fmt.Errorf("%w: target_role and message are required", domain.ErrInvalidInput)
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return err
	}
	srcType := strings.TrimSpace(in.SourceType)
	if srcType == "" {
		srcType = "direct"
	}
	target := strings.ToLower(strings.TrimPrefix(strings.TrimSpace(in.TargetRole), "@"))
	if target != "all" {
		if _, err := s.GetRole(ctx, proj.ID, target); err != nil {
			return err
		}
	}
	return s.createMentionBySlug(ctx, proj.ID, actor, target, srcType, in.SourceID, strings.TrimSpace(in.Message))
}

type QueryMentionsInput struct {
	ProjectID   string
	TargetRole  string // filter m.target_role_id = ?
	Participant string // filter (m.target_role_id = ? OR m.from_role_id = ?)
	Status      string
	BeforeID    string // cursor: return rows strictly older (m.rowid < anchorRowID)
	Limit       int    // default 50, max 200
}

type MentionPage struct {
	Mentions     []domain.Mention `json:"mentions"`
	HasMore      bool             `json:"has_more"`
	NextBeforeID string           `json:"next_before_id,omitempty"`
}

func (s *Service) QueryMentions(ctx context.Context, in QueryMentionsInput) (MentionPage, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return MentionPage{}, err
	}
	limit := in.Limit
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	q := `SELECT m.id, m.project_id, m.target_role_id, tr.slug, m.from_role_id, fr.slug, m.from_session_id,
	             m.source_type, m.source_id, m.message, m.status, m.handled_by_session_id, m.read_at, m.created_at, m.updated_at,
	             bp.title, bp.content, wl.content
	      FROM mentions m
	      JOIN roles tr ON tr.id = m.target_role_id
	      LEFT JOIN roles fr ON fr.id = m.from_role_id
	      LEFT JOIN blackboard_posts bp ON m.source_type = 'blackboard' AND bp.id = m.source_id
	      LEFT JOIN work_logs wl ON m.source_type = 'work_log' AND wl.id = m.source_id
	      WHERE m.project_id = ?`
	args := []any{proj.ID}
	if strings.TrimSpace(in.Participant) != "" {
		r, err := s.GetRole(ctx, proj.ID, in.Participant)
		if err != nil {
			return MentionPage{}, err
		}
		q += ` AND (m.target_role_id = ? OR m.from_role_id = ?)`
		args = append(args, r.ID, r.ID)
	} else if strings.TrimSpace(in.TargetRole) != "" {
		r, err := s.GetRole(ctx, proj.ID, in.TargetRole)
		if err != nil {
			return MentionPage{}, err
		}
		q += ` AND m.target_role_id = ?`
		args = append(args, r.ID)
	}
	if strings.TrimSpace(in.Status) != "" {
		q += ` AND m.status = ?`
		args = append(args, in.Status)
	}
	if strings.TrimSpace(in.BeforeID) != "" {
		var anchorRowID int64
		err := s.db.QueryRowContext(ctx,
			`SELECT rowid FROM mentions WHERE id = ? AND project_id = ?`,
			in.BeforeID, proj.ID,
		).Scan(&anchorRowID)
		if err == sql.ErrNoRows {
			return MentionPage{Mentions: []domain.Mention{}}, nil
		}
		if err != nil {
			return MentionPage{}, err
		}
		q += ` AND m.rowid < ?`
		args = append(args, anchorRowID)
	}
	q += ` ORDER BY m.rowid DESC LIMIT ?`
	args = append(args, limit+1)

	rows, err := s.db.QueryContext(ctx, q, args...)
	if err != nil {
		return MentionPage{}, err
	}
	defer rows.Close()
	out := make([]domain.Mention, 0)
	for rows.Next() {
		var m domain.Mention
		var fID, fSlug, fSess, hSess, ra sql.NullString
		var bpTitle, bpContent, wlContent sql.NullString
		var st, ca, ua string
		if err := rows.Scan(&m.ID, &m.ProjectID, &m.TargetRoleID, &m.TargetRoleSlug, &fID, &fSlug, &fSess,
			&m.SourceType, &m.SourceID, &m.Message, &st, &hSess, &ra, &ca, &ua,
			&bpTitle, &bpContent, &wlContent); err != nil {
			return MentionPage{}, err
		}
		if strings.HasSuffix(m.Message, "...") {
			switch m.SourceType {
			case "blackboard":
				if c := strings.TrimSpace(bpContent.String); c != "" {
					full := c
					if t := strings.TrimSpace(bpTitle.String); t != "" {
						full = t + "\n" + c
					}
					if len(full) > len(m.Message) {
						m.Message = full
					}
				}
			case "work_log":
				if c := strings.TrimSpace(wlContent.String); c != "" && len(c) > len(m.Message) {
					m.Message = c
				}
			}
		}
		m.FromRoleID = fID.String
		m.FromRoleSlug = fSlug.String
		m.FromSessionID = fSess.String
		m.Status = domain.MentionStatus(st)
		m.HandledBySessionID = hSess.String
		m.ReadAt = parseNullTimePtr(ra)
		m.CreatedAt = parseTime(ca)
		m.UpdatedAt = parseTime(ua)
		out = append(out, m)
	}
	if err := rows.Err(); err != nil {
		return MentionPage{}, err
	}
	var hasMore bool
	var nextBeforeID string
	if len(out) > limit {
		hasMore = true
		out = out[:limit]
		nextBeforeID = out[len(out)-1].ID
	}
	return MentionPage{
		Mentions:     out,
		HasMore:      hasMore,
		NextBeforeID: nextBeforeID,
	}, nil
}

func (s *Service) ListMentions(ctx context.Context, projectID, targetRoleOrSlug, status string, limit int) ([]domain.Mention, error) {
	page, err := s.QueryMentions(ctx, QueryMentionsInput{
		ProjectID:  projectID,
		TargetRole: targetRoleOrSlug,
		Status:     status,
		Limit:      limit,
	})
	if err != nil {
		return nil, err
	}
	return page.Mentions, nil
}

func (s *Service) UpdateMentionStatus(ctx context.Context, projectID, mentionID string, status domain.MentionStatus, replyText, actorRoleID, actorSessID string) (domain.Mention, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return domain.Mention{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, actorRoleID, actorSessID)
	if err != nil {
		return domain.Mention{}, err
	}
	if status != domain.MentionAcked && status != domain.MentionResolved && status != domain.MentionUnread {
		return domain.Mention{}, fmt.Errorf("%w: invalid mention status %q", domain.ErrInvalidInput, status)
	}

	var fromRoleID, fromRoleSlug string
	var fID, fSlug sql.NullString
	err = s.db.QueryRowContext(ctx,
		`SELECT m.from_role_id, r.slug FROM mentions m LEFT JOIN roles r ON r.id = m.from_role_id WHERE m.id = ? AND m.project_id = ?`,
		mentionID, proj.ID,
	).Scan(&fID, &fSlug)
	if err == sql.ErrNoRows {
		return domain.Mention{}, fmt.Errorf("%w: mention %s", domain.ErrNotFound, mentionID)
	}
	if err != nil {
		return domain.Mention{}, err
	}
	fromRoleID = fID.String
	fromRoleSlug = fSlug.String

	now := nowUTC()
	if status == domain.MentionAcked || status == domain.MentionResolved {
		_, err = s.db.ExecContext(ctx,
			`UPDATE mentions SET status = ?, handled_by_session_id = NULLIF(?, ''), read_at = COALESCE(read_at, ?), updated_at = ? WHERE id = ? AND project_id = ?`,
			string(status), actor.SessionID, formatTime(now), formatTime(now), mentionID, proj.ID,
		)
	} else {
		_, err = s.db.ExecContext(ctx,
			`UPDATE mentions SET status = ?, handled_by_session_id = NULLIF(?, ''), updated_at = ? WHERE id = ? AND project_id = ?`,
			string(status), actor.SessionID, formatTime(now), mentionID, proj.ID,
		)
	}
	if err != nil {
		return domain.Mention{}, err
	}

	if strings.TrimSpace(replyText) != "" && fromRoleID != "" && fromRoleID != actor.RoleID {
		_ = s.insertMention(ctx, proj.ID, actor, fromRoleID, fromRoleSlug, "direct", mentionID, strings.TrimSpace(replyText))
	}

	var m domain.Mention
	var mfID, mfSlug, mfSess, mhSess, ra sql.NullString
	var st, ca, ua string
	err = s.db.QueryRowContext(ctx,
		`SELECT m.id, m.project_id, m.target_role_id, tr.slug, m.from_role_id, fr.slug, m.from_session_id,
		        m.source_type, m.source_id, m.message, m.status, m.handled_by_session_id, m.read_at, m.created_at, m.updated_at
		 FROM mentions m
		 JOIN roles tr ON tr.id = m.target_role_id
		 LEFT JOIN roles fr ON fr.id = m.from_role_id
		 WHERE m.id = ?`,
		mentionID,
	).Scan(&m.ID, &m.ProjectID, &m.TargetRoleID, &m.TargetRoleSlug, &mfID, &mfSlug, &mfSess,
		&m.SourceType, &m.SourceID, &m.Message, &st, &mhSess, &ra, &ca, &ua)
	if err != nil {
		return domain.Mention{}, err
	}
	m.FromRoleID = mfID.String
	m.FromRoleSlug = mfSlug.String
	m.FromSessionID = mfSess.String
	m.Status = domain.MentionStatus(st)
	m.HandledBySessionID = mhSess.String
	m.ReadAt = parseNullTimePtr(ra)
	m.CreatedAt = parseTime(ca)
	m.UpdatedAt = parseTime(ua)

	s.recordActivity(ctx, proj.ID, actor, "mention."+string(status), "mention", m.ID, false,
		fmt.Sprintf("Mention %s by @%s", status, actor.RoleSlug), nil)
	return m, nil
}

type BulkUpdateMentionsInput struct {
	ProjectID      string
	MentionIDs     []string
	TargetRole     string // slug or ID (used when AllUnread is true)
	AllUnread      bool
	Status         domain.MentionStatus
	ActorRoleID    string
	ActorSessionID string
}

func (s *Service) BulkUpdateMentions(ctx context.Context, in BulkUpdateMentionsInput) (int, error) {
	if in.Status != domain.MentionAcked && in.Status != domain.MentionResolved && in.Status != domain.MentionUnread {
		return 0, fmt.Errorf("%w: invalid mention status %q", domain.ErrInvalidInput, in.Status)
	}
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return 0, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return 0, err
	}

	now := nowUTC()
	nowStr := formatTime(now)
	setRead := in.Status == domain.MentionAcked || in.Status == domain.MentionResolved

	var whereClause string
	var whereArgs []any
	if len(in.MentionIDs) > 0 {
		seen := make(map[string]bool, len(in.MentionIDs))
		ids := make([]string, 0, len(in.MentionIDs))
		for _, raw := range in.MentionIDs {
			id := strings.TrimSpace(raw)
			if id == "" || seen[id] {
				continue
			}
			seen[id] = true
			ids = append(ids, id)
		}
		if len(ids) == 0 {
			return 0, fmt.Errorf("%w: mention_ids must contain at least one valid ID", domain.ErrInvalidInput)
		}
		placeholders := make([]string, len(ids))
		whereArgs = append(whereArgs, proj.ID)
		for i, id := range ids {
			placeholders[i] = "?"
			whereArgs = append(whereArgs, id)
		}
		whereClause = fmt.Sprintf(`project_id = ? AND id IN (%s)`, strings.Join(placeholders, ","))
	} else if in.AllUnread && strings.TrimSpace(in.TargetRole) != "" {
		r, err := s.GetRole(ctx, proj.ID, in.TargetRole)
		if err != nil {
			return 0, err
		}
		whereClause = `project_id = ? AND target_role_id = ? AND status = 'unread'`
		whereArgs = []any{proj.ID, r.ID}
	} else {
		return 0, fmt.Errorf("%w: provide mention_ids or (all_unread=true and target_role)", domain.ErrInvalidInput)
	}

	var q string
	var args []any
	if setRead {
		q = fmt.Sprintf(
			`UPDATE mentions SET status = ?, handled_by_session_id = NULLIF(?, ''), read_at = COALESCE(read_at, ?), updated_at = ? WHERE %s`,
			whereClause,
		)
		args = append(args, string(in.Status), actor.SessionID, nowStr, nowStr)
	} else {
		q = fmt.Sprintf(
			`UPDATE mentions SET status = ?, handled_by_session_id = NULLIF(?, ''), updated_at = ? WHERE %s`,
			whereClause,
		)
		args = append(args, string(in.Status), actor.SessionID, nowStr)
	}
	args = append(args, whereArgs...)

	res, err := s.db.ExecContext(ctx, q, args...)
	if err != nil {
		return 0, err
	}
	affected, _ := res.RowsAffected()
	if affected > 0 {
		s.recordActivity(ctx, proj.ID, actor, "mention.bulk_"+string(in.Status), "mention", proj.ID, false,
			fmt.Sprintf("%d mention(s) marked %s by @%s", affected, in.Status, actor.RoleSlug),
			map[string]any{"count": affected, "status": string(in.Status), "target_role": in.TargetRole})
	}
	return int(affected), nil
}

func parseNullTimePtr(ns sql.NullString) *time.Time {
	if !ns.Valid || strings.TrimSpace(ns.String) == "" {
		return nil
	}
	t := parseTime(ns.String)
	if t.IsZero() {
		return nil
	}
	return &t
}

func (s *Service) MarkMentionsRead(ctx context.Context, projectID string, mentionIDs []string, readerRoleID, readerSessionID string) (int, error) {
	if strings.TrimSpace(projectID) == "" || strings.TrimSpace(readerRoleID) == "" || len(mentionIDs) == 0 {
		return 0, nil
	}
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return 0, err
	}
	seen := make(map[string]bool, len(mentionIDs))
	ids := make([]string, 0, len(mentionIDs))
	for _, raw := range mentionIDs {
		id := strings.TrimSpace(raw)
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		ids = append(ids, id)
	}
	if len(ids) == 0 {
		return 0, nil
	}

	now := nowUTC()
	nowStr := formatTime(now)
	placeholders := make([]string, len(ids))
	args := make([]any, 0, len(ids)+4)
	args = append(args, nowStr, nowStr, proj.ID, readerRoleID)
	for i, id := range ids {
		placeholders[i] = "?"
		args = append(args, id)
	}
	q := fmt.Sprintf(
		`UPDATE mentions SET read_at = ?, updated_at = ? WHERE project_id = ? AND target_role_id = ? AND read_at IS NULL AND id IN (%s)`,
		strings.Join(placeholders, ","),
	)
	res, err := s.db.ExecContext(ctx, q, args...)
	if err != nil {
		return 0, err
	}
	affected, _ := res.RowsAffected()
	if affected > 0 && s.hub != nil {
		s.hub.Publish(domain.ActivityEvent{
			ID:             newID(),
			ProjectID:      proj.ID,
			ActorRoleID:    readerRoleID,
			ActorSessionID: readerSessionID,
			Action:         "mention.read",
			TargetType:     "mention",
			CreatedAt:      now,
		})
	}
	return int(affected), nil
}

func mentionIDsSlice(list []domain.Mention) []string {
	ids := make([]string, len(list))
	for i := range list {
		ids[i] = list[i].ID
	}
	return ids
}

func stampUnreadReadAt(list []domain.Mention, t time.Time) {
	for i := range list {
		if list[i].ReadAt == nil {
			tCopy := t
			list[i].ReadAt = &tCopy
		}
	}
}

func (s *Service) GetUnreadInboxSummary(ctx context.Context, projectID, roleID string) (domain.InboxSummary, error) {
	if projectID == "" || roleID == "" {
		return domain.InboxSummary{}, nil
	}
	var count int
	if err := s.db.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM mentions WHERE project_id = ? AND target_role_id = ? AND status = 'unread'`,
		projectID, roleID,
	).Scan(&count); err != nil {
		return domain.InboxSummary{}, err
	}
	if count == 0 {
		return domain.InboxSummary{UnreadCount: 0}, nil
	}
	latest, err := s.ListMentions(ctx, projectID, roleID, string(domain.MentionUnread), 5)
	if err != nil {
		return domain.InboxSummary{}, err
	}
	return domain.InboxSummary{
		UnreadCount: count,
		Latest:      latest,
	}, nil
}

func (s *Service) ListActivity(ctx context.Context, projectID string, crossDomainOnly bool, limit int) ([]domain.ActivityEvent, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return nil, err
	}
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	q := `SELECT e.id, e.project_id, e.actor_role_id, r.slug, e.actor_session_id, e.client_type,
	             e.action, e.target_type, e.target_id, e.cross_domain, e.summary, e.payload_json, e.created_at
	      FROM activity_events e LEFT JOIN roles r ON r.id = e.actor_role_id WHERE e.project_id = ?`
	if crossDomainOnly {
		q += ` AND e.cross_domain = 1`
	}
	q += ` ORDER BY e.created_at DESC LIMIT ?`

	rows, err := s.db.QueryContext(ctx, q, proj.ID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]domain.ActivityEvent, 0)
	for rows.Next() {
		var ev domain.ActivityEvent
		var rID, rSlug, sID sql.NullString
		var cType, payloadRaw, ca string
		var crossInt int
		if err := rows.Scan(&ev.ID, &ev.ProjectID, &rID, &rSlug, &sID, &cType,
			&ev.Action, &ev.TargetType, &ev.TargetID, &crossInt, &ev.Summary, &payloadRaw, &ca); err != nil {
			return nil, err
		}
		ev.ActorRoleID = rID.String
		ev.ActorRoleSlug = rSlug.String
		ev.ActorSessionID = sID.String
		ev.ClientType = domain.ClientType(cType)
		ev.CrossDomain = crossInt == 1
		unmarshalJSON(payloadRaw, &ev.Payload)
		ev.CreatedAt = parseTime(ca)
		out = append(out, ev)
	}
	return out, rows.Err()
}

type WaitInboxInput struct {
	ProjectID       string
	Role            string
	TimeoutSeconds  int
	WatchBlackboard bool
	WatchDAG        bool
	WatchHumanInbox *bool
	ActorRoleID     string
	ActorSessionID  string
}

type WaitInboxResult struct {
	Woke                bool                  `json:"woke"`
	Reason              string                `json:"reason"`
	RoleSlug            string                `json:"role_slug"`
	Autopilot           bool                  `json:"autopilot"`
	TriggerEvent        *domain.ActivityEvent `json:"trigger_event,omitempty"`
	UnreadMentions      []domain.Mention      `json:"unread_mentions"`
	HumanUnreadMentions []domain.Mention      `json:"human_unread_mentions,omitempty"`
}

func (s *Service) WaitForInboxEvents(ctx context.Context, in WaitInboxInput) (WaitInboxResult, error) {
	proj, err := s.ResolveProject(ctx, in.ProjectID)
	if err != nil {
		return WaitInboxResult{}, err
	}
	actor, err := s.resolveActor(ctx, proj.ID, in.ActorRoleID, in.ActorSessionID)
	if err != nil {
		return WaitInboxResult{}, err
	}

	targetRoleKey := strings.TrimSpace(in.Role)
	if targetRoleKey == "" {
		targetRoleKey = actor.RoleID
	}
	if targetRoleKey == "" {
		return WaitInboxResult{}, fmt.Errorf("%w: target role is required", domain.ErrInvalidInput)
	}
	targetRole, err := s.GetRole(ctx, proj.ID, targetRoleKey)
	if err != nil {
		return WaitInboxResult{}, err
	}

	timeoutSec := in.TimeoutSeconds
	if timeoutSec <= 0 {
		timeoutSec = 120
	}
	if timeoutSec > 120 {
		timeoutSec = 120
	}

	computeWatchHuman := func(p domain.Project) bool {
		if targetRole.IsHuman {
			return false
		}
		if in.WatchHumanInbox != nil {
			return *in.WatchHumanInbox
		}
		return p.Autopilot && targetRole.Slug == "chief"
	}
	effectiveWatchHuman := computeWatchHuman(proj)

	var humanRole domain.Role
	if !targetRole.IsHuman {
		if hr, hrErr := s.GetRole(ctx, proj.ID, "human"); hrErr == nil {
			humanRole = hr
		}
	}

	fetchHumanUnread := func(watchHuman bool) []domain.Mention {
		if !watchHuman || humanRole.ID == "" {
			return nil
		}
		list, err := s.ListMentions(ctx, proj.ID, humanRole.ID, string(domain.MentionUnread), 20)
		if err != nil {
			return nil
		}
		return list
	}

	// Subscribe before querying DB so no event is missed between query and wait.
	var ch <-chan domain.ActivityEvent
	var unsub func()
	if s.hub != nil {
		ch, unsub = s.hub.Subscribe(proj.ID)
		defer unsub()
	}

	unread, err := s.ListMentions(ctx, proj.ID, targetRole.ID, string(domain.MentionUnread), 20)
	if err != nil {
		return WaitInboxResult{}, err
	}
	humanUnread := fetchHumanUnread(effectiveWatchHuman)
	if len(unread) > 0 || len(humanUnread) > 0 {
		if len(unread) > 0 && actor.RoleID == targetRole.ID {
			if n, err := s.MarkMentionsRead(ctx, proj.ID, mentionIDsSlice(unread), targetRole.ID, actor.SessionID); err == nil && n > 0 {
				stampUnreadReadAt(unread, nowUTC())
			}
		}
		reason := "unread_mentions"
		if len(unread) == 0 {
			reason = "human_unread_mentions"
		}
		return WaitInboxResult{
			Woke:                true,
			Reason:              reason,
			RoleSlug:            targetRole.Slug,
			Autopilot:           proj.Autopilot,
			UnreadMentions:      unread,
			HumanUnreadMentions: humanUnread,
		}, nil
	}

	if ch == nil {
		return WaitInboxResult{
			Woke:           false,
			Reason:         "no_event_hub",
			RoleSlug:       targetRole.Slug,
			Autopilot:      proj.Autopilot,
			UnreadMentions: []domain.Mention{},
		}, nil
	}

	timer := time.NewTimer(time.Duration(timeoutSec) * time.Second)
	defer timer.Stop()

	touchSession := func() {
		if actor.SessionID != "" {
			_, _ = s.db.ExecContext(context.Background(),
				`UPDATE agent_sessions SET last_seen_at = ? WHERE id = ?`,
				formatTime(nowUTC()), actor.SessionID,
			)
		}
	}

	for {
		select {
		case <-ctx.Done():
			return WaitInboxResult{}, ctx.Err()
		case <-timer.C:
			touchSession()
			return WaitInboxResult{
				Woke:           false,
				Reason:         "timeout",
				RoleSlug:       targetRole.Slug,
				Autopilot:      proj.Autopilot,
				UnreadMentions: []domain.Mention{},
			}, nil
		case ev, ok := <-ch:
			if !ok {
				return WaitInboxResult{
					Woke:           false,
					Reason:         "hub_closed",
					RoleSlug:       targetRole.Slug,
					Autopilot:      proj.Autopilot,
					UnreadMentions: []domain.Mention{},
				}, nil
			}
			wake := false
			switch ev.Action {
			case "mention.created":
				targetID, _ := ev.Payload["target_role_id"].(string)
				if targetID == targetRole.ID {
					wake = true
				} else if effectiveWatchHuman && humanRole.ID != "" && targetID == humanRole.ID {
					wake = true
				}
			case "project.autopilot_changed":
				if targetRole.Slug == "chief" {
					wake = true
				}
			case "blackboard.posted":
				if in.WatchBlackboard && ev.ActorRoleID != targetRole.ID {
					wake = true
				}
			case "dag_node.created", "dag_node.updated", "dag_node.status_changed":
				if in.WatchDAG && ev.ActorRoleID != targetRole.ID {
					wake = true
				}
			}
			if wake {
				touchSession()
				if freshProj, pErr := s.ResolveProject(ctx, proj.ID); pErr == nil {
					proj = freshProj
					effectiveWatchHuman = computeWatchHuman(proj)
				}
				freshUnread, err := s.ListMentions(ctx, proj.ID, targetRole.ID, string(domain.MentionUnread), 20)
				if err != nil {
					freshUnread = []domain.Mention{}
				}
				if len(freshUnread) > 0 && actor.RoleID == targetRole.ID {
					if n, err := s.MarkMentionsRead(ctx, proj.ID, mentionIDsSlice(freshUnread), targetRole.ID, actor.SessionID); err == nil && n > 0 {
						stampUnreadReadAt(freshUnread, nowUTC())
					}
				}
				freshHumanUnread := fetchHumanUnread(effectiveWatchHuman)
				evCopy := ev
				return WaitInboxResult{
					Woke:                true,
					Reason:              ev.Action,
					RoleSlug:            targetRole.Slug,
					Autopilot:           proj.Autopilot,
					TriggerEvent:        &evCopy,
					UnreadMentions:      freshUnread,
					HumanUnreadMentions: freshHumanUnread,
				}, nil
			}
		}
	}
}

type RoleInboxCheck struct {
	ProjectSlug    string           `json:"project_slug"`
	RoleSlug       string           `json:"role_slug"`
	UnreadCount    int              `json:"unread_count"`
	HasUnread      bool             `json:"has_unread"`
	ReadyTaskCount int              `json:"ready_task_count"`
	Mentions       []domain.Mention `json:"mentions"`
}

func (s *Service) GetRoleInboxCheck(ctx context.Context, projectID, roleIDOrSlug string) (RoleInboxCheck, error) {
	proj, err := s.ResolveProject(ctx, projectID)
	if err != nil {
		return RoleInboxCheck{}, err
	}
	role, err := s.GetRole(ctx, proj.ID, roleIDOrSlug)
	if err != nil {
		return RoleInboxCheck{}, err
	}
	var unreadCount, readyCount int
	if err := s.db.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM mentions WHERE project_id = ? AND target_role_id = ? AND status = 'unread'`,
		proj.ID, role.ID,
	).Scan(&unreadCount); err != nil {
		return RoleInboxCheck{}, err
	}
	if err := s.db.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM dag_nodes WHERE project_id = ? AND owner_role_id = ? AND status = 'ready'`,
		proj.ID, role.ID,
	).Scan(&readyCount); err != nil {
		return RoleInboxCheck{}, err
	}
	latest, err := s.ListMentions(ctx, proj.ID, role.ID, string(domain.MentionUnread), 5)
	if err != nil {
		return RoleInboxCheck{}, err
	}
	return RoleInboxCheck{
		ProjectSlug:    proj.Slug,
		RoleSlug:       role.Slug,
		UnreadCount:    unreadCount,
		HasUnread:      unreadCount > 0,
		ReadyTaskCount: readyCount,
		Mentions:       latest,
	}, nil
}
