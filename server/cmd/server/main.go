package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"dub-namattara/server/internal/api"
	"dub-namattara/server/internal/events"
	mcpserver "dub-namattara/server/internal/mcp"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/store/sqlite"
	"dub-namattara/server/internal/tmux"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "hook-check" {
		os.Exit(runHookCheck(os.Args[2:]))
	}

	addr := flag.String("addr", "127.0.0.1:8787", "Comma-separated explicit HTTP listen addresses (ip:port, e.g. 127.0.0.1:8787,100.64.1.2:8787)")
	dbPath := flag.String("db", "./data/dub-namattara.db", "SQLite database path")
	webDir := flag.String("web-dir", "../app/build/web", "Directory containing built Flutter Web static assets")
	flag.Parse()

	listenAddrs, err := parseListenAddrs(*addr)
	if err != nil {
		slog.Error("invalid listen address", "addr", *addr, "error", err)
		os.Exit(1)
	}

	db, err := sqlite.Open(*dbPath)
	if err != nil {
		slog.Error("failed to open sqlite", "error", err)
		os.Exit(1)
	}
	defer func() { _ = db.Close() }()

	hub := events.NewHub()
	svc := service.New(db, hub)
	if cleaned, err := svc.DetachAllActiveSessions(context.Background()); err != nil {
		slog.Warn("failed to clean up stale active sessions", "error", err)
	} else if cleaned > 0 {
		slog.Info("detached stale sessions from previous run", "count", cleaned)
	}
	mcpURL := localMCPBaseURL(listenAddrs)
	tmuxMgr := tmux.NewManager(mcpURL)
	mcpHandler := mcpserver.New(
		svc,
		mcpserver.WithTmuxManager(tmuxMgr),
		mcpserver.WithEventHub(hub),
		mcpserver.WithMCPBaseURL(mcpURL),
	)
	apiHandler := api.NewRouter(
		svc,
		hub,
		api.WithMCPBaseURL(mcpURL),
		api.WithTmuxManager(tmuxMgr),
	)

	root := http.NewServeMux()
	root.Handle("/mcp", mcpHandler)
	root.Handle("/api/v1/", apiHandler)
	root.Handle("/", spaHandler(*webDir))

	listeners := make([]net.Listener, 0, len(listenAddrs))
	for _, la := range listenAddrs {
		ln, err := net.Listen("tcp", la)
		if err != nil {
			for _, open := range listeners {
				_ = open.Close()
			}
			slog.Error("failed to bind listen address", "addr", la, "error", err)
			os.Exit(1)
		}
		listeners = append(listeners, ln)
	}

	urls := make([]string, len(listenAddrs))
	servers := make([]*http.Server, len(listenAddrs))
	errCh := make(chan error, len(listenAddrs))
	var wg sync.WaitGroup
	for i, ln := range listeners {
		la := listenAddrs[i]
		urls[i] = "http://" + la
		srv := &http.Server{
			Addr:              la,
			Handler:           root,
			ReadHeaderTimeout: 10 * time.Second,
		}
		servers[i] = srv
		wg.Add(1)
		go func(l net.Listener, s *http.Server, bindAddr string) {
			defer wg.Done()
			if err := s.Serve(l); err != nil && !errors.Is(err, http.ErrServerClosed) {
				errCh <- fmt.Errorf("%s: %w", bindAddr, err)
			}
		}(ln, srv, la)
	}

	slog.Info("dub-namattara server listening", "urls", urls, "mcp_url", mcpURL, "db", *dbPath, "web_dir", *webDir)

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)

	exitCode := 0
	select {
	case <-sigCh:
		slog.Info("shutting down server")
	case err := <-errCh:
		slog.Error("server error", "error", err)
		exitCode = 1
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for _, srv := range servers {
		_ = srv.Shutdown(ctx)
	}
	wg.Wait()
	if exitCode != 0 {
		os.Exit(exitCode)
	}
}

func setNoStoreHeaders(w http.ResponseWriter) {
	w.Header().Set("Cache-Control", "no-cache, no-store, must-revalidate")
	w.Header().Set("Pragma", "no-cache")
	w.Header().Set("Expires", "0")
}

func isNoStoreAsset(cleanPath string) bool {
	switch cleanPath {
	case "", ".", "index.html", "flutter_bootstrap.js", "flutter_service_worker.js", "main.dart.js", "version.json", "manifest.json":
		return true
	default:
		return false
	}
}

func spaHandler(webDir string) http.Handler {
	indexPath := filepath.Join(webDir, "index.html")
	fileServer := http.FileServer(http.Dir(webDir))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := os.Stat(indexPath); err != nil {
			setNoStoreHeaders(w)
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write([]byte(`<!doctype html><html><body style="font-family:sans-serif;padding:2rem;background:#0f172a;color:#e2e8f0">
<h1>dub-namattara MCP Server</h1>
<p>MCP Streamable HTTP endpoint: <code>/mcp</code></p>
<p>REST API: <code>/api/v1/health</code></p>
<p>Flutter Web UI not built yet. Run <code>cd app &amp;&amp; flutter build web</code> and restart with <code>-web-dir ../app/build/web</code>.</p>
</body></html>`))
			return
		}
		clean := strings.TrimPrefix(filepath.Clean(r.URL.Path), "/")
		candidate := filepath.Join(webDir, clean)
		if clean == "" || clean == "." {
			setNoStoreHeaders(w)
			http.ServeFile(w, r, indexPath)
			return
		}
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			if isNoStoreAsset(clean) {
				setNoStoreHeaders(w)
			} else {
				w.Header().Set("Cache-Control", "no-cache")
			}
			fileServer.ServeHTTP(w, r)
			return
		}
		setNoStoreHeaders(w)
		http.ServeFile(w, r, indexPath)
	})
}

func runHookCheck(args []string) int {
	fs := flag.NewFlagSet("hook-check", flag.ContinueOnError)
	baseURL := fs.String("url", envOr("DUB_URL", "http://127.0.0.1:8787"), "dub-namattara server base URL")
	project := fs.String("project", os.Getenv("DUB_PROJECT"), "Project ID or slug")
	role := fs.String("role", os.Getenv("DUB_ROLE"), "Role ID or slug")
	blockOnReady := fs.Bool("block-on-ready", false, "Also block when ready tasks remain for this role")
	format := fs.String("format", "exit2", "Output format on block: exit2 (stderr + exit 2) or json (stdout Claude Code decision JSON)")
	if err := fs.Parse(args); err != nil {
		return 0
	}
	if strings.TrimSpace(*project) == "" || strings.TrimSpace(*role) == "" {
		return 0
	}

	endpoint := fmt.Sprintf("%s/api/v1/projects/%s/roles/%s/inbox-check",
		strings.TrimRight(*baseURL, "/"),
		url.PathEscape(strings.TrimSpace(*project)),
		url.PathEscape(strings.TrimSpace(*role)),
	)
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Get(endpoint)
	if err != nil || resp.StatusCode != http.StatusOK {
		if resp != nil {
			_ = resp.Body.Close()
		}
		return 0
	}
	defer func() { _ = resp.Body.Close() }()

	var check service.RoleInboxCheck
	if err := json.NewDecoder(resp.Body).Decode(&check); err != nil {
		return 0
	}
	shouldBlock := check.UnreadCount > 0 || (*blockOnReady && check.ReadyTaskCount > 0)
	if !shouldBlock {
		return 0
	}

	var b strings.Builder
	fmt.Fprintf(&b, "[dub-namattara] @%s (%s) has %d unread mention(s)", check.RoleSlug, check.ProjectSlug, check.UnreadCount)
	if *blockOnReady && check.ReadyTaskCount > 0 {
		fmt.Fprintf(&b, " and %d ready task(s)", check.ReadyTaskCount)
	}
	fmt.Fprint(&b, ".")
	for _, m := range check.Mentions {
		from := m.FromRoleSlug
		if from == "" {
			from = "system"
		}
		fmt.Fprintf(&b, " [@%s: %s]", from, m.Message)
	}
	fmt.Fprint(&b, " Call inbox_list and handle them with inbox_update before concluding.")
	reason := b.String()

	if strings.ToLower(*format) == "json" {
		_ = json.NewEncoder(os.Stdout).Encode(map[string]any{
			"decision": "block",
			"reason":   reason,
		})
		return 0
	}
	fmt.Fprintln(os.Stderr, reason)
	return 2
}

func envOr(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func validateListenAddr(raw string) (string, error) {
	addr := strings.TrimSpace(raw)
	if addr == "" {
		return "", fmt.Errorf("listen address is required (e.g. 127.0.0.1:8787)")
	}
	host, portStr, err := net.SplitHostPort(addr)
	if err != nil {
		return "", fmt.Errorf("must be explicit ip:port (e.g. 127.0.0.1:8787): %w", err)
	}
	ip := net.ParseIP(strings.TrimSpace(host))
	if ip == nil {
		return "", fmt.Errorf("host %q must be an explicit IP address (hostnames and empty hosts are not allowed)", host)
	}
	if ip.IsUnspecified() {
		return "", fmt.Errorf("wildcard IP %q is not allowed; specify an explicit IP such as 127.0.0.1", host)
	}
	port, err := strconv.Atoi(portStr)
	if err != nil || port < 1 || port > 65535 {
		return "", fmt.Errorf("invalid port %q (must be 1..65535)", portStr)
	}
	return net.JoinHostPort(ip.String(), strconv.Itoa(port)), nil
}

func parseListenAddrs(raw string) ([]string, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil, fmt.Errorf("listen address is required (e.g. 127.0.0.1:8787)")
	}
	parts := strings.Split(trimmed, ",")
	out := make([]string, 0, len(parts))
	seen := make(map[string]struct{}, len(parts))
	for _, part := range parts {
		validated, err := validateListenAddr(part)
		if err != nil {
			return nil, err
		}
		if _, dup := seen[validated]; dup {
			continue
		}
		seen[validated] = struct{}{}
		out = append(out, validated)
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("at least one explicit listen address is required")
	}
	return out, nil
}

func localMCPBaseURL(listenAddrs []string) string {
	firstValid := ""
	for _, raw := range listenAddrs {
		validated, err := validateListenAddr(raw)
		if err != nil {
			continue
		}
		if firstValid == "" {
			firstValid = validated
		}
		host, _, err := net.SplitHostPort(validated)
		if err == nil {
			if ip := net.ParseIP(host); ip != nil && ip.IsLoopback() {
				return "http://" + validated + "/mcp"
			}
		}
	}
	if firstValid != "" {
		return "http://" + firstValid + "/mcp"
	}
	return "http://127.0.0.1:8787/mcp"
}
