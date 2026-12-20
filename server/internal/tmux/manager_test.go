package tmux_test

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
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

	for _, cmd := range []string{cmdFresh, cmdResume} {
		for _, want := range []string{"report the blocker", "inbox_wait(timeout_seconds=120) until unblocked"} {
			if !strings.Contains(cmd, want) {
				t.Fatalf("launch prompt missing blocked standby directive %q:\n%s", want, cmd)
			}
		}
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

func TestAutoDetectCodexSessionID(t *testing.T) {
	ctx := context.Background()
	codexDir := t.TempDir()
	runner := &mockRunner{hasTmux: true}
	mgr := &tmux.Manager{
		MCPBaseURL:            "http://127.0.0.1:8787/mcp",
		Runner:                runner,
		CodexSessionsDir:      codexDir,
		SessionDetectTimeout:  2 * time.Second,
		SessionDetectInterval: 20 * time.Millisecond,
	}

	proj := domain.Project{ID: "p1", Slug: "alpha", Name: "Alpha"}
	role := domain.Role{
		ID:       "r-be",
		Slug:     "backend",
		Launcher: domain.RoleLauncher{Agent: "codex"},
	}

	type assignedEvent struct {
		roleID    string
		sessionID string
	}
	ch := make(chan assignedEvent, 2)
	action, err := mgr.StartRole(ctx, proj, role, tmux.StartOptions{
		Resume: false,
		OnSessionIDAssigned: func(roleID, cliSessionID string) {
			ch <- assignedEvent{roleID: roleID, sessionID: cliSessionID}
		},
	})
	if err != nil || action != "started" {
		t.Fatalf("StartRole codex: action=%q err=%v", action, err)
	}
	t.Cleanup(func() { _, _ = mgr.StopRole(ctx, proj, role, []domain.Role{role}, nil, true) })

	// Create Codex JSONL file asynchronously after launch
	rolloutDir := filepath.Join(codexDir, "2026", "12", "09")
	if err := os.MkdirAll(rolloutDir, 0o755); err != nil {
		t.Fatalf("mkdir rolloutDir: %v", err)
	}
	wantID := "01a09f66-ab2e-7481-9169-3893c01519d8"
	rolloutPath := filepath.Join(rolloutDir, "rollout-2026-12-09T10-35-00-"+wantID+".jsonl")
	metaLine, _ := json.Marshal(map[string]any{
		"type": "session_meta",
		"payload": map[string]any{
			"id":         wantID,
			"session_id": wantID,
		},
	})
	promptLine, _ := json.Marshal(map[string]any{
		"type":    "user_message",
		"content": `You are working on dub-namattara project "alpha" as role '@backend'.`,
	})
	if err := os.WriteFile(rolloutPath, append(append(metaLine, '\n'), append(promptLine, '\n')...), 0o644); err != nil {
		t.Fatalf("write rollout file: %v", err)
	}

	select {
	case ev := <-ch:
		if ev.roleID != "r-be" || ev.sessionID != wantID {
			t.Fatalf("unexpected assigned event: %+v", ev)
		}
	case <-time.After(1500 * time.Millisecond):
		t.Fatal("timed out waiting for Codex session ID auto-detection")
	}
}

func TestAutoDetectAntigravitySessionIDMultiRole(t *testing.T) {
	ctx := context.Background()
	brainDir := t.TempDir()
	runner := &mockRunner{hasTmux: true}
	mgr := &tmux.Manager{
		MCPBaseURL:            "http://127.0.0.1:8787/mcp",
		Runner:                runner,
		AgyBrainDir:           brainDir,
		SessionDetectTimeout:  2 * time.Second,
		SessionDetectInterval: 20 * time.Millisecond,
	}

	proj := domain.Project{ID: "p1", Slug: "e2e-test", Name: "E2E"}
	roles := []domain.Role{
		{ID: "r-be", Slug: "backend", Launcher: domain.RoleLauncher{Agent: "antigravity"}},
		{ID: "r-qa", Slug: "qa", Launcher: domain.RoleLauncher{Agent: "antigravity"}},
	}

	var mu sync.Mutex
	assigned := make(map[string]string)
	doneCh := make(chan struct{})
	_, err := mgr.StartAll(ctx, proj, roles, tmux.StartOptions{
		Resume: false,
		OnSessionIDAssigned: func(roleID, cliSessionID string) {
			mu.Lock()
			assigned[roleID] = cliSessionID
			count := len(assigned)
			mu.Unlock()
			if count == 2 {
				close(doneCh)
			}
		},
	})
	if err != nil {
		t.Fatalf("StartAll antigravity: %v", err)
	}
	t.Cleanup(func() { _, _ = mgr.StopAll(ctx, proj, roles, nil, true) })

	writeTranscript := func(convID, roleSlug string) {
		dir := filepath.Join(brainDir, convID, ".system_generated", "logs")
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
		line, _ := json.Marshal(map[string]any{
			"step_index": 0,
			"content":    `You are working on dub-namattara project "e2e-test" as role '@` + roleSlug + `'.`,
		})
		if err := os.WriteFile(filepath.Join(dir, "transcript.jsonl"), append(line, '\n'), 0o644); err != nil {
			t.Fatalf("write transcript: %v", err)
		}
	}

	writeTranscript("conv-be-1111", "backend")
	writeTranscript("conv-qa-2222", "qa")

	select {
	case <-doneCh:
	case <-time.After(1500 * time.Millisecond):
		t.Fatalf("timed out waiting for Antigravity session IDs, got %+v", assigned)
	}

	mu.Lock()
	defer mu.Unlock()
	if assigned["r-be"] != "conv-be-1111" || assigned["r-qa"] != "conv-qa-2222" {
		t.Fatalf("unexpected antigravity mapping: %+v", assigned)
	}
}

func TestSendKeysLiteralAndSpecialKeys(t *testing.T) {
	runner := &mockRunner{
		hasTmux:        true,
		sessionRunning: true,
		sessionName:    "dub-alpha",
		windows: map[string]mockPaneState{
			"backend": {pid: "1001", command: "claude"},
		},
	}
	mgr := tmux.NewManager("http://127.0.0.1:8787/mcp")
	mgr.Runner = runner
	ctx := context.Background()
	proj := domain.Project{ID: "p-1", Slug: "alpha", Name: "Alpha"}
	be := domain.Role{ID: "r-be", Slug: "backend", Name: "Backend", IsHuman: false}
	human := domain.Role{ID: "r-h", Slug: "human", Name: "Human", IsHuman: true}
	qa := domain.Role{ID: "r-qa", Slug: "qa", Name: "QA", IsHuman: false}

	// Non-launchable role rejected
	if err := mgr.SendKeys(ctx, proj, human, tmux.SendKeysOptions{Key: "Enter"}); !errors.Is(err, domain.ErrInvalidInput) {
		t.Fatalf("expected ErrInvalidInput for human role, got %v", err)
	}
	// Missing window rejected
	if err := mgr.SendKeys(ctx, proj, qa, tmux.SendKeysOptions{Key: "Enter"}); !errors.Is(err, domain.ErrNotFound) {
		t.Fatalf("expected ErrNotFound for missing window, got %v", err)
	}
	// Unsupported special key rejected
	if err := mgr.SendKeys(ctx, proj, be, tmux.SendKeysOptions{Key: "rm -rf /"}); !errors.Is(err, domain.ErrInvalidInput) {
		t.Fatalf("expected ErrInvalidInput for unsupported key, got %v", err)
	}
	// Empty options rejected
	if err := mgr.SendKeys(ctx, proj, be, tmux.SendKeysOptions{}); !errors.Is(err, domain.ErrInvalidInput) {
		t.Fatalf("expected ErrInvalidInput for empty opts, got %v", err)
	}

	// Special key Enter
	runner.calls = nil
	if err := mgr.SendKeys(ctx, proj, be, tmux.SendKeysOptions{Key: "C-c"}); err != nil {
		t.Fatalf("SendKeys C-c failed: %v", err)
	}
	last := runner.calls[len(runner.calls)-1]
	if strings.Join(last.args, " ") != "send-keys -t dub-alpha:backend C-c" {
		t.Fatalf("unexpected C-c args: %v", last.args)
	}

	// Literal text + Enter
	runner.calls = nil
	if err := mgr.SendKeys(ctx, proj, be, tmux.SendKeysOptions{Text: "yes", Enter: true}); err != nil {
		t.Fatalf("SendKeys text+enter failed: %v", err)
	}
	var sendCalls []string
	for _, c := range runner.calls {
		if len(c.args) > 0 && c.args[0] == "send-keys" {
			sendCalls = append(sendCalls, strings.Join(c.args, " "))
		}
	}
	if len(sendCalls) != 2 ||
		sendCalls[0] != "send-keys -t dub-alpha:backend -l -- yes" ||
		sendCalls[1] != "send-keys -t dub-alpha:backend Enter" {
		t.Fatalf("unexpected literal send-keys calls: %v", sendCalls)
	}
}
