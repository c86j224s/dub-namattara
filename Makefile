HOST ?= 127.0.0.1
PORT ?= 8787
TAILNET ?= 0
ADDR ?=
DB ?= ./server/data/dub-namattara.db
WEB_DIR ?= ./app/build/web

.PHONY: web server build run run-tailnet pull-run pull-run-tailnet test

web:
	cd app && flutter build web

server:
	mkdir -p server/bin && cd server && go build -o ./bin/dub-namattara ./cmd/server

build: web server

run: build
	@set -eu; \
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
		LISTEN_ADDR="$$TS_IP:$(PORT)"; \
	else \
		RAW_HOST="$(HOST)"; \
		case "$$RAW_HOST" in \
			\[*\]) LISTEN_ADDR="$$RAW_HOST:$(PORT)" ;; \
			*:*) LISTEN_ADDR="[$$RAW_HOST]:$(PORT)" ;; \
			*) LISTEN_ADDR="$$RAW_HOST:$(PORT)" ;; \
		esac; \
	fi; \
	echo "Starting dub-namattara on http://$$LISTEN_ADDR"; \
	exec ./server/bin/dub-namattara -addr "$$LISTEN_ADDR" -db "$(DB)" -web-dir "$(WEB_DIR)"

run-tailnet:
	$(MAKE) run TAILNET=1

pull-run:
	git pull --ff-only && $(MAKE) run

pull-run-tailnet:
	git pull --ff-only && $(MAKE) run TAILNET=1

test:
	cd server && go test ./...
	cd app && flutter analyze && flutter test
