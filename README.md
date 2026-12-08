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
make run       # Flutter Web + Go 서버 빌드 후 :8787 실행
make pull-run  # git pull 후 즉시 재빌드·실행
make build     # 실행 없이 웹 + 서버 바이너리만 빌드
```

### 1. Flutter Web 빌드
```bash
cd app
flutter pub get
flutter build web
```

### 2. Go 서버 실행
```bash
cd server
go run ./cmd/server -addr :8787 -db ./data/dub-namattara.db -web-dir ../app/build/web
```
- 웹 관리 콘솔: `http://localhost:8787/`
- MCP Streamable HTTP 엔드포인트: `http://localhost:8787/mcp`
- REST / SSE API: `http://localhost:8787/api/v1/*`

### 3. 테스트 실행
```bash
cd server && go test -v ./...
cd ../app && flutter analyze && flutter test
```

## 라이선스
Copyright (c) 2026 최진성 (`c86j224s`). **All Rights Reserved.**  
이 저장소는 열람 및 참고 목적으로만 공개되어 있으며, 저작권자의 별도 서면 허가 없이 무단 복제·수정·사용·재배포를 금지합니다. 자세한 내용은 [LICENSE](LICENSE)를 참고하세요.

