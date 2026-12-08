package mcpserver

import (
	"strings"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/service"
)

func compactInboxSummary(summary domain.InboxSummary) map[string]any {
	items := make([]map[string]any, 0, len(summary.Latest))
	for _, m := range summary.Latest {
		from := m.FromRoleSlug
		if from == "" {
			from = "system"
		}
		items = append(items, map[string]any{
			"id":          m.ID,
			"from":        from,
			"source_type": m.SourceType,
			"preview":     service.PreviewText(m.Message, 80),
		})
	}
	return map[string]any{
		"unread_count": summary.UnreadCount,
		"latest":       items,
	}
}

func compactDAGNode(n domain.DAGNode, full bool) map[string]any {
	m := map[string]any{
		"id":       n.ID,
		"kind":     n.Kind,
		"title":    n.Title,
		"status":   n.Status,
		"priority": n.Priority,
		"revision": n.Revision,
	}
	if n.OwnerRoleSlug != "" {
		m["owner_role"] = n.OwnerRoleSlug
	}
	if n.ClaimedBySessionID != "" {
		m["claimed_by_session_id"] = n.ClaimedBySessionID
	}
	if full {
		if n.Description != "" {
			m["description"] = n.Description
		}
		return m
	}
	if strings.TrimSpace(n.Description) != "" {
		prev := service.PreviewText(n.Description, 120)
		m["description_preview"] = prev
		if prev != strings.Join(strings.Fields(strings.TrimSpace(n.Description)), " ") {
			m["truncated"] = true
		}
	}
	return m
}

func compactKnowledgeNode(n domain.KnowledgeNode, full bool) map[string]any {
	m := map[string]any{
		"id":       n.ID,
		"scope":    n.Scope,
		"kind":     n.Kind,
		"title":    n.Title,
		"status":   n.Status,
		"revision": n.Revision,
	}
	if n.OwnerRoleSlug != "" {
		m["owner_role"] = n.OwnerRoleSlug
	}
	if len(n.Tags) > 0 {
		m["tags"] = n.Tags
	}
	if n.SupersedesID != "" {
		m["supersedes_id"] = n.SupersedesID
	}
	if full {
		m["content"] = n.Content
		return m
	}
	prev := service.PreviewText(n.Content, 160)
	m["preview"] = prev
	if prev != strings.Join(strings.Fields(strings.TrimSpace(n.Content)), " ") {
		m["truncated"] = true
	}
	return m
}

func compactBlackboardPost(p domain.BlackboardPost, full bool) map[string]any {
	m := map[string]any{
		"id":     p.ID,
		"pinned": p.Pinned,
	}
	if p.AuthorSlug != "" {
		m["author_role"] = p.AuthorSlug
	}
	if p.ParentPostID != "" {
		m["parent_post_id"] = p.ParentPostID
	}
	if p.Title != "" {
		m["title"] = p.Title
	}
	if len(p.Tags) > 0 {
		m["tags"] = p.Tags
	}
	if full {
		m["content"] = p.Content
		return m
	}
	prev := service.PreviewText(p.Content, 240)
	m["preview"] = prev
	if prev != strings.Join(strings.Fields(strings.TrimSpace(p.Content)), " ") {
		m["truncated"] = true
	}
	return m
}

func compactOverview(ov domain.WorkspaceOverview) map[string]any {
	roles := make([]map[string]any, 0, len(ov.Roles))
	for _, r := range ov.Roles {
		clients := make([]string, 0, len(r.Sessions))
		for _, s := range r.Sessions {
			clients = append(clients, string(s.ClientType))
		}
		roles = append(roles, map[string]any{
			"slug":            r.Slug,
			"name":            r.Name,
			"active_sessions": len(r.Sessions),
			"clients":         clients,
		})
	}

	pinnedLimit := 5
	if len(ov.PinnedPosts) < pinnedLimit {
		pinnedLimit = len(ov.PinnedPosts)
	}
	pinned := make([]map[string]any, 0, pinnedLimit)
	for _, p := range ov.PinnedPosts[:pinnedLimit] {
		pinned = append(pinned, compactBlackboardPost(p, false))
	}

	capDAG := func(items []domain.DAGNode, capN int) []map[string]any {
		n := len(items)
		if n > capN {
			n = capN
		}
		out := make([]map[string]any, 0, n)
		for _, item := range items[:n] {
			out = append(out, map[string]any{
				"id":         item.ID,
				"kind":       item.Kind,
				"title":      item.Title,
				"status":     item.Status,
				"priority":   item.Priority,
				"owner_role": item.OwnerRoleSlug,
			})
		}
		return out
	}

	projMap := map[string]any{
		"id":          ov.Project.ID,
		"slug":        ov.Project.Slug,
		"name":        ov.Project.Name,
		"description": ov.Project.Description,
		"autopilot":   ov.Project.Autopilot,
	}
	if ov.Project.RootPath != "" {
		projMap["root_path"] = ov.Project.RootPath
	}
	return map[string]any{
		"project": projMap,
		"roles":             roles,
		"pinned_posts":      pinned,
		"dag_stats":         ov.DAGStats,
		"ready_nodes":       capDAG(ov.ReadyNodes, 10),
		"in_progress_nodes": capDAG(ov.InProgressNodes, 10),
		"knowledge_count":   ov.KnowledgeCount,
		"stale_count":       ov.StaleCount,
		"unread_mentions":   ov.UnreadMentions,
	}
}
