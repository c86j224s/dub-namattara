#!/usr/bin/env bash
set -euo pipefail

CMD="${1:-deploy}"
DEPLOY_DIR="${DEPLOY_DIR:-$HOME/.local/share/dub-namattara}"
DEPLOY_DB="${DEPLOY_DB:-$DEPLOY_DIR/data/dub-namattara.db}"
LAUNCHD_LABEL="${LAUNCHD_LABEL:-com.dub-namattara.server}"
PLIST_PATH="$HOME/Library/LaunchAgents/$LAUNCHD_LABEL.plist"
GUI_DOMAIN="gui/$(id -u)"
SERVICE_TARGET="$GUI_DOMAIN/$LAUNCHD_LABEL"
SRC_BIN="${SRC_BIN:-./server/bin/dub-namattara}"
SRC_WEB="${SRC_WEB:-./app/build/web}"
LISTEN_ADDR="${LISTEN_ADDR:-127.0.0.1:8787}"
TAILNET_SERVE="${TAILNET_SERVE:-0}"
SERVE_MARKER="$DEPLOY_DIR/.tailnet-serve-port"
LOG_OUT="$DEPLOY_DIR/logs/server.log"
LOG_ERR="$DEPLOY_DIR/logs/server.err.log"

find_tailscale_bin() {
  local ts_bin
  ts_bin="$(command -v tailscale || true)"
  if [ -z "$ts_bin" ] && [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]; then
    ts_bin=/Applications/Tailscale.app/Contents/MacOS/Tailscale
  fi
  printf '%s' "$ts_bin"
}

extract_loopback_port() {
  local addrs="$1"
  IFS=',' read -r -a addr_arr <<< "$addrs"
  local fallback=""
  for raw in "${addr_arr[@]}"; do
    local a
    a="$(printf '%s' "$raw" | tr -d '[:space:]')"
    [ -z "$a" ] && continue
    local port="${a##*:}"
    if [ -z "$fallback" ]; then
      fallback="$port"
    fi
    case "$a" in
      127.0.0.1:*|\[::1\]:*)
        printf '%s' "$port"
        return 0
        ;;
    esac
  done
  printf '%s' "$fallback"
}

print_serve_url() {
  local ts_bin="$1"
  local serve_port="$2"
  local dns_name=""
  if command -v python3 >/dev/null 2>&1; then
    dns_name="$("$ts_bin" status --json 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print((d.get("Self") or {}).get("DNSName","").rstrip("."))' 2>/dev/null || true)"
  fi
  if [ -n "$dns_name" ]; then
    echo "  [HTTPS] https://${dns_name}:${serve_port}/"
  else
    echo "  [HTTPS] Tailscale Serve enabled on HTTPS port ${serve_port} (check: tailscale serve status)"
  fi
}

xml_escape() {
  local s="$1"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  printf '%s' "$s"
}

check_health_all() {
  local addrs="$1"
  local max_tries="${2:-1}"
  local all_ok=1
  IFS=',' read -r -a addr_arr <<< "$addrs"
  for raw in "${addr_arr[@]}"; do
    local a
    a="$(printf '%s' "$raw" | tr -d '[:space:]')"
    [ -z "$a" ] && continue
    local url="http://${a}/api/v1/health"
    local ok=0
    local i
    for ((i = 1; i <= max_tries; i++)); do
      if curl -sf --max-time 2 "$url" >/dev/null 2>&1; then
        ok=1
        break
      fi
      if [ "$i" -lt "$max_tries" ]; then
        sleep 0.4
      fi
    done
    if [ "$ok" -eq 1 ]; then
      echo "  [OK] http://${a}/  (health 200)"
    else
      echo "  [FAIL] http://${a}/  (health check failed)" >&2
      all_ok=0
    fi
  done
  return $((1 - all_ok))
}

read_plist_addr() {
  if [ ! -f "$PLIST_PATH" ]; then
    return 1
  fi
  plutil -extract ProgramArguments.2 raw -o - "$PLIST_PATH" 2>/dev/null || return 1
}

build_runtime_path() {
  local base_path="${PATH:-}"
  local extra="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  if [ -n "$base_path" ]; then
    printf '%s:%s' "$base_path" "$extra"
  else
    printf '%s' "$extra"
  fi
}

cmd_deploy() {
  if [ ! -x "$SRC_BIN" ]; then
    echo "Error: server binary not found at $SRC_BIN. Run 'make build' first." >&2
    exit 1
  fi
  if [ ! -f "$SRC_WEB/index.html" ]; then
    echo "Error: Flutter web bundle not found at $SRC_WEB/index.html. Run 'make build' first." >&2
    exit 1
  fi

  mkdir -p "$DEPLOY_DIR/bin" "$DEPLOY_DIR/data" "$DEPLOY_DIR/logs" "$(dirname "$DEPLOY_DB")" "$HOME/Library/LaunchAgents"

  # Atomically replace server binary
  cp "$SRC_BIN" "$DEPLOY_DIR/bin/dub-namattara.new"
  chmod +x "$DEPLOY_DIR/bin/dub-namattara.new"
  mv -f "$DEPLOY_DIR/bin/dub-namattara.new" "$DEPLOY_DIR/bin/dub-namattara"

  # Cleanly swap Flutter web bundle without touching SQLite data
  rm -rf "$DEPLOY_DIR/web.new" "$DEPLOY_DIR/web.prev"
  cp -R "$SRC_WEB" "$DEPLOY_DIR/web.new"
  if [ -d "$DEPLOY_DIR/web" ]; then
    mv "$DEPLOY_DIR/web" "$DEPLOY_DIR/web.prev"
  fi
  mv "$DEPLOY_DIR/web.new" "$DEPLOY_DIR/web"
  rm -rf "$DEPLOY_DIR/web.prev"

  local runtime_path
  runtime_path="$(build_runtime_path)"

  cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$(xml_escape "$LAUNCHD_LABEL")</string>
  <key>ProgramArguments</key>
  <array>
    <string>$(xml_escape "$DEPLOY_DIR/bin/dub-namattara")</string>
    <string>-addr</string>
    <string>$(xml_escape "$LISTEN_ADDR")</string>
    <string>-db</string>
    <string>$(xml_escape "$DEPLOY_DB")</string>
    <string>-web-dir</string>
    <string>$(xml_escape "$DEPLOY_DIR/web")</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$(xml_escape "$DEPLOY_DIR")</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$(xml_escape "$LOG_OUT")</string>
  <key>StandardErrorPath</key>
  <string>$(xml_escape "$LOG_ERR")</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME</key>
    <string>$(xml_escape "$HOME")</string>
    <key>PATH</key>
    <string>$(xml_escape "$runtime_path")</string>
    <key>LANG</key>
    <string>en_US.UTF-8</string>
  </dict>
</dict>
</plist>
EOF

  echo "Reloading LaunchAgent: $LAUNCHD_LABEL"
  launchctl bootout "$SERVICE_TARGET" 2>/dev/null || true
  for _ in 1 2 3 4 5; do
    if ! launchctl print "$SERVICE_TARGET" >/dev/null 2>&1; then
      break
    fi
    sleep 0.4
  done

  launchctl bootstrap "$GUI_DOMAIN" "$PLIST_PATH"
  launchctl kickstart -k "$SERVICE_TARGET"

  echo "Deployed to $DEPLOY_DIR"
  echo "  DB:    $DEPLOY_DB"
  echo "  Plist: $PLIST_PATH"
  echo "  Logs:  $LOG_OUT / $LOG_ERR"
  echo "Verifying endpoints:"
  if ! check_health_all "$LISTEN_ADDR" 15; then
    echo "--- Recent stderr ($LOG_ERR) ---" >&2
    tail -n 40 "$LOG_ERR" >&2 || true
    exit 1
  fi

  if [ "$TAILNET_SERVE" = "1" ] || [ "$TAILNET_SERVE" = "true" ]; then
    local ts_bin serve_port
    ts_bin="$(find_tailscale_bin)"
    if [ -z "$ts_bin" ]; then
      echo "Error: tailscale CLI not found for TAILNET_SERVE=1" >&2
      exit 1
    fi
    serve_port="$(extract_loopback_port "$LISTEN_ADDR")"
    if [ -z "$serve_port" ]; then
      echo "Error: could not determine port from LISTEN_ADDR=$LISTEN_ADDR" >&2
      exit 1
    fi
    echo "Configuring Tailscale Serve HTTPS on port $serve_port -> http://127.0.0.1:$serve_port"
    "$ts_bin" serve --bg --https="$serve_port" "http://127.0.0.1:$serve_port"
    printf '%s\n' "$serve_port" > "$SERVE_MARKER"
    print_serve_url "$ts_bin" "$serve_port"
  fi
}

cmd_status() {
  echo "LaunchAgent: $LAUNCHD_LABEL ($PLIST_PATH)"
  if launchctl print "$SERVICE_TARGET" 2>/dev/null | grep -E "state =|pid =|last exit code ="; then
    :
  else
    echo "  state = not loaded"
  fi
  local addrs
  if addrs="$(read_plist_addr)"; then
    echo "Configured addresses: $addrs"
    check_health_all "$addrs" 1 || true
  else
    echo "Plist not found or missing -addr."
  fi
  if [ -f "$SERVE_MARKER" ]; then
    local serve_port ts_bin
    serve_port="$(tr -d '[:space:]' < "$SERVE_MARKER")"
    ts_bin="$(find_tailscale_bin)"
    if [ -n "$ts_bin" ] && [ -n "$serve_port" ]; then
      print_serve_url "$ts_bin" "$serve_port"
    else
      echo "  [HTTPS] Tailscale Serve marker present (port ${serve_port:-unknown})"
    fi
  fi
}

cmd_logs() {
  echo "=== stdout: $LOG_OUT ==="
  if [ -f "$LOG_OUT" ]; then
    tail -n 60 "$LOG_OUT"
  else
    echo "(no stdout log yet)"
  fi
  echo ""
  echo "=== stderr: $LOG_ERR ==="
  if [ -f "$LOG_ERR" ]; then
    tail -n 60 "$LOG_ERR"
  else
    echo "(no stderr log yet)"
  fi
}

cmd_stop() {
  if [ -f "$SERVE_MARKER" ]; then
    local serve_port ts_bin
    serve_port="$(tr -d '[:space:]' < "$SERVE_MARKER")"
    ts_bin="$(find_tailscale_bin)"
    if [ -n "$ts_bin" ] && [ -n "$serve_port" ]; then
      "$ts_bin" serve --https="$serve_port" off >/dev/null 2>&1 || true
      echo "Disabled Tailscale Serve HTTPS on port $serve_port"
    fi
    rm -f "$SERVE_MARKER"
  fi
  if launchctl bootout "$SERVICE_TARGET" 2>/dev/null; then
    echo "Stopped LaunchAgent: $LAUNCHD_LABEL"
  else
    echo "LaunchAgent $LAUNCHD_LABEL was not running."
  fi
}

case "$CMD" in
  deploy) cmd_deploy ;;
  status) cmd_status ;;
  logs)   cmd_logs ;;
  stop)   cmd_stop ;;
  *)
    echo "Usage: $0 {deploy|status|logs|stop}" >&2
    exit 1
    ;;
esac
