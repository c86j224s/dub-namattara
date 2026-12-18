HOST ?= 127.0.0.1
PORT ?= 8787
TAILNET ?= 0
TAILNET_ONLY ?= 0
ADDR ?=
DB ?= ./server/data/dub-namattara.db
WEB_DIR ?= ./app/build/web
DEPLOY_DIR ?= $(HOME)/.local/share/dub-namattara
DEPLOY_DB ?= $(DEPLOY_DIR)/data/dub-namattara.db
LAUNCHD_LABEL ?= com.dub-namattara.server

define RESOLVE_LISTEN_ADDR
if [ -n "$(ADDR)" ]; then \
	LISTEN_ADDR="$(ADDR)"; \
elif [ "$(TAILNET)" = "1" ] || [ "$(TAILNET)" = "true" ]; then \
	TS_BIN="$$(command -v tailscale || true)"; \
	if [ -z "$$TS_BIN" ] && [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]; then \
		TS_BIN=/Applications/Tailscale.app/Contents/MacOS/Tailscale; \
	fi; \
	if [ -z "$$TS_BIN" ]; then \
		echo "Error: tailscale CLI not found in PATH or /Applications/Tailscale.app" >&2; \
		exit 1; \
	fi; \
	TS_IP="$$($$TS_BIN ip -4 2>/dev/null | head -n 1 | tr -d '[:space:]')"; \
	if [ -z "$$TS_IP" ]; then \
		echo "Error: could not resolve Tailnet IPv4 address via 'tailscale ip -4'. Is Tailscale connected?" >&2; \
		exit 1; \
	fi; \
	if [ "$(TAILNET_ONLY)" = "1" ] || [ "$(TAILNET_ONLY)" = "true" ]; then \
		LISTEN_ADDR="$$TS_IP:$(PORT)"; \
	else \
		LISTEN_ADDR="127.0.0.1:$(PORT),$$TS_IP:$(PORT)"; \
	fi; \
else \
	RAW_HOST="$(HOST)"; \
	case "$$RAW_HOST" in \
		\[*\]) LISTEN_ADDR="$$RAW_HOST:$(PORT)" ;; \
		*:*) LISTEN_ADDR="[$$RAW_HOST]:$(PORT)" ;; \
		*) LISTEN_ADDR="$$RAW_HOST:$(PORT)" ;; \
	esac; \
fi
endef

.PHONY: web server build run run-tailnet pull-run pull-run-tailnet deploy deploy-tailnet deploy-status deploy-logs deploy-stop test

web:
	cd app && flutter build web

server:
	mkdir -p server/bin && cd server && go build -o ./bin/dub-namattara ./cmd/server

build: web server

run: build
	@set -eu; \
	$(RESOLVE_LISTEN_ADDR); \
	echo "Starting dub-namattara on $$LISTEN_ADDR"; \
	exec ./server/bin/dub-namattara -addr "$$LISTEN_ADDR" -db "$(DB)" -web-dir "$(WEB_DIR)"

run-tailnet:
	$(MAKE) run TAILNET=1

pull-run:
	git pull --ff-only && $(MAKE) run

pull-run-tailnet:
	git pull --ff-only && $(MAKE) run TAILNET=1

deploy: build
	@set -eu; \
	$(RESOLVE_LISTEN_ADDR); \
	DEPLOY_DIR="$(DEPLOY_DIR)" DEPLOY_DB="$(DEPLOY_DB)" LAUNCHD_LABEL="$(LAUNCHD_LABEL)" \
		LISTEN_ADDR="$$LISTEN_ADDR" SRC_BIN="./server/bin/dub-namattara" SRC_WEB="./app/build/web" \
		./scripts/deploy-launchd.sh deploy

deploy-tailnet:
	$(MAKE) deploy TAILNET=1

deploy-status:
	@DEPLOY_DIR="$(DEPLOY_DIR)" DEPLOY_DB="$(DEPLOY_DB)" LAUNCHD_LABEL="$(LAUNCHD_LABEL)" \
		./scripts/deploy-launchd.sh status

deploy-logs:
	@DEPLOY_DIR="$(DEPLOY_DIR)" DEPLOY_DB="$(DEPLOY_DB)" LAUNCHD_LABEL="$(LAUNCHD_LABEL)" \
		./scripts/deploy-launchd.sh logs

deploy-stop:
	@DEPLOY_DIR="$(DEPLOY_DIR)" DEPLOY_DB="$(DEPLOY_DB)" LAUNCHD_LABEL="$(LAUNCHD_LABEL)" \
		./scripts/deploy-launchd.sh stop

test:
	cd server && go test ./...
	cd app && flutter analyze && flutter test
