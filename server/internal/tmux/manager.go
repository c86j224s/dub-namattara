package tmux

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"

	"dub-namattara/server/internal/domain"
)

const defaultGracefulTimeout = 1500 * time.Millisecond

type Runner interface {
	LookPath(file string) (string, error)
	Run(ctx context.Context, name string, args ...string) (stdout, stderr string, err error)
}

type osExecRunner struct{}

func (osExecRunner) LookPath(file string) (string, error) {
	return exec.LookPath(file)
}

func (osExecRunner) Run(ctx context.Context, name string, args ...string) (string, string, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	err := cmd.Run()
	return outBuf.String(), errBuf.String(), err
}

type Manager struct {
	MCPBaseURL            string
	Runner                Runner
	GracefulTimeout       time.Duration
	CodexSessionsDir      string
	AgyBrainDir           string
	SessionDetectTimeout  time.Duration
	SessionDetectInterval time.Duration

	watcherMu  sync.Mutex
	watcherSeq uint64
	watchers   map[string]watcherEntry
}

func NewManager(mcpBaseURL string) *Manager {
	u := strings.TrimSpace(mcpBaseURL)
	if u == "" {
		u = "http://127.0.0.1:8787/mcp"
	}
	return &Manager{
		MCPBaseURL:      u,
		Runner:          osExecRunner{},
		GracefulTimeout: defaultGracefulTimeout,
	}
}

func (m *Manager) runner() Runner {
	if m != nil && m.Runner != nil {
		return m.Runner
	}
	return osExecRunner{}
}

func (m *Manager) gracefulTimeout() time.Duration {
	if m != nil && m.GracefulTimeout > 0 {
		return m.GracefulTimeout
	}
	return defaultGracefulTimeout
}

type WindowStatus struct {
	RoleID         string `json:"role_id"`
	RoleSlug       string `json:"role_slug"`
	WindowName     string `json:"window_name"`
	Agent          string `json:"agent"`
	PermissionMode string `json:"permission_mode"`
	Workdir        string `json:"workdir"`
	Running        bool   `json:"running"`
	Dead           bool   `json:"dead"`
	ExitCode       int    `json:"exit_code,omitempty"`
	PaneCommand    string `json:"pane_command,omitempty"`
	PanePID        string `json:"pane_pid,omitempty"`
	CanResume      bool   `json:"can_resume"`
	LastSessionID  string `json:"last_session_id,omitempty"`
}

type ProjectStatus struct {
	TmuxAvailable  bool           `json:"tmux_available"`
	SessionName    string         `json:"session_name"`
	SessionRunning bool           `json:"session_running"`
	AttachCommand  string         `json:"attach_command"`
	Windows        []WindowStatus `json:"windows"`
}

type StartOptions struct {
	Resume              bool
	HasHistory          map[string]bool
	OnSessionIDAssigned func(roleID, cliSessionID string)
}

type StartResult struct {
	Started []string          `json:"started"`
	Resumed []string          `json:"resumed"`
	Skipped []string          `json:"skipped"`
	Errors  map[string]string `json:"errors,omitempty"`
	Status  ProjectStatus     `json:"status"`
}

type StopResult struct {
	Stopped      []string      `json:"stopped"`
	StillRunning []string      `json:"still_running,omitempty"`
	Forced       bool          `json:"forced"`
	Status       ProjectStatus `json:"status"`
}

type rawPane struct {
	WindowName string
	PanePID    string
	Command    string
	Dead       bool
	ExitCode   int
}

func IsLaunchableRole(r domain.Role) bool {
	slug := strings.ToLower(strings.TrimSpace(r.Slug))
	return !r.IsHuman && slug != "human" && slug != "chief" && slug != ""
}

func sanitizeTmuxName(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	var b strings.Builder
	for _, r := range s {
		switch {
		case (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || r == '-' || r == '_':
			b.WriteRune(r)
		case r == ' ' || r == '.' || r == ':' || r == '/':
			b.WriteByte('-')
		}
	}
	res := strings.Trim(b.String(), "-")
	if res == "" {
		return "default"
	}
	return res
}

func SessionName(projectSlug string) string {
	return "dub-" + sanitizeTmuxName(projectSlug)
}

func WindowName(roleSlug string) string {
	return sanitizeTmuxName(roleSlug)
}

func normalizeAgent(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "", "claude", "claude-code":
		return "claude"
	case "codex":
		return "codex"
	case "antigravity", "agy":
		return "antigravity"
	case "grok", "grok-build", "grok_build":
		return "grok-build"
	default:
		return strings.ToLower(strings.TrimSpace(raw))
	}
}

func normalizePermissionMode(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "", "unattended":
		return "unattended"
	case "safe", "auto", "full-danger":
		return strings.ToLower(strings.TrimSpace(raw))
	default:
		return "unattended"
	}
}

func expandHome(p string) string {
	p = strings.TrimSpace(p)
	if p == "" {
		return ""
	}
	if p == "~" || strings.HasPrefix(p, "~/") {
		if home, err := os.UserHomeDir(); err == nil && home != "" {
			if p == "~" {
				return home
			}
			return filepath.Join(home, p[2:])
		}
	}
	return p
}

func ResolveWorkdir(proj domain.Project, role domain.Role) string {
	projRoot := filepath.Clean(expandHome(proj.RootPath))
	if strings.TrimSpace(proj.RootPath) == "" {
		projRoot = ""
	}

	resolveCandidate := func(raw string) string {
		cand := expandHome(raw)
		if cand == "" {
			return ""
		}
		if !filepath.IsAbs(cand) && projRoot != "" {
			cand = filepath.Join(projRoot, cand)
		}
		cand = filepath.Clean(cand)
		if st, err := os.Stat(cand); err == nil {
			if st.IsDir() {
				return cand
			}
			return filepath.Dir(cand)
		}
		return ""
	}

	if d := resolveCandidate(role.Launcher.Workdir); d != "" {
		return d
	}
	if projRoot != "" {
		if d := resolveCandidate(projRoot); d != "" {
			return d
		}
	}
	for _, sp := range role.Scope.Paths {
		if d := resolveCandidate(sp); d != "" {
			return d
		}
	}
	if cwd, err := os.Getwd(); err == nil && cwd != "" {
		return cwd
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		return home
	}
	return "/"
}

func shellQuote(s string) string {
	if s == "" {
		return "''"
	}
	return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'"
}

func BuildAgentCommand(mcpBaseURL string, proj domain.Project, role domain.Role, workdir string, resume bool, assignedSessionID string) (string, string, error) {
	baseURL := strings.TrimSpace(mcpBaseURL)
	if baseURL == "" {
		baseURL = "http://127.0.0.1:8787/mcp"
	}
	agent := normalizeAgent(role.Launcher.Agent)
	perm := normalizePermissionMode(role.Launcher.PermissionMode)
	model := strings.TrimSpace(role.Launcher.Model)
	effort := strings.TrimSpace(role.Launcher.Effort)
	lastID := strings.TrimSpace(role.Launcher.LastSessionID)
	label := "tmux-" + role.Slug

	var clientType string
	switch agent {
	case "claude":
		clientType = string(domain.ClientClaudeCode)
	case "codex":
		clientType = string(domain.ClientCodex)
	case "antigravity":
		clientType = string(domain.ClientAntigravity)
	case "grok-build":
		clientType = string(domain.ClientGrokBuild)
	default:
		return "", "", fmt.Errorf("%w: unsupported agent %q (expected claude, codex, antigravity, or grok-build)", domain.ErrInvalidInput, role.Launcher.Agent)
	}

	u, err := url.Parse(baseURL)
	if err != nil {
		return "", "", fmt.Errorf("invalid mcp base url: %w", err)
	}
	q := u.Query()
	q.Set("project", proj.Slug)
	q.Set("role", role.Slug)
	q.Set("client", clientType)
	q.Set("label", label)
	if model != "" {
		q.Set("model", model)
	}
	if effort != "" {
		q.Set("effort", effort)
	}
	u.RawQuery = q.Encode()
	mcpURL := u.String()

	var prompt string
	if resume {
		prompt = fmt.Sprintf(
			"Resuming your session on dub-namattara project %q as role '@%s'. Call role_attach(project=%q, role=%q, client_type=%q, client_label=%q) first to re-bind after reconnect, check inbox_list(status='unread') and workspace_overview, continue pending work, and stay on standby polling inbox_wait(timeout_seconds=120). If you ever get blocked by a tool, permission, environment error, or missing decision, report the blocker via mention_send (to @chief or @human) and/or work_log_add(kind='blocker'), do NOT end your turn idle, and immediately keep calling inbox_wait(timeout_seconds=120) until unblocked.",
			proj.Slug, role.Slug, proj.Slug, role.Slug, clientType, label,
		)
	} else {
		prompt = fmt.Sprintf(
			"You are working on dub-namattara project %q as role '@%s'. Ensure attached via role_attach(project=%q, role=%q, client_type=%q, client_label=%q) if needed, check workspace_overview and inbox_list(status='unread') now, handle any unread mentions or ready tasks assigned to @%s, and then stay on standby polling inbox_wait(timeout_seconds=120). If you ever get blocked by a tool, permission, environment error, or missing decision, report the blocker via mention_send (to @chief or @human) and/or work_log_add(kind='blocker'), do NOT end your turn idle, and immediately keep calling inbox_wait(timeout_seconds=120) until unblocked.",
			proj.Slug, role.Slug, proj.Slug, role.Slug, clientType, label, role.Slug,
		)
	}

	switch agent {
	case "claude":
		mcpCfgObj := map[string]any{
			"mcpServers": map[string]any{
				"dub-namattara": map[string]any{
					"type": "http",
					"url":  mcpURL,
				},
			},
		}
		mcpCfgBytes, _ := json.Marshal(mcpCfgObj)
		var permFlags []string
		switch perm {
		case "safe":
			permFlags = []string{"--permission-mode", "acceptEdits"}
		case "auto":
			permFlags = []string{"--permission-mode", "auto"}
		default: // unattended / full-danger
			permFlags = []string{"--permission-mode", "bypassPermissions"}
		}

		parts := []string{"env", "-u", "CLAUDECODE", "claude"}
		var outSessionID string
		if resume {
			if lastID != "" {
				parts = append(parts, "--resume", shellQuote(lastID))
				outSessionID = lastID
			} else {
				parts = append(parts, "--continue")
			}
		} else {
			sessID := strings.TrimSpace(assignedSessionID)
			if sessID == "" {
				sessID = uuid.NewString()
			}
			parts = append(parts, "--session-id", shellQuote(sessID))
			outSessionID = sessID
		}
		parts = append(parts,
			"--mcp-config", shellQuote(string(mcpCfgBytes)),
			"-n", shellQuote(proj.Slug+"-"+role.Slug),
		)
		if model != "" {
			parts = append(parts, "--model", shellQuote(model))
		}
		if effort != "" {
			parts = append(parts, "--effort", shellQuote(effort))
		}
		parts = append(parts, permFlags...)
		parts = append(parts, shellQuote(prompt))
		return strings.Join(parts, " "), outSessionID, nil

	case "codex":
		var permFlags []string
		switch perm {
		case "safe":
			permFlags = []string{"-a", "on-request", "-s", "workspace-write"}
		case "auto":
			permFlags = []string{"--approve-for-me"}
		case "full-danger":
			permFlags = []string{"--dangerously-bypass-approvals-and-sandbox"}
		default: // unattended
			permFlags = []string{"-a", "never", "-s", "workspace-write"}
		}

		common := []string{
			"-c", shellQuote(fmt.Sprintf(`mcp_servers.dub_namattara.url=%q`, mcpURL)),
			"-c", shellQuote(fmt.Sprintf(`projects.%q.trust_level="trusted"`, workdir)),
			"-C", shellQuote(workdir),
		}
		if model != "" {
			common = append(common, "-m", shellQuote(model))
		}
		if effort != "" {
			common = append(common, "-c", shellQuote(fmt.Sprintf(`model_reasoning_effort=%q`, effort)))
		}
		common = append(common, permFlags...)

		parts := []string{"codex"}
		var outSessionID string
		if resume {
			parts = append(parts, "resume")
			parts = append(parts, common...)
			if lastID != "" {
				parts = append(parts, shellQuote(lastID))
				outSessionID = lastID
			} else {
				parts = append(parts, "--last")
			}
		} else {
			parts = append(parts, common...)
		}
		parts = append(parts, shellQuote(prompt))
		return strings.Join(parts, " "), outSessionID, nil

	case "antigravity":
		var permFlags []string
		switch perm {
		case "safe":
			permFlags = []string{"--mode", "accept-edits"}
		case "auto":
			permFlags = []string{"--mode", "auto"}
		default: // unattended / full-danger
			permFlags = []string{"--dangerously-skip-permissions"}
		}

		mcpPrefix := fmt.Sprintf("{ agy mcp list 2>/dev/null | grep -q 'dub-namattara' || agy mcp add dub-namattara %s; }", shellQuote(baseURL))
		agyParts := []string{"agy"}
		var outSessionID string
		if resume {
			if lastID != "" {
				agyParts = append(agyParts, "--resume", shellQuote(lastID))
				outSessionID = lastID
			} else {
				agyParts = append(agyParts, "--continue")
			}
		}
		if model != "" {
			agyParts = append(agyParts, "--model", shellQuote(model))
		}
		if effort != "" {
			agyParts = append(agyParts, "--effort", shellQuote(effort))
		}
		agyParts = append(agyParts, permFlags...)
		agyParts = append(agyParts, "-i", shellQuote(prompt))
		return mcpPrefix + " && " + strings.Join(agyParts, " "), outSessionID, nil

	case "grok-build":
		var permFlags []string
		switch perm {
		case "safe":
			permFlags = []string{"--permission-mode", "acceptEdits"}
		case "auto":
			permFlags = []string{"--permission-mode", "auto"}
		default: // unattended / full-danger
			permFlags = []string{"--permission-mode", "bypassPermissions", "--always-approve"}
		}

		mcpPrefix := fmt.Sprintf("{ grok mcp list 2>/dev/null | grep -q 'dub-namattara' || grok mcp add --transport http dub-namattara %s; }", shellQuote(baseURL))
		grokParts := []string{"grok"}
		var outSessionID string
		if resume {
			if lastID != "" {
				grokParts = append(grokParts, "--resume", shellQuote(lastID))
				outSessionID = lastID
			} else {
				grokParts = append(grokParts, "--continue")
			}
		} else {
			sessID := strings.TrimSpace(assignedSessionID)
			if sessID == "" {
				sessID = uuid.NewString()
			}
			grokParts = append(grokParts, "--session-id", shellQuote(sessID))
			outSessionID = sessID
		}
		grokParts = append(grokParts, "--cwd", shellQuote(workdir))
		if model != "" {
			grokParts = append(grokParts, "--model", shellQuote(model))
		}
		if effort != "" {
			grokParts = append(grokParts, "--reasoning-effort", shellQuote(effort))
		}
		grokParts = append(grokParts, permFlags...)
		grokParts = append(grokParts, shellQuote(prompt))
		return mcpPrefix + " && " + strings.Join(grokParts, " "), outSessionID, nil
	}

	return "", "", nil
}

func (m *Manager) hasSession(ctx context.Context, sess string) bool {
	_, _, err := m.runner().Run(ctx, "tmux", "has-session", "-t", sess)
	return err == nil
}

func (m *Manager) listWindows(ctx context.Context, sess string) (map[string]rawPane, error) {
	out, stderr, err := m.runner().Run(ctx, "tmux", "list-windows", "-t", sess, "-F", "#{window_name}\t#{pane_pid}\t#{pane_current_command}\t#{pane_dead}\t#{pane_dead_status}")
	if err != nil {
		msg := strings.ToLower(stderr + " " + err.Error())
		if strings.Contains(msg, "can't find session") || strings.Contains(msg, "no server running") || strings.Contains(msg, "session not found") {
			return map[string]rawPane{}, nil
		}
		return nil, fmt.Errorf("tmux list-windows: %s (%w)", strings.TrimSpace(stderr), err)
	}
	res := make(map[string]rawPane)
	trimmed := strings.TrimRight(out, "\r\n")
	if strings.TrimSpace(trimmed) == "" {
		return res, nil
	}
	for _, line := range strings.Split(trimmed, "\n") {
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols := strings.Split(line, "\t")
		if len(cols) < 4 {
			continue
		}
		exitCode := 0
		if len(cols) >= 5 {
			exitCode, _ = strconv.Atoi(strings.TrimSpace(cols[4]))
		}
		res[cols[0]] = rawPane{
			WindowName: cols[0],
			PanePID:    cols[1],
			Command:    cols[2],
			Dead:       strings.TrimSpace(cols[3]) == "1",
			ExitCode:   exitCode,
		}
	}
	return res, nil
}

func (m *Manager) ListRunningSessions(ctx context.Context) map[string]int {
	res := make(map[string]int)
	if m == nil {
		return res
	}
	if _, err := m.runner().LookPath("tmux"); err != nil {
		return res
	}
	out, _, err := m.runner().Run(ctx, "tmux", "list-sessions", "-F", "#{session_name}\t#{session_windows}")
	if err != nil {
		return res
	}
	trimmed := strings.TrimRight(out, "\r\n")
	if trimmed == "" {
		return res
	}
	for _, line := range strings.Split(trimmed, "\n") {
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols := strings.Split(line, "\t")
		if len(cols) < 2 {
			continue
		}
		name := strings.TrimSpace(cols[0])
		if name == "" {
			continue
		}
		wins, _ := strconv.Atoi(strings.TrimSpace(cols[1]))
		res[name] = wins
	}
	return res
}

func (m *Manager) Status(ctx context.Context, proj domain.Project, roles []domain.Role, hasHistory map[string]bool) ProjectStatus {
	sess := SessionName(proj.Slug)
	st := ProjectStatus{
		SessionName:   sess,
		AttachCommand: "tmux attach -t " + sess,
		Windows:       make([]WindowStatus, 0),
	}
	if _, err := m.runner().LookPath("tmux"); err != nil {
		return st
	}
	st.TmuxAvailable = true

	var panes map[string]rawPane
	if m.hasSession(ctx, sess) {
		st.SessionRunning = true
		if listed, err := m.listWindows(ctx, sess); err == nil {
			panes = listed
		}
	}
	if panes == nil {
		panes = map[string]rawPane{}
	}

	for _, r := range roles {
		if !IsLaunchableRole(r) {
			continue
		}
		win := WindowName(r.Slug)
		ws := WindowStatus{
			RoleID:         r.ID,
			RoleSlug:       r.Slug,
			WindowName:     win,
			Agent:          normalizeAgent(r.Launcher.Agent),
			PermissionMode: normalizePermissionMode(r.Launcher.PermissionMode),
			Workdir:        ResolveWorkdir(proj, r),
			CanResume:      strings.TrimSpace(r.Launcher.LastSessionID) != "" || hasHistory[r.ID],
			LastSessionID:  strings.TrimSpace(r.Launcher.LastSessionID),
		}
		if p, ok := panes[win]; ok {
			ws.Dead = p.Dead
			ws.Running = !p.Dead
			ws.ExitCode = p.ExitCode
			ws.PaneCommand = p.Command
			ws.PanePID = p.PanePID
		}
		st.Windows = append(st.Windows, ws)
	}
	return st
}

func (m *Manager) StartRole(ctx context.Context, proj domain.Project, role domain.Role, opts StartOptions) (action string, err error) {
	if !IsLaunchableRole(role) {
		return "", fmt.Errorf("%w: role @%s is excluded from tmux launch", domain.ErrInvalidInput, role.Slug)
	}
	if _, err := m.runner().LookPath("tmux"); err != nil {
		return "", fmt.Errorf("tmux binary not found in PATH: %w", err)
	}

	sess := SessionName(proj.Slug)
	win := WindowName(role.Slug)
	hasSess := m.hasSession(ctx, sess)
	var existing rawPane
	var hasWin bool
	if hasSess {
		panes, lErr := m.listWindows(ctx, sess)
		if lErr == nil {
			existing, hasWin = panes[win]
		}
		if hasWin && !existing.Dead {
			return "skipped", nil
		}
	}

	canResume := strings.TrimSpace(role.Launcher.LastSessionID) != "" || opts.HasHistory[role.ID]
	effectiveResume := opts.Resume && canResume
	workdir := ResolveWorkdir(proj, role)
	cmdStr, assignedID, err := BuildAgentCommand(m.MCPBaseURL, proj, role, workdir, effectiveResume, "")
	if err != nil {
		return "", err
	}

	m.cancelWatcher(proj.ID, role.ID)
	launchTime := time.Now().Add(-2 * time.Second)

	switch {
	case !hasSess:
		if _, stderr, rErr := m.runner().Run(ctx, "tmux", "new-session", "-d", "-s", sess, "-n", win, "-c", workdir, "sh", "-lc", cmdStr); rErr != nil {
			return "", fmt.Errorf("tmux new-session failed: %s (%w)", strings.TrimSpace(stderr), rErr)
		}
		_, _, _ = m.runner().Run(ctx, "tmux", "set-option", "-t", sess, "remain-on-exit", "on")
	case hasWin && existing.Dead:
		if _, stderr, rErr := m.runner().Run(ctx, "tmux", "respawn-window", "-k", "-t", sess+":"+win, "-c", workdir, "sh", "-lc", cmdStr); rErr != nil {
			return "", fmt.Errorf("tmux respawn-window failed: %s (%w)", strings.TrimSpace(stderr), rErr)
		}
	default:
		if _, stderr, rErr := m.runner().Run(ctx, "tmux", "new-window", "-d", "-t", sess, "-n", win, "-c", workdir, "sh", "-lc", cmdStr); rErr != nil {
			return "", fmt.Errorf("tmux new-window failed: %s (%w)", strings.TrimSpace(stderr), rErr)
		}
	}

	if opts.OnSessionIDAssigned != nil {
		if assignedID != "" && assignedID != strings.TrimSpace(role.Launcher.LastSessionID) {
			opts.OnSessionIDAssigned(role.ID, assignedID)
		} else if assignedID == "" {
			agent := normalizeAgent(role.Launcher.Agent)
			if agent == "codex" || agent == "antigravity" {
				m.startSessionIDWatcher(proj, role, agent, launchTime, opts.OnSessionIDAssigned)
			}
		}
	}
	if effectiveResume {
		return "resumed", nil
	}
	return "started", nil
}

func (m *Manager) StartAll(ctx context.Context, proj domain.Project, roles []domain.Role, opts StartOptions) (StartResult, error) {
	res := StartResult{
		Started: make([]string, 0),
		Resumed: make([]string, 0),
		Skipped: make([]string, 0),
		Errors:  make(map[string]string),
	}
	for _, r := range roles {
		if !IsLaunchableRole(r) {
			continue
		}
		action, err := m.StartRole(ctx, proj, r, opts)
		if err != nil {
			res.Errors[r.Slug] = err.Error()
			continue
		}
		switch action {
		case "started":
			res.Started = append(res.Started, r.Slug)
		case "resumed":
			res.Resumed = append(res.Resumed, r.Slug)
		default:
			res.Skipped = append(res.Skipped, r.Slug)
		}
	}
	res.Status = m.Status(ctx, proj, roles, opts.HasHistory)
	return res, nil
}

func (m *Manager) sendGracefulInterrupt(ctx context.Context, target string) {
	_, _, _ = m.runner().Run(ctx, "tmux", "send-keys", "-t", target, "C-c")
	select {
	case <-ctx.Done():
		return
	case <-time.After(120 * time.Millisecond):
	}
	_, _, _ = m.runner().Run(ctx, "tmux", "send-keys", "-t", target, "C-c")
	_, _, _ = m.runner().Run(ctx, "tmux", "send-keys", "-t", target, "C-d")
}

func (m *Manager) StopRole(ctx context.Context, proj domain.Project, role domain.Role, roles []domain.Role, hasHistory map[string]bool, force bool) (StopResult, error) {
	m.cancelWatcher(proj.ID, role.ID)
	res := StopResult{
		Stopped: make([]string, 0),
		Forced:  force,
	}
	if _, err := m.runner().LookPath("tmux"); err != nil {
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}
	sess := SessionName(proj.Slug)
	win := WindowName(role.Slug)
	target := sess + ":" + win

	if !m.hasSession(ctx, sess) {
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}
	panes, err := m.listWindows(ctx, sess)
	if err != nil {
		return res, err
	}
	pane, exists := panes[win]
	if !exists {
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}

	if force || pane.Dead {
		if _, stderr, kErr := m.runner().Run(ctx, "tmux", "kill-window", "-t", target); kErr != nil {
			msg := strings.ToLower(stderr + " " + kErr.Error())
			if !strings.Contains(msg, "can't find window") && !strings.Contains(msg, "can't find session") {
				return res, fmt.Errorf("tmux kill-window failed: %s (%w)", strings.TrimSpace(stderr), kErr)
			}
		}
		res.Stopped = append(res.Stopped, role.Slug)
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}

	m.sendGracefulInterrupt(ctx, target)
	deadline := time.Now().Add(m.gracefulTimeout())
	exited := false
	for time.Now().Before(deadline) {
		curPanes, lErr := m.listWindows(ctx, sess)
		if lErr != nil {
			break
		}
		p, ok := curPanes[win]
		if !ok || p.Dead {
			exited = true
			break
		}
		select {
		case <-ctx.Done():
			res.StillRunning = []string{role.Slug}
			res.Status = m.Status(ctx, proj, roles, hasHistory)
			return res, ctx.Err()
		case <-time.After(100 * time.Millisecond):
		}
	}

	if exited {
		_, _, _ = m.runner().Run(ctx, "tmux", "kill-window", "-t", target)
		res.Stopped = append(res.Stopped, role.Slug)
	} else {
		res.StillRunning = []string{role.Slug}
	}
	res.Status = m.Status(ctx, proj, roles, hasHistory)
	return res, nil
}

func (m *Manager) StopAll(ctx context.Context, proj domain.Project, roles []domain.Role, hasHistory map[string]bool, force bool) (StopResult, error) {
	for _, r := range roles {
		m.cancelWatcher(proj.ID, r.ID)
	}
	res := StopResult{
		Stopped: make([]string, 0),
		Forced:  force,
	}
	if _, err := m.runner().LookPath("tmux"); err != nil {
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}
	sess := SessionName(proj.Slug)
	if !m.hasSession(ctx, sess) {
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}
	panes, err := m.listWindows(ctx, sess)
	if err != nil {
		return res, err
	}

	if force {
		if _, stderr, kErr := m.runner().Run(ctx, "tmux", "kill-session", "-t", sess); kErr != nil {
			return res, fmt.Errorf("tmux kill-session failed: %s (%w)", strings.TrimSpace(stderr), kErr)
		}
		for _, r := range roles {
			if !IsLaunchableRole(r) {
				continue
			}
			if _, ok := panes[WindowName(r.Slug)]; ok {
				res.Stopped = append(res.Stopped, r.Slug)
			}
		}
		res.Status = m.Status(ctx, proj, roles, hasHistory)
		return res, nil
	}

	winToSlug := make(map[string]string, len(roles))
	for _, r := range roles {
		if IsLaunchableRole(r) {
			winToSlug[WindowName(r.Slug)] = r.Slug
		}
	}
	for win, p := range panes {
		if !p.Dead {
			m.sendGracefulInterrupt(ctx, sess+":"+win)
		}
	}

	deadline := time.Now().Add(m.gracefulTimeout())
	for time.Now().Before(deadline) {
		cur, lErr := m.listWindows(ctx, sess)
		if lErr != nil {
			break
		}
		anyAlive := false
		for _, p := range cur {
			if !p.Dead {
				anyAlive = true
				break
			}
		}
		if !anyAlive {
			break
		}
		select {
		case <-ctx.Done():
			res.Status = m.Status(ctx, proj, roles, hasHistory)
			return res, ctx.Err()
		case <-time.After(100 * time.Millisecond):
		}
	}

	afterPanes, _ := m.listWindows(ctx, sess)
	anyAlive := false
	for win, p := range afterPanes {
		slug := winToSlug[win]
		if slug == "" {
			slug = win
		}
		if p.Dead {
			_, _, _ = m.runner().Run(ctx, "tmux", "kill-window", "-t", sess+":"+win)
			res.Stopped = append(res.Stopped, slug)
		} else {
			anyAlive = true
			res.StillRunning = append(res.StillRunning, slug)
		}
	}
	for win := range panes {
		if _, stillThere := afterPanes[win]; !stillThere {
			slug := winToSlug[win]
			if slug == "" {
				slug = win
			}
			res.Stopped = append(res.Stopped, slug)
		}
	}
	if !anyAlive {
		_, _, _ = m.runner().Run(ctx, "tmux", "kill-session", "-t", sess)
	}
	res.Status = m.Status(ctx, proj, roles, hasHistory)
	return res, nil
}

func (m *Manager) CapturePane(ctx context.Context, proj domain.Project, role domain.Role, lines int) (string, error) {
	if _, err := m.runner().LookPath("tmux"); err != nil {
		return "", fmt.Errorf("tmux binary not found in PATH: %w", err)
	}
	if lines <= 0 {
		lines = 100
	}
	if lines < 20 {
		lines = 20
	}
	if lines > 500 {
		lines = 500
	}
	target := SessionName(proj.Slug) + ":" + WindowName(role.Slug)
	out, stderr, err := m.runner().Run(ctx, "tmux", "capture-pane", "-p", "-t", target, "-S", fmt.Sprintf("-%d", lines))
	if err != nil {
		return "", fmt.Errorf("tmux capture-pane failed: %s (%w)", strings.TrimSpace(stderr), err)
	}
	return out, nil
}

type SendKeysOptions struct {
	Text  string
	Key   string
	Enter bool
}

var allowedSpecialKeys = map[string]bool{
	"Enter":  true,
	"C-c":    true,
	"C-d":    true,
	"Escape": true,
	"Tab":    true,
	"Up":     true,
	"Down":   true,
	"Space":  true,
	"BSpace": true,
}

func (m *Manager) SendKeys(ctx context.Context, proj domain.Project, role domain.Role, opts SendKeysOptions) error {
	if !IsLaunchableRole(role) {
		return fmt.Errorf("%w: role @%s is not launchable in tmux", domain.ErrInvalidInput, role.Slug)
	}
	if _, err := m.runner().LookPath("tmux"); err != nil {
		return fmt.Errorf("tmux binary not found in PATH: %w", err)
	}
	sess := SessionName(proj.Slug)
	winName := WindowName(role.Slug)
	windows, err := m.listWindows(ctx, sess)
	if err != nil {
		return err
	}
	if _, ok := windows[winName]; !ok {
		return fmt.Errorf("%w: tmux window %s:%s is not running", domain.ErrNotFound, sess, winName)
	}
	target := sess + ":" + winName

	key := strings.TrimSpace(opts.Key)
	if key != "" {
		if !allowedSpecialKeys[key] {
			return fmt.Errorf("%w: unsupported key %q", domain.ErrInvalidInput, key)
		}
		if _, stderr, err := m.runner().Run(ctx, "tmux", "send-keys", "-t", target, key); err != nil {
			return fmt.Errorf("tmux send-keys failed: %s (%w)", strings.TrimSpace(stderr), err)
		}
		return nil
	}

	if opts.Text != "" {
		if _, stderr, err := m.runner().Run(ctx, "tmux", "send-keys", "-t", target, "-l", "--", opts.Text); err != nil {
			return fmt.Errorf("tmux send-keys failed: %s (%w)", strings.TrimSpace(stderr), err)
		}
		if opts.Enter {
			if _, stderr, err := m.runner().Run(ctx, "tmux", "send-keys", "-t", target, "Enter"); err != nil {
				return fmt.Errorf("tmux send-keys Enter failed: %s (%w)", strings.TrimSpace(stderr), err)
			}
		}
		return nil
	}

	if opts.Enter {
		if _, stderr, err := m.runner().Run(ctx, "tmux", "send-keys", "-t", target, "Enter"); err != nil {
			return fmt.Errorf("tmux send-keys Enter failed: %s (%w)", strings.TrimSpace(stderr), err)
		}
		return nil
	}

	return fmt.Errorf("%w: text, key, or enter is required", domain.ErrInvalidInput)
}
