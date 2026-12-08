# 클라이언트별 MCP Streamable HTTP 연결 가이드

`dub-namattara` 서버가 기본 주소 `http://localhost:8787`에서 실행 중일 때, 각 LLM 에이전트를 Streamable HTTP 엔드포인트(`/mcp`)에 연결하는 방법입니다.

## 1. 연결 방식 두 가지

1. **URL 쿼리(또는 헤더)로 Role 고정 바인딩**
   - 에이전트가 첫 툴을 호출할 때 지정한 프로젝트와 Role에 자동으로 `agent_sessions`가 생성됩니다.
   - 형식: `http://localhost:8787/mcp?project=<project_slug>&role=<role_slug>&client=<client_type>&label=<optional_label>`
   - 예시: `http://localhost:8787/mcp?project=my-app&role=backend&client=codex&label=codex-1`
   - 동일 Role(`backend`)에 여러 에이전트를 동시에 붙여도 됩니다.
2. **동적 바인딩 (공통 작업 폴더 + 대화 시 롤 지정 모드)**
   - 같은 작업 폴더를 여러 에이전트가 함께 쓰는 경우, 폴더 설정 파일에는 `role`과 `client` 없이 프로젝트만 지정해 등록합니다:
     `http://localhost:8787/mcp?project=<project_slug>`
   - 대화 시작 시 사용자에게 지정받은 롤로 에이전트가 `role_attach(role="backend", auto_create=true)`만 호출하면, `project`는 URL에서 상속되고 `client_type`(`claude-code`, `codex`, `grok-build`, `antigravity`)은 MCP 핸드셰이크의 `ClientInfo`에서 자동 감지됩니다.
   - 대화 중간에 `role_attach`를 다시 호출하면 이전 롤에서 detach되고 새 롤로 즉시 전환됩니다.

---

## 2. 클라이언트별 설정 예시

### Claude Code
프로젝트 `.mcp.json` 또는 Claude Code MCP 설정에 `http` 타입으로 등록합니다.

```json
{
  "mcpServers": {
    "dub-namattara": {
      "type": "http",
      "url": "http://localhost:8787/mcp?project=my-app&role=architect&client=claude-code&label=claude-main"
    }
  }
}
```

CLI로 추가하는 경우:
```bash
claude mcp add --transport http dub-namattara \
  "http://localhost:8787/mcp?project=my-app&role=architect&client=claude-code"
```

---

### Codex (OpenAI Codex CLI)
`~/.codex/config.toml`에 Streamable HTTP MCP 서버를 추가합니다.

```toml
[mcp_servers.dub_namattara]
url = "http://localhost:8787/mcp?project=my-app&role=backend&client=codex&label=codex-worker"
```

---

### Grok Build
Grok Build의 MCP 설정 파일(`mcpServers`)에 Streamable HTTP URL을 지정합니다.

```json
{
  "mcpServers": {
    "dub-namattara": {
      "transport": "streamable-http",
      "url": "http://localhost:8787/mcp?project=my-app&role=frontend&client=grok-build&label=grok-ui"
    }
  }
}
```

> 동적 역할 전환이 필요하면 `role` 쿼리 없이 `http://localhost:8787/mcp?client=grok-build`로 연결한 뒤 `role_attach` 툴을 호출하세요.

---

### Antigravity
Antigravity MCP 서버 설정(`mcp_config.json`)에 `serverUrl`로 등록합니다.

```json
{
  "mcpServers": {
    "dub-namattara": {
      "serverUrl": "http://localhost:8787/mcp?project=my-app&role=qa&client=antigravity&label=agy-qa"
    }
  }
}
```

---

## 3. 에이전트 시작 시 권장 워크플로우

1. `workspace_overview` — 현재 프로젝트의 Pinned 규칙, 진행 중인 DAG 작업, 활성 Role 현황 확인
2. `inbox_list` — 나(`role`)에게 온 `@mention`이나 타 영역 수정 알림 확인
3. `dag_query(status="ready")` + `knowledge_search` — 실행 가능한 작업과 관련 지식 조회
4. `dag_task_claim`으로 작업 점유 후 작업 수행 → `work_log_add` & `knowledge_upsert`로 결과/기억 갱신
5. 다른 역할이나 사용자에게 전달할 사항은 `blackboard_post` 또는 `mention_send`(`@human`, `@backend` 등)로 전달

---

## 4. 주기적 인박스 확인 & 대기 모드 설정

LLM 에이전트는 응답이 끝나면 유휴(idle) 상태가 되므로, 지속적으로 협업을 이어가려면 아래 두 가지 방식을 조합해 사용합니다.

### A. 상주 대기 워커 모드 (`inbox_wait` 2분 무음 대기)
에이전트에게 작업 시작 시 아래와 같이 지시하면, 한 목표가 끝나더라도 세션이 열려 있는 동안 사용자에게 불필요한 말을 걸지 않고 `inbox_wait(timeout_seconds=120)`(2분 주기)로 계속 대기하다가 새 멘션·칠판·DAG 변경이 오면 즉시 깨어나 작업을 이어갑니다.

```text
작업 시작 시 role_attach로 네 롤에 붙어.
큰 단계가 끝날 때마다, 그리고 작업 완료 시 반드시 inbox_list(status="unread")를 확인해.
세션이 열려 있는 동안 추가 사용자 지시가 없으면 멈추지 말고 2분마다(inbox_wait(timeout_seconds=120)) 인박스를 계속 확인해.
인박스에 할 일이 없으면 사용자에게 아무 말도 하지 말고 조용히 다음 inbox_wait(timeout_seconds=120) 대기를 이어가.
```

### B. `Stop` 훅으로 미확인 멘션 차단 (Claude Code 등 훅 지원 클라이언트)
로컬 코드 수정만 하다가 에이전트가 응답을 끝내려고 할 때, `dub-namattara hook-check` 서브커맨드(또는 REST `/inbox-check`)로 미확인 멘션을 검사해 종료를 차단할 수 있습니다.

1. 서버 바이너리를 빌드해 PATH에 둡니다:
   ```bash
   cd server && go build -o /usr/local/bin/dub-namattara ./cmd/server
   ```
2. Claude Code `.claude/settings.local.json` 예시 (`-format=json` 사용):
   ```json
   {
     "hooks": {
       "Stop": [
         {
           "hooks": [
             {
               "type": "command",
               "command": "dub-namattara hook-check -url http://127.0.0.1:8787 -project my-app -role backend -format json"
             }
           ]
         }
       ]
     }
   }
   ```
   - `exit2` 포맷(기본값)을 쓰면 미확인 멘션이 있을 때 stderr에 메시지를 출력하고 종료 코드 `2`를 반환합니다.
   - 서버가 꺼져 있거나 인자가 없으면 exit `0`으로 통과(fail-open)하므로 오프라인 작업이 막히지 않습니다.
   - `-block-on-ready` 플래그를 추가하면 해당 Role 소유의 `ready` 태스크가 남아 있을 때도 계속 작업하도록 안내합니다.

### C. 공통 지침 파일(`CLAUDE.md` / `AGENTS.md`) 권장 문구
```markdown
## dub-namattara (운명의 서판) 협업 규칙
- 프로젝트 슬러그는 `my-app`이다. 대화 시작 시 지정받은 롤로 `role_attach`를 호출한다.
- 작업 시작, 주요 마일스톤 완료, 작업 종료 시 `inbox_list(status="unread")`를 확인한다.
- 툴 응답에 `_inbox`가 포함되면 즉시 확인 후 `inbox_update`로 `acked` 또는 `resolved` 처리한다.
- 목표 하나가 끝나도 세션이 열려 있고 사용자 추가 지시가 없으면 멈추지 않고 `inbox_wait(timeout_seconds=120)`으로 2분마다 인박스를 확인한다. 할 일이 없으면 아무 말도 출력하지 않고 대기를 반복한다.
```
