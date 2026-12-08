package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"dub-namattara/server/internal/api"
	"dub-namattara/server/internal/events"
	mcpserver "dub-namattara/server/internal/mcp"
	"dub-namattara/server/internal/service"
	"dub-namattara/server/internal/store/sqlite"
)

func main() {
	addr := flag.String("addr", ":8787", "HTTP listen address")
	dbPath := flag.String("db", "./data/dub-namattara.db", "SQLite database path")
	webDir := flag.String("web-dir", "../app/build/web", "Directory containing built Flutter Web static assets")
	flag.Parse()

	db, err := sqlite.Open(*dbPath)
	if err != nil {
		slog.Error("failed to open sqlite", "error", err)
		os.Exit(1)
	}
	defer func() { _ = db.Close() }()

	hub := events.NewHub()
	svc := service.New(db, hub)
	mcpHandler := mcpserver.New(svc)
	apiHandler := api.NewRouter(svc, hub)

	root := http.NewServeMux()
	root.Handle("/mcp", mcpHandler)
	root.Handle("/api/v1/", apiHandler)
	root.Handle("/", spaHandler(*webDir))

	srv := &http.Server{
		Addr:              *addr,
		Handler:           root,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		slog.Info("dub-namattara server listening", "addr", *addr, "db", *dbPath, "web_dir", *webDir)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			slog.Error("server error", "error", err)
			os.Exit(1)
		}
	}()

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	<-sigCh

	slog.Info("shutting down server")
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
}

func spaHandler(webDir string) http.Handler {
	indexPath := filepath.Join(webDir, "index.html")
	fileServer := http.FileServer(http.Dir(webDir))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := os.Stat(indexPath); err != nil {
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
			http.ServeFile(w, r, indexPath)
			return
		}
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			fileServer.ServeHTTP(w, r)
			return
		}
		http.ServeFile(w, r, indexPath)
	})
}
