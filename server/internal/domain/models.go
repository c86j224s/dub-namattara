package domain

import (
	"errors"
	"time"
)

var (
	ErrNotFound        = errors.New("not found")
	ErrConflict        = errors.New("conflict")
	ErrCycleDetected   = errors.New("cycle detected in DAG")
	ErrInvalidInput    = errors.New("invalid input")
	ErrSessionDetached = errors.New("agent session is detached")
	ErrUnboundSession  = errors.New("mcp session is not attached to a project and role")
	ErrRoleOccupied    = errors.New("role already has an active session")
)

type ClientType string

const (
	ClientClaudeCode  ClientType = "claude-code"
	ClientCodex       ClientType = "codex"
	ClientGrokBuild   ClientType = "grok-build"
	ClientAntigravity ClientType = "antigravity"
	ClientHuman       ClientType = "human"
	ClientCustom      ClientType = "custom"
)

func ValidClientType(c string) ClientType {
	switch ClientType(c) {
	case ClientClaudeCode, ClientCodex, ClientGrokBuild, ClientAntigravity, ClientHuman, ClientCustom:
		return ClientType(c)
	default:
		if c == "" {
			return ClientCustom
		}
		return ClientType(c)
	}
}

type SessionStatus string

const (
	SessionActive   SessionStatus = "active"
	SessionDetached SessionStatus = "detached"
)

type DAGKind string

const (
	DAGKindGoal DAGKind = "goal"
	DAGKindTask DAGKind = "task"
)

type DAGStatus string

const (
	DAGStatusTodo       DAGStatus = "todo"
	DAGStatusReady      DAGStatus = "ready"
	DAGStatusInProgress DAGStatus = "in_progress"
	DAGStatusBlocked    DAGStatus = "blocked"
	DAGStatusDone       DAGStatus = "done"
	DAGStatusCancelled  DAGStatus = "cancelled"
)

type DAGRelation string

const (
	DAGRelDependsOn   DAGRelation = "depends_on"
	DAGRelParentOf    DAGRelation = "parent_of"
	DAGRelSpawnedFrom DAGRelation = "spawned_from"
	DAGRelHandoff     DAGRelation = "handoff"
)

type WorkLogKind string

const (
	WorkLogProgress WorkLogKind = "progress"
	WorkLogHandoff  WorkLogKind = "handoff"
	WorkLogArtifact WorkLogKind = "artifact"
	WorkLogBlocker  WorkLogKind = "blocker"
	WorkLogDecision WorkLogKind = "decision"
)

type KnowledgeScope string

const (
	ScopeProject KnowledgeScope = "project"
	ScopeRole    KnowledgeScope = "role"
)

type KnowledgeKind string

const (
	KnowledgeFact       KnowledgeKind = "fact"
	KnowledgeDecision   KnowledgeKind = "decision"
	KnowledgeSpec       KnowledgeKind = "spec"
	KnowledgeMemory     KnowledgeKind = "memory"
	KnowledgeArtifact   KnowledgeKind = "artifact"
	KnowledgeConvention KnowledgeKind = "convention"
)

type KnowledgeStatus string

const (
	KnowledgeActive     KnowledgeStatus = "active"
	KnowledgeStale      KnowledgeStatus = "stale"
	KnowledgeSuperseded KnowledgeStatus = "superseded"
)

type MentionStatus string

const (
	MentionUnread   MentionStatus = "unread"
	MentionAcked    MentionStatus = "acked"
	MentionResolved MentionStatus = "resolved"
)

type Project struct {
	ID                 string    `json:"id"`
	Slug               string    `json:"slug"`
	Name               string    `json:"name"`
	Description        string    `json:"description"`
	Autopilot          bool      `json:"autopilot"`
	RootPath           string    `json:"root_path,omitempty"`
	ActiveRoles        int       `json:"active_roles"`
	ActiveSessions     int       `json:"active_sessions"`
	ConnectedRoleSlugs []string  `json:"connected_role_slugs,omitempty"`
	HumanUnread        int       `json:"human_unread"`
	TmuxRunning        bool      `json:"tmux_running"`
	TmuxActiveWindows  int       `json:"tmux_active_windows"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

type RoleScope struct {
	Paths   []string `json:"paths,omitempty"`
	Modules []string `json:"modules,omitempty"`
	Tags    []string `json:"tags,omitempty"`
}

type RoleLauncher struct {
	Agent          string `json:"agent,omitempty"`           // "claude" (default) | "codex" | "antigravity" | "grok-build"
	Model          string `json:"model,omitempty"`           // optional model name/alias
	Effort         string `json:"effort,omitempty"`          // optional effort level (low|medium|high|xhigh|max)
	PermissionMode string `json:"permission_mode,omitempty"` // "unattended" (default) | "safe" | "auto" | "full-danger"
	Workdir        string `json:"workdir,omitempty"`         // optional workdir override
	LastSessionID  string `json:"last_session_id,omitempty"` // saved CLI session/conversation ID for exact resume
}

type Role struct {
	ID          string         `json:"id"`
	ProjectID   string         `json:"project_id"`
	Slug        string         `json:"slug"`
	Name        string         `json:"name"`
	Description string         `json:"description"`
	Scope       RoleScope      `json:"scope"`
	Launcher    RoleLauncher   `json:"launcher"`
	IsHuman     bool           `json:"is_human"`
	Sessions    []AgentSession `json:"sessions,omitempty"`
	CreatedAt   time.Time      `json:"created_at"`
	UpdatedAt   time.Time      `json:"updated_at"`
}

type AgentSession struct {
	ID           string        `json:"id"`
	ProjectID    string        `json:"project_id"`
	RoleID       string        `json:"role_id"`
	RoleSlug     string        `json:"role_slug,omitempty"`
	MCPSessionID string        `json:"mcp_session_id,omitempty"`
	ClientType      ClientType    `json:"client_type"`
	ClientLabel     string        `json:"client_label"`
	Model           string        `json:"model,omitempty"`
	ReasoningEffort string        `json:"reasoning_effort,omitempty"`
	LastTool        string        `json:"last_tool,omitempty"`
	LastActionAt    *time.Time    `json:"last_action_at,omitempty"`
	Status          SessionStatus `json:"status"`
	AttachedAt   time.Time     `json:"attached_at"`
	LastSeenAt   time.Time     `json:"last_seen_at"`
	DetachedAt   *time.Time    `json:"detached_at,omitempty"`
}

type DAGNode struct {
	ID                 string    `json:"id"`
	ProjectID          string    `json:"project_id"`
	Kind               DAGKind   `json:"kind"`
	Title              string    `json:"title"`
	Description        string    `json:"description"`
	Status             DAGStatus `json:"status"`
	Priority           int       `json:"priority"`
	OwnerRoleID        string    `json:"owner_role_id,omitempty"`
	OwnerRoleSlug      string    `json:"owner_role_slug,omitempty"`
	ClaimedBySessionID string    `json:"claimed_by_session_id,omitempty"`
	Revision           int       `json:"revision"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

type DAGEdge struct {
	ID         string      `json:"id"`
	ProjectID  string      `json:"project_id"`
	FromNodeID string      `json:"from_node_id"`
	ToNodeID   string      `json:"to_node_id"`
	Relation   DAGRelation `json:"relation"`
	CreatedAt  time.Time   `json:"created_at"`
}

type WorkLog struct {
	ID         string      `json:"id"`
	ProjectID  string      `json:"project_id"`
	DAGNodeID  string      `json:"dag_node_id"`
	RoleID     string      `json:"role_id,omitempty"`
	RoleSlug   string      `json:"role_slug,omitempty"`
	SessionID  string      `json:"session_id,omitempty"`
	ClientType ClientType  `json:"client_type,omitempty"`
	Kind       WorkLogKind `json:"kind"`
	Content    string      `json:"content"`
	Artifacts  []string    `json:"artifacts,omitempty"`
	CreatedAt  time.Time   `json:"created_at"`
}

type KnowledgeNode struct {
	ID               string          `json:"id"`
	ProjectID        string          `json:"project_id"`
	Scope            KnowledgeScope  `json:"scope"`
	OwnerRoleID      string          `json:"owner_role_id,omitempty"`
	OwnerRoleSlug    string          `json:"owner_role_slug,omitempty"`
	Kind             KnowledgeKind   `json:"kind"`
	Title            string          `json:"title"`
	Content          string          `json:"content"`
	Tags             []string        `json:"tags,omitempty"`
	Status           KnowledgeStatus `json:"status"`
	Revision         int             `json:"revision"`
	SupersedesID     string          `json:"supersedes_id,omitempty"`
	VerifiedAt       *time.Time      `json:"verified_at,omitempty"`
	VerifiedByRoleID string          `json:"verified_by_role_id,omitempty"`
	CreatedAt        time.Time       `json:"created_at"`
	UpdatedAt        time.Time       `json:"updated_at"`
}

type KnowledgeEdge struct {
	ID        string    `json:"id"`
	ProjectID string    `json:"project_id"`
	FromID    string    `json:"from_id"`
	ToID      string    `json:"to_id"`
	Relation  string    `json:"relation"`
	Note      string    `json:"note,omitempty"`
	CreatedAt time.Time `json:"created_at"`
}

type DAGKnowledgeLink struct {
	ID              string    `json:"id"`
	ProjectID       string    `json:"project_id"`
	DAGNodeID       string    `json:"dag_node_id"`
	KnowledgeNodeID string    `json:"knowledge_node_id"`
	Relation        string    `json:"relation"`
	CreatedAt       time.Time `json:"created_at"`
}

type BlackboardPost struct {
	ID            string    `json:"id"`
	ProjectID     string    `json:"project_id"`
	AuthorRoleID  string    `json:"author_role_id,omitempty"`
	AuthorSlug    string    `json:"author_role_slug,omitempty"`
	AuthorSession string    `json:"author_session_id,omitempty"`
	ParentPostID  string    `json:"parent_post_id,omitempty"`
	Title         string    `json:"title,omitempty"`
	Content       string    `json:"content"`
	Pinned        bool      `json:"pinned"`
	Tags          []string  `json:"tags,omitempty"`
	CreatedAt     time.Time `json:"created_at"`
	UpdatedAt     time.Time `json:"updated_at"`
}

type Mention struct {
	ID                 string        `json:"id"`
	ProjectID          string        `json:"project_id"`
	TargetRoleID       string        `json:"target_role_id"`
	TargetRoleSlug     string        `json:"target_role_slug,omitempty"`
	FromRoleID         string        `json:"from_role_id,omitempty"`
	FromRoleSlug       string        `json:"from_role_slug,omitempty"`
	FromSessionID      string        `json:"from_session_id,omitempty"`
	SourceType         string        `json:"source_type"`
	SourceID           string        `json:"source_id,omitempty"`
	Message            string        `json:"message"`
	Status             MentionStatus `json:"status"`
	HandledBySessionID string        `json:"handled_by_session_id,omitempty"`
	ReadAt             *time.Time    `json:"read_at,omitempty"`
	CreatedAt          time.Time     `json:"created_at"`
	UpdatedAt          time.Time     `json:"updated_at"`
}

type ActivityEvent struct {
	ID             string         `json:"id"`
	ProjectID      string         `json:"project_id"`
	ActorRoleID    string         `json:"actor_role_id,omitempty"`
	ActorRoleSlug  string         `json:"actor_role_slug,omitempty"`
	ActorSessionID string         `json:"actor_session_id,omitempty"`
	ClientType     ClientType     `json:"client_type,omitempty"`
	Action         string         `json:"action"`
	TargetType     string         `json:"target_type"`
	TargetID       string         `json:"target_id"`
	CrossDomain    bool           `json:"cross_domain"`
	Summary        string         `json:"summary"`
	Payload        map[string]any `json:"payload,omitempty"`
	CreatedAt      time.Time      `json:"created_at"`
}

type InboxSummary struct {
	UnreadCount int       `json:"unread_count"`
	Latest      []Mention `json:"latest,omitempty"`
}

type WorkspaceOverview struct {
	Project         Project          `json:"project"`
	Roles           []Role           `json:"roles"`
	PinnedPosts     []BlackboardPost `json:"pinned_posts"`
	DAGStats        map[string]int   `json:"dag_stats"`
	ReadyNodes      []DAGNode        `json:"ready_nodes"`
	InProgressNodes []DAGNode        `json:"in_progress_nodes"`
	KnowledgeCount  int              `json:"knowledge_count"`
	StaleCount      int              `json:"stale_count"`
	UnreadMentions  int              `json:"unread_mentions"`
}

type TeamPresetRole struct {
	Slug        string       `json:"slug"`
	Name        string       `json:"name"`
	Description string       `json:"description"`
	Scope       RoleScope    `json:"scope"`
	Launcher    RoleLauncher `json:"launcher"`
}

type TeamPreset struct {
	ID          string           `json:"id"`
	Name        string           `json:"name"`
	Description string           `json:"description"`
	Roles       []TeamPresetRole `json:"roles"`
	Builtin     bool             `json:"builtin"`
	CreatedAt   time.Time        `json:"created_at"`
	UpdatedAt   time.Time        `json:"updated_at"`
}

type ApplyTeamPresetResult struct {
	PresetName string   `json:"preset_name"`
	Created    []string `json:"created"`
	Updated    []string `json:"updated"`
	Skipped    []string `json:"skipped"`
}
