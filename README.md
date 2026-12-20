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

### 한 번에 빌드·실행 (개발/포그라운드 — 기본 8788)
```bash
make run                         # Flutter Web + Go 서버 빌드 후 기본 127.0.0.1:8788 (dev) 실행
make run-tailnet                 # 127.0.0.1:8788 + Tailscale IPv4 동시 바인딩 실행
make run-tailnet TAILNET_ONLY=1  # Tailscale IPv4 단독 바인딩 실행
make run HOST=10.0.0.5 PORT=8788 # 특정 명시적 IP·포트로 직접 바인딩 실행
make pull-run                    # git pull 후 개발 서버 재빌드·실행
make pull-run-tailnet            # git pull 후 로컬+Tailnet IP 개발 서버 재빌드·실행
make build                       # 실행 없이 웹 + 서버 바이너리만 빌드
```

### 전용 런타임 배포 + macOS launchd 상시 실행 (프로덕션 — 기본 8787)
개발 리포의 빌드/수정 작업과 분리해 `~/.local/share/dub-namattara`에 바이너리·웹 번들·DB를 두고 백그라운드 LaunchAgent로 운영합니다.
```bash
make deploy-tailnet       # 빌드 후 ~/.local/share/dub-namattara 배포 + 127.0.0.1:8787 & Tailnet IP:8787 launchd 기동
make deploy-tailnet-https # 위와 동일 + tailscale serve HTTPS 프록시 활성화 (모바일 PWA/클립보드용)
make deploy-status        # launchd 상태, 각 주소 /api/v1/health 및 HTTPS URL 확인
make deploy-logs          # 최근 stdout / stderr 로그 확인
make deploy-stop          # LaunchAgent 중지 (HTTPS serve 해제, DB 유지)
```
- 다른 DB 파일을 재사용하려면 `DEPLOY_DB=/경로/dub-namattara.db make deploy-tailnet`처럼 지정합니다.
- Tailnet IP 단독으로 띄우려면 `make deploy-tailnet TAILNET_ONLY=1`을 사용합니다.

### Naru 포트 레지스트리 연동
프로덕션(`8787`)과 개발(`8788`) 포트를 [Naru](https://github.com/c86j224s/naru)(`~/.naru/registry.sqlite3`)에 등록해 충돌 없이 관리할 수 있습니다. `make run`은 `naru port dub-namattara dev`, `make deploy*`는 `naru port dub-namattara prod` 값을 자동 조회하고(미설치/미등록 시 각각 `8788`, `8787` 기본값 사용), `PORT=` 인자로 수동 덮어쓰기가 가능합니다.
```bash
make naru-register    # dub-namattara prod(8787) / dev(8788) 등록 및 상태 출력
make naru-status      # Naru에 등록된 dub-namattara 포트 점유 상태 조회
```

> 보안을 위해 서버 `-addr` 인자는 `:8787`, `0.0.0.0:8787`, `[::]:8787` 같은 와일드카드 주소나 호스트명 대신 **명시적 IP(`ip:port`, 쉼표로 복수 지정 가능)**만 허용합니다. 복수 지정 시 loopback 주소가 포함돼 있으면 MCP 기본 URL은 loopback 주소를 우선 사용합니다.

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

