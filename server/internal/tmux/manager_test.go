package tmux_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"dub-namattara/server/internal/domain"
	"dub-namattara/server/internal/tmux"
)

type mockCall struct {
	name string
	args []string
}

type mockPaneState struct {
	dead     bool
	exitCode int
	command  string
	pid      string
}

type mockRunner struct {
	hasTmux         bool
	sessionRunning  bool
	sessionName     string
	windows         map[string]mockPaneState
	calls           []mockCall
	killOnInterrupt bool
	captureText     string
}

func (r *mockRunner) LookPath(file string) (string, error) {
	if !r.hasTmux {
		return "", errors.New("not found")
	}
	return "/opt/homebrew/bin/" + file, nil
}

func (r *mockRunner) Run(_ context.Context, name string, args ...string) (string, string, error) {
	r.calls = append(r.calls, mockCall{name: name, args: append([]string(nil), args...)})
	if len(args) == 0 {
		return "", "no subcommand", errors.New("no subcommand")
	}
	switch args[0] {
	case "list-sessions":
		if !r.sessionRunning {
			return "", "no server running", errors.New("exit status 1")
		}
		name := r.sessionName
		if name == "" {
			name = "dub-alpha"
		}
		return name + "\t" + string(rune('0'+len(r.windows))) + "\n", "", nil
	case "has-session":
		if r.sessionRunning {
			return "", "", nil
		}
		return "", "can't find session", errors.New("exit status 1")
	case "list-windows":
		if !r.sessionRunning {
			return "", "can't find session", errors.New("exit status 1")
		}
		var lines []string
		for win, p := range r.windows {
			deadFlag := "0"
			exitStr := ""
			if p.dead {
				deadFlag = "1"
				exitStr = "0"
			}
			lines = append(lines, strings.Join([]string{win, p.pid, p.command, deadFlag, exitStr}, "\t"))
		}
		return strings.Join(lines, "\n") + "\n", "", nil
	case "new-session":
		r.sessionRunning = true
		if r.windows == nil {
			r.windows = make(map[string]mockPaneState)
		}
		win := flagValue(args, "-n")
		r.windows[win] = mockPaneState{pid: "1001", command: "sh"}
		return "", "", nil
	case "set-option":
		return "", "", nil
	case "new-window":
		win := flagValue(args, "-n")
		r.windows[win] = mockPaneState{pid: "1002", command: "sh"}
		return "", "", nil
	case "respawn-window":
		win := strings.Split(flagValue(args, "-t"), ":")[1]
		r.windows[win] = mockPaneState{pid: "1003", command: "sh", dead: false}
		return "", "", nil
	case "send-keys":
		if r.killOnInterrupt && len(args) > 0 && args[len(args)-1] == "C-d" {
			target := flagValue(args, "-t")
			parts := strings.Split(target, ":")
			if len(parts) == 2 {
				p := r.windows[parts[1]]
				p.dead = true
				r.windows[parts[1]] = p
			}
		}
		return "", "", nil
	case "kill-window":
		target := flagValue(args, "-t")
		parts := strings.Split(target, ":")
		if len(parts) == 2 {
			delete(r.windows, parts[1])
		}
		if len(r.windows) == 0 {
			r.sessionRunning = false
		}
		return "", "", nil
	case "kill-session":
		r.windows = map[string]mockPaneState{}
		r.sessionRunning = false
		return "", "", nil
	case "capture-pane":
		return r.captureText, "", nil
	}
	return "", "", nil
}

func flagValue(args []string, flag string) string {
	for i := 0; i < len(args)-1; i++ {
		if args[i] == flag {
			return args[i+1]
		}
	}
	return ""
}

func TestIsLaunchableRole(t *testing.T) {
	if tmux.IsLaunchableRole(domain.Role{Slug: "human", IsHuman: true}) {
		t.Fatal("expected human to not be launchable")
	}
	if tmux.IsLaunchableRole(domain.Role{Slug: "chief"}) {
		t.Fatal("expected chief to not be launchable")
	}
	if !tmux.IsLaunchableRole(domain.Role{Slug: "backend"}) {
		t.Fatal("expected backend to be launchable")
	}
}

func TestBuildAgentCommandAllCLIs(t *testing.T) {
	proj := domain.Project{Slug: "alpha", Name: "Alpha"}

	// 1. Claude fresh & resume
	be := domain.Role{
		Slug: "backend",
		Launcher: domain.RoleLauncher{
			Agent:          "claude",
			Model:          "claude-opus-4-6",
			Effort:         "high",
			PermissionMode: "unattended",
		},
	}
	cmdFresh, sessID, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, be, "/tmp/work", false, "")
	if err != nil {
		t.Fatalf("claude fresh err: %v", err)
	}
	if sessID == "" {
		t.Fatal("expected generated UUID for fresh claude launch")
	}
	for _, want := range []string{"env -u CLAUDECODE claude", "--session-id", "--permission-mode bypassPermissions", "--model 'claude-opus-4-6'", "--effort 'high'", "--mcp-config"} {
		if !strings.Contains(cmdFresh, want) {
			t.Fatalf("claude fresh cmd missing %q:\n%s", want, cmdFresh)
		}
	}

	be.Launcher.LastSessionID = "11111111-2222-3333-4444-555555555555"
	cmdResume, resID, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, be, "/tmp/work", true, "")
	if err != nil || resID != be.Launcher.LastSessionID || !strings.Contains(cmdResume, "--resume '11111111-2222-3333-4444-555555555555'") {
		t.Fatalf("unexpected claude resume: id=%q err=%v cmd=%s", resID, err, cmdResume)
	}

	be.Launcher.LastSessionID = ""
	be.Launcher.PermissionMode = "safe"
	cmdContinue, _, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, be, "/tmp/work", true, "")
	if err != nil || !strings.Contains(cmdContinue, "--continue") || !strings.Contains(cmdContinue, "--permission-mode acceptEdits") {
		t.Fatalf("unexpected claude continue/safe cmd: %v %s", err, cmdContinue)
	}

	// 2. Codex fresh & resume
	fe := domain.Role{
		Slug: "frontend",
		Launcher: domain.RoleLauncher{
			Agent:          "codex",
			Model:          "gpt-5.3-codex",
			Effort:         "xhigh",
			PermissionMode: "unattended",
		},
	}
	codexCmd, _, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, fe, "/tmp/fe", false, "")
	if err != nil {
		t.Fatalf("codex err: %v", err)
	}
	for _, want := range []string{"codex -c", "mcp_servers.dub_namattara.url=", `projects."/tmp/fe".trust_level="trusted"`, "-C '/tmp/fe'", "-m 'gpt-5.3-codex'", "model_reasoning_effort=", "-a never -s workspace-write"} {
		if !strings.Contains(codexCmd, want) {
			t.Fatalf("codex cmd missing %q:\n%s", want, codexCmd)
		}
	}
	codexResume, _, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, fe, "/tmp/fe", true, "")
	if err != nil || !strings.Contains(codexResume, "codex resume ") || !strings.Contains(codexResume, "--last") {
		t.Fatalf("unexpected codex resume cmd: %v %s", err, codexResume)
	}

	// 3. Antigravity fresh & resume
	qa := domain.Role{
		Slug: "qa",
		Launcher: domain.RoleLauncher{
			Agent:          "antigravity",
			Model:          "gemini-3-pro",
			Effort:         "medium",
			PermissionMode: "unattended",
			LastSessionID:  "agy-conv-99",
		},
	}
	agyCmd, agyResID, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, qa, "/tmp/qa", true, "")
	if err != nil || agyResID != "agy-conv-99" {
		t.Fatalf("antigravity err=%v resID=%q", err, agyResID)
	}
	for _, want := range []string{"agy mcp list", "agy mcp add dub-namattara", "&& agy", "--resume 'agy-conv-99'", "--model 'gemini-3-pro'", "--effort 'medium'", "--dangerously-skip-permissions", " -i "} {
		if !strings.Contains(agyCmd, want) {
			t.Fatalf("antigravity cmd missing %q:\n%s", want, agyCmd)
		}
	}

	// 4. Grok Build fresh & resume
	gb := domain.Role{
		Slug: "ops",
		Launcher: domain.RoleLauncher{
			Agent:          "grok-build",
			Model:          "grok-4",
			Effort:         "high",
			PermissionMode: "unattended",
		},
	}
	gbFresh, gbSessID, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, gb, "/tmp/ops", false, "")
	if err != nil || gbSessID == "" {
		t.Fatalf("grok-build fresh err=%v sessID=%q", err, gbSessID)
	}
	for _, want := range []string{"grok mcp list", "grok mcp add --transport http dub-namattara", "&& grok", "--session-id", "--cwd '/tmp/ops'", "--model 'grok-4'", "--reasoning-effort 'high'", "--permission-mode bypassPermissions --always-approve"} {
		if !strings.Contains(gbFresh, want) {
			t.Fatalf("grok-build fresh cmd missing %q:\n%s", want, gbFresh)
		}
	}
	gb.Launcher.LastSessionID = "gb-sess-77"
	gbRes, gbResID, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, gb, "/tmp/ops", true, "")
	if err != nil || gbResID != "gb-sess-77" || !strings.Contains(gbRes, "--resume 'gb-sess-77'") {
		t.Fatalf("unexpected grok-build resume: id=%q err=%v cmd=%s", gbResID, err, gbRes)
	}
	gb.Launcher.LastSessionID = ""
	gbCont, _, err := tmux.BuildAgentCommand("http://127.0.0.1:8787/mcp", proj, gb, "/tmp/ops", true, "")
	if err != nil || !strings.Contains(gbCont, "--continue") {
		t.Fatalf("expected --continue for grok-build resume without session id: err=%v cmd=%s", err, gbCont)
	}
}

func TestManagerLifecycleAndForceKill(t *testing.T) {
	ctx := context.Background()
	runner := &mockRunner{hasTmux: true, captureText: "waiting in inbox_wait"}
	mgr := &tmux.Manager{
		MCPBaseURL:      "http://127.0.0.1:8787/mcp",
		Runner:          runner,
		GracefulTimeout: 250 * time.Millisecond,
	}
	proj := domain.Project{ID: "p1", Slug: "alpha", Name: "Alpha"}
	roles := []domain.Role{
		{ID: "r-human", Slug: "human", IsHuman: true},
		{ID: "r-chief", Slug: "chief"},
		{ID: "r-be", Slug: "backend", Launcher: domain.RoleLauncher{Agent: "claude"}},
		{ID: "r-qa", Slug: "qa", Launcher: domain.RoleLauncher{Agent: "antigravity"}},
	}

	var assigned []string
	startRes, err := mgr.StartAll(ctx, proj, roles, tmux.StartOptions{
		Resume: false,
		OnSessionIDAssigned: func(roleID, cliSessionID string) {
			assigned = append(assigned, roleID+":"+cliSessionID)
		},
	})
	if err != nil {
		t.Fatalf("StartAll: %v", err)
	}
	if len(startRes.Started) != 2 || len(startRes.Status.Windows) != 2 {
		t.Fatalf("expected 2 worker windows started (excluding human & chief), got %+v", startRes)
	}
	for _, w := range startRes.Status.Windows {
		if !w.Running {
			t.Fatalf("expected all windows (including last) to report running=true, got %+v", startRes.Status.Windows)
		}
	}
	if len(assigned) != 1 || !strings.HasPrefix(assigned[0], "r-be:") {
		t.Fatalf("expected claude session id callback for backend, got %+v", assigned)
	}

	logs, err := mgr.CapturePane(ctx, proj, roles[2], 50)
	if err != nil || logs != "waiting in inbox_wait" {
		t.Fatalf("CapturePane: logs=%q err=%v", logs, err)
	}

	// Graceful stop when agent ignores interrupt -> StillRunning
	stopStubborn, err := mgr.StopRole(ctx, proj, roles[2], roles, nil, false)
	if err != nil {
		t.Fatalf("StopRole graceful: %v", err)
	}
	if len(stopStubborn.StillRunning) != 1 || stopStubborn.StillRunning[0] != "backend" {
		t.Fatalf("expected backend in StillRunning when unresponsive, got %+v", stopStubborn)
	}

	// Force kill removes window immediately
	stopForce, err := mgr.StopRole(ctx, proj, roles[2], roles, nil, true)
	if err != nil {
		t.Fatalf("StopRole force: %v", err)
	}
	if len(stopForce.Stopped) != 1 || !stopForce.Forced {
		t.Fatalf("expected forced stop for backend, got %+v", stopForce)
	}

	// Graceful StopAll when processes exit cleanly
	runner.killOnInterrupt = true
	stopAllRes, err := mgr.StopAll(ctx, proj, roles, nil, false)
	if err != nil {
		t.Fatalf("StopAll graceful: %v", err)
	}
	if len(stopAllRes.StillRunning) != 0 || stopAllRes.Status.SessionRunning {
		t.Fatalf("expected session stopped cleanly, got %+v", stopAllRes)
	}
}

func TestListRunningSessions(t *testing.T) {
	ctx := context.Background()

	runner := &mockRunner{hasTmux: false}
	mgr := &tmux.Manager{Runner: runner}
	if got := mgr.ListRunningSessions(ctx); len(got) != 0 {
		t.Fatalf("expected empty map when tmux absent, got %+v", got)
	}

	runner.hasTmux = true
	if got := mgr.ListRunningSessions(ctx); len(got) != 0 {
		t.Fatalf("expected empty map when no sessions running, got %+v", got)
	}

	runner.sessionRunning = true
	runner.sessionName = "dub-beta"
	runner.windows = map[string]mockPaneState{
		"backend":  {pid: "1", command: "claude"},
		"frontend": {pid: "2", command: "codex"},
	}
	got := mgr.ListRunningSessions(ctx)
	if len(got) != 1 || got["dub-beta"] != 2 {
		t.Fatalf("expected dub-beta=2 windows, got %+v", got)
	}
}
