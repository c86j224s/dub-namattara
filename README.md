# dub-namattara

여러 종류의 LLM 에이전트(Claude Code, Codex, Grok Build, Antigravity 등)가 **목표·작업 진행 상태(DAG)**, **지식·기억 그래프**, **공통 칠판**, **역할 기반 담당 영역(소프트 오너십)**, **에이전트 간 멘션**을 공유·관리하는 중심 **MCP Streamable HTTP** 서버 및 **Flutter Web** 관리 콘솔입니다.

## 문서
- [아키텍처 및 MVP 설계 명세](docs/DESIGN.md)
- [클라이언트별 MCP 연결 가이드](docs/CLIENT_SETUP.md)

## 디렉토리 구조
- `server/` — Go MCP Streamable HTTP + REST/SSE API + SQLite(WAL + FTS5) 백엔드
- `app/` — Flutter Web 관리 UI (`5개 뷰`: Roles, Blackboard & Inbox, DAG Explorer, Knowledge & Memory Graph, Activity Feed)
- `docs/` — 설계 명세 및 클라이언트 설정 가이드

## 빠른 시작

### 한 번에 빌드·실행 (권장)
```bash
make run              # Flutter Web + Go 서버 빌드 후 기본 127.0.0.1:8787 실행
make run-tailnet      # Tailscale IPv4(tailscale ip -4)로 명시 바인딩 실행
make run TAILNET=1    # 위와 동일 (PORT=9090 등 포트 지정 가능)
make run HOST=10.0.0.5 PORT=8787  # 특정 명시적 IP로 직접 바인딩 실행
make pull-run         # git pull 후 127.0.0.1:8787 재빌드·실행
make pull-run-tailnet # git pull 후 Tailnet IP로 재빌드·실행
make build            # 실행 없이 웹 + 서버 바이너리만 빌드
```

> 보안을 위해 서버 `-addr` 인자는 `:8787`, `0.0.0.0:8787`, `[::]:8787` 같은 와일드카드 주소나 호스트명 대신 **명시적 IP(`ip:port`)**만 허용합니다.

### 1. Flutter Web 빌드
```bash
cd app
flutter pub get
flutter build web
```

### 2. Go 서버 실행
```bash
cd server
go run ./cmd/server -addr 127.0.0.1:8787 -db ./data/dub-namattara.db -web-dir ../app/build/web
```
- 웹 관리 콘솔: `http://127.0.0.1:8787/`
- MCP Streamable HTTP 엔드포인트: `http://127.0.0.1:8787/mcp`
- REST / SSE API: `http://127.0.0.1:8787/api/v1/*`

### 3. 테스트 실행
```bash
cd server && go test -v ./...
cd ../app && flutter analyze && flutter test
```

## 라이선스
Copyright (c) 2026 최진성 (`c86j224s`). **All Rights Reserved.**  
이 저장소는 열람 및 참고 목적으로만 공개되어 있으며, 저작권자의 별도 서면 허가 없이 무단 복제·수정·사용·재배포를 금지합니다. 자세한 내용은 [LICENSE](LICENSE)를 참고하세요.

