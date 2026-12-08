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
