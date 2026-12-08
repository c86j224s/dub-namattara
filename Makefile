ADDR ?= :8787
DB ?= ./server/data/dub-namattara.db
WEB_DIR ?= ./app/build/web

.PHONY: web server build run pull-run test

web:
	cd app && flutter build web

server:
	mkdir -p server/bin && cd server && go build -o ./bin/dub-namattara ./cmd/server

build: web server

run: build
	./server/bin/dub-namattara -addr $(ADDR) -db $(DB) -web-dir $(WEB_DIR)

pull-run:
	git pull --ff-only && $(MAKE) run

test:
	cd server && go test ./...
	cd app && flutter analyze && flutter test
