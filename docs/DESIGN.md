# dub-namattara 아키텍처 및 MVP 설계 명세

> 여러 종류의 LLM 에이전트(Claude Code, Codex, Grok Build, Antigravity 등)가 하나의 중심 MCP 서버에 연결되어 **목표·작업 진행 상태(DAG)**, **지식·기억 그래프**, **프로젝트 공통 칠판**, **역할 기반 담당 영역(소프트 오너십)**, **에이전트 간 멘션**을 통합 관리하고, 사용자가 **Flutter Web UI**로 실시간 관제·개입할 수 있는 시스템 설계 문서입니다.

---

## 1. 시스템 개요

```text
  Claude Code ─┐
  Codex       ─┼─▶ POST/GET/DELETE /mcp (MCP Streamable HTTP + _inbox 피기백)
  Grok Build  ─┤
  Antigravity ─┘        │
                        ▼
               ┌─────────────────────────────┐
               │   Go Server (Single Binary) │
               │  - Domain Service Layer     │
               │  - SQLite (WAL + FTS5)      │
               │  - SSE Event Hub            │
               └─────────────────────────────┘
                        │          │
       REST /api/v1/* ──┘          └── SSE /api/v1/projects/{id}/events
                        ▼
               ┌─────────────────────────────┐
               │   Flutter Web Console (/)   │
               │  5 Views + @human 참여       │
               └─────────────────────────────┘
```

### 핵심 설계 원칙
1. **Project > Role 중심 영속성 & 탈부착 에이전트 (1:N 다중 세션)**
   - 담당 영역(Scope), 작업 소유권, 역할 전용 기억, 멘션 인박스는 모두 `Role`에 귀속됩니다.
   - 에이전트(`claude-code`, `codex`, `grok-build`, `antigravity`, `custom`)는 `agent_sessions`로 Role에 자유롭게 `attach` / `detach` / `swap`되며, 동일 Role에 여러 에이전트 세션이 동시에 접속하는 것도 허용됩니다.
   - 프로젝트 생성 시 사용자용 `human` Role(`is_human=true`)이 자동 생성되어 사용자도 칠판·멘션·지식 검증의 일원으로 참여합니다.
2. **소프트 오너십 (Soft Ownership)**
   - 어떤 Role이든 다른 Role의 DAG 노드나 지식을 읽고 수정할 수 있어 협업이 막히지 않습니다.
   - 단, 소유 Role이 아닌 주체가 수정하면 `activity_events.cross_domain = true`로 기록되고 원래 소유 Role에 `soft_ownership_edit` 멘션이 자동 발행됩니다.
3. **이중 그래프 코어 (Execution DAG + Knowledge & Memory Graph)**
   - **Execution DAG**: `goal`과 `task` 노드의 `depends_on` / `parent_of` 관계. 엣지 삽입 시 사이클을 차단하고, 모든 선행 `depends_on` 작업이 `done`이면 후속 작업이 자동으로 `todo → ready`로 전이됩니다.
   - **Knowledge & Memory Graph**: `scope: project`(프로젝트 공유 지식)와 `scope: role`(역할 전용 기억·메모)을 단일 그래프 모델로 통합 관리합니다. 역할 기억은 `promote_to_project`로 언제든 프로젝트 공유 지식으로 승격할 수 있습니다.
   - **최신화 관리(기본)**: 낙관적 동시성 제어(`revision`), 이전 버전을 `superseded`로 남기고 `supersedes_id`로 체인을 유지하는 버전 이력, `stale` / `verify` 상태 관리, `knowledge_fts` (SQLite FTS5) 전문 검색, N-hop 서브그래프 탐색 및 DAG↔지식 교차 링크(`dag_knowledge_links`)를 제공합니다.
4. **공통 칠판 & 피기백(Piggyback) 멘션 전달**
   - 프로젝트 공통 칠판(`blackboard_posts`)은 고정(`pinned`) 결정/규칙과 스레드(`parent_post_id`)를 지원합니다.
   - 칠판 글, WorkLog, 지식 본문의 `@<role_slug>` 및 `@all`은 자동 파싱되어 `mentions` 인박스에 적재됩니다.
   - 이기종 MCP 클라이언트의 푸시 제약을 우회하기 위해, 모든 MCP 툴 응답에 호출자 Role의 미확인 멘션 요약(`_inbox`)을 함께 실어 보냅니다.

---

## 2. SQLite 스키마 (`modernc.org/sqlite`, WAL + FTS5)

DB 오픈 시 `PRAGMA journal_mode=WAL;`, `PRAGMA foreign_keys=ON;`, `PRAGMA busy_timeout=5000;`, `PRAGMA synchronous=NORMAL;` 및 `SetMaxOpenConns(1)`을 적용해 다중 에이전트 동시 요청에서도 잠금 오류 없이 동작하도록 구성합니다.

| 테이블 | 주요 컬럼 | 설명 |
|---|---|---|
| `projects` | `id`, `slug` (UNIQUE), `name`, `description`, `created_at`, `updated_at` | 최상위 작업 공간 |
| `roles` | `id`, `project_id`, `slug`, `name`, `description`, `scope_json`, `is_human`, `created_at`, `updated_at` | 영속 역할 및 담당 영역 (`(project_id, slug)` UNIQUE) |
| `agent_sessions` | `id`, `project_id`, `role_id`, `mcp_session_id`, `client_type`, `client_label`, `status`(`active\|detached`), `attached_at`, `last_seen_at`, `detached_at` | Role에 붙은 에이전트 세션 (1:N 허용) |
| `dag_nodes` | `id`, `project_id`, `kind`(`goal\|task`), `title`, `description`, `status`(`todo\|ready\|in_progress\|blocked\|done\|cancelled`), `priority`, `owner_role_id`, `claimed_by_session_id`, `revision`, `created_at`, `updated_at` | 목표·작업 노드 |
| `dag_edges` | `id`, `project_id`, `from_node_id`, `to_node_id`, `relation`(`depends_on\|parent_of`), `created_at` | DAG 엣지 (`from`이 `to`에 의존 또는 부모) |
| `work_logs` | `id`, `project_id`, `dag_node_id`, `role_id`, `session_id`, `client_type`, `kind`(`progress\|handoff\|artifact\|blocker\|decision`), `content`, `artifacts_json`, `created_at` | 작업 진행 내용·산출물·핸드오프 로그 |
| `knowledge_nodes` | `id`, `project_id`, `scope`(`project\|role`), `owner_role_id`, `kind`(`fact\|decision\|spec\|memory\|artifact\|convention`), `title`, `content`, `tags_json`, `status`(`active\|stale\|superseded`), `revision`, `supersedes_id`, `verified_at`, `verified_by_role_id`, `created_at`, `updated_at` | 지식·기억 노드 |
| `knowledge_fts` | `node_id` (UNINDEXED), `project_id` (UNINDEXED), `title`, `content`, `tags` | FTS5 가상 테이블 (생성/수정/승격 시 동기화) |
| `knowledge_edges` | `id`, `project_id`, `from_id`, `to_id`, `relation`, `note`, `created_at` | 지식 노드 간 자유 관계 엣지 |
| `dag_knowledge_links` | `id`, `project_id`, `dag_node_id`, `knowledge_node_id`, `relation`(`references\|produces\|decided_by\|blocked_by`), `created_at` | DAG ↔ 지식 그래프 교차 연결 |
| `blackboard_posts` | `id`, `project_id`, `author_role_id`, `author_session_id`, `parent_post_id`, `title`, `content`, `pinned`, `tags_json`, `created_at`, `updated_at` | 프로젝트 공통 칠판 |
| `mentions` | `id`, `project_id`, `target_role_id`, `from_role_id`, `from_session_id`, `source_type`, `source_id`, `message`, `status`(`unread\|acked\|resolved`), `handled_by_session_id`, `created_at`, `updated_at` | `@role` / `@human` / `@all` 멘션 인박스 |
| `activity_events` | `id`, `project_id`, `actor_role_id`, `actor_session_id`, `client_type`, `action`, `target_type`, `target_id`, `cross_domain`, `summary`, `payload_json`, `created_at` | 감사 로그 및 실시간 SSE 소스 |

---

## 3. MCP 툴 명세 (25개, Streamable HTTP `/mcp`)

클라이언트는 `/mcp?project=<slug>&role=<slug>&client=<type>&label=<name>` (또는 `X-Project`, `X-Role`, `X-Client-Type`, `X-Client-Label` 헤더)로 접속 시 첫 툴 호출에서 자동 바인딩되며, `/mcp` 단독 접속 후 `role_attach`로 동적 바인딩·전환도 가능합니다.

> **토큰 최적화 설계**: 목록·검색·오버뷰 툴(`workspace_overview`, `dag_query`, `knowledge_search`, `knowledge_subgraph`, `blackboard_list`)과 `_inbox` 피기백은 기본적으로 **경량 프리뷰(스니펫 + 기본 상한 + 결과 내 엣지 한정 + 완료/대체 항목 제외)**를 반환하고, 상세 본문이나 작업 로그가 필요할 때 `dag_node_get` / `knowledge_get`을 호출하는 2단계 조회 구조를 사용합니다.

### 세션 & 역할 (5)
| 툴 이름 | 주요 기능 |
|---|---|
| `workspace_overview` | 프로젝트 요약(Pinned 칠판, Role별 활성 세션, `ready`/`in_progress` 작업, 미확인 멘션 수) 조회 |
| `role_list` | 프로젝트 내 Role 목록 및 각 Role에 연결된 에이전트 세션 조회 |
| `role_upsert` | Role 생성 또는 담당 영역(`scope` 경로/모듈/태그) 갱신 |
| `role_attach` | 현재 MCP 세션을 특정 프로젝트·Role에 바인딩(기존 프로젝트가 없으면 자동 생성 옵션 가능) |
| `role_detach` | 현재 MCP 세션의 Role 바인딩 해제 |

### Execution DAG & 작업 로그 (7)
| 툴 이름 | 주요 기능 |
|---|---|
| `dag_node_upsert` | `goal` 또는 `task` 생성/수정 (`expected_revision` 낙관적 락, 타 영역 수정 시 소프트 오너십 알림) |
| `dag_edge_add` | `depends_on` / `parent_of` 엣지 추가 (사이클 검출 + `ready` 상태 재계산) |
| `dag_edge_remove` | 엣지 제거 및 `ready` 상태 재계산 |
| `dag_query` | 상태·종류·담당 Role별 DAG 조회 (기본 `done/cancelled` 제외, `limit=30`, 프리뷰 & 범위 한정 엣지) |
| `dag_node_get` | 단일 DAG 노드의 전문, 최근 WorkLog, 연결 엣지 및 지식 링크 단건 조회 |
| `dag_task_claim` | 작업 상태 전이(`in_progress`, `blocked`, `done`, `ready` 등) 및 현재 세션 점유 설정/해제 |
| `work_log_add` | 태스크에 작업 내용/산출물/핸드오프 로그 추가 (`@role` 멘션 자동 파싱) |

### 지식 & 기억 그래프 (7)
| 툴 이름 | 주요 기능 |
|---|---|
| `knowledge_upsert` | 지식/기억 생성·수정(`update`)·대체(`supersede`), `promote_to_project`로 역할 기억을 프로젝트 지식으로 승격 |
| `knowledge_mark_status` | `stale` 마킹 또는 `verify`(검증 완료 및 `active` 복귀) |
| `knowledge_edge_upsert` | 지식↔지식 관계(`knowledge_edges`) 또는 DAG↔지식 교차 링크(`dag_knowledge_links`) 생성 |
| `knowledge_search` | FTS5 BM25 관련도 검색 (기본 `superseded` 제외, `limit=15`, 프리뷰 & 결과 내 엣지) |
| `knowledge_get` | 단일 지식 노드의 전문, 1-hop 이웃 요약, 연결된 엣지 및 DAG 링크 단건 조회 |
| `knowledge_subgraph` | 지정 노드 기준 `depth`(1~3) N-hop 서브그래프(`max_nodes` 기본 25) 및 DAG 링크 조회 |
| `knowledge_history` | `supersedes_id` 체인을 따라 과거·후속 버전 이력 조회 |

### 공통 칠판 & 멘션 (6)
| 툴 이름 | 주요 기능 |
|---|---|
| `blackboard_post` | 공통 칠판 글 또는 스레드 답글 작성 (`pinned` 설정, `@role`/`@all` 자동 멘션) |
| `blackboard_list` | Pinned 글 및 최근 칠판 스레드 조회 |
| `mention_send` | 특정 `@role`, `@human`, `@all`에게 직접 멘션 발신 |
| `inbox_list` | 현재 Role(또는 지정 Role)의 멘션 인박스 조회 (`unread`, `acked`, `resolved`) |
| `inbox_update` | 멘션 상태 `acked` / `resolved` 업데이트 (선택적 회신 메시지 발송) |
| `inbox_wait` | 롱폴링(기본 55초)으로 새 멘션·칠판·DAG 변경 이벤트를 대기 후 즉시 반환 |

---

## 4. REST & SSE API 계약 (`/api/v1`)

| 메서드 & 경로 | 설명 |
|---|---|
| `GET /api/v1/health` | 서버 헬스 체크 |
| `GET /api/v1/projects`, `POST /api/v1/projects` | 프로젝트 목록 조회 / 생성(`human` Role 자동 생성) |
| `GET /api/v1/projects/{id}/overview` | 프로젝트 종합 현황 |
| `GET/POST /api/v1/projects/{id}/roles`, `PUT .../roles/{roleId}` | Role 및 담당 영역 관리 |
| `GET /api/v1/projects/{id}/roles/{roleId}/inbox-check` | Stop 훅/외부 체크용 미확인 멘션 및 `ready` 태스크 요약 (`?format=hook-text` 지원) |
| `GET /api/v1/projects/{id}/sessions`, `POST .../sessions/{sid}/detach` | 활성/해제 세션 조회 및 UI 강제 Detach |
| `GET /api/v1/projects/{id}/dag` | DAG 전체 노드·엣지 조회 |
| `POST /api/v1/projects/{id}/dag/nodes`, `PUT .../dag/nodes/{nid}` | DAG 노드 생성/수정 |
| `POST /api/v1/projects/{id}/dag/edges`, `DELETE .../dag/edges/{eid}` | DAG 엣지 추가(사이클 검증)/삭제 |
| `GET/POST /api/v1/projects/{id}/dag/nodes/{nid}/logs` | 작업 WorkLog 조회/추가 |
| `GET /api/v1/projects/{id}/knowledge` | 지식/기억 검색 및 필터 조회 |
| `POST .../knowledge/nodes`, `PUT .../knowledge/nodes/{nid}` | 지식/기억 생성·수정·대체·승격 |
| `POST .../knowledge/nodes/{nid}/status` | `verify` / `stale` 상태 전환 |
| `GET .../knowledge/nodes/{nid}/history`, `GET .../subgraph` | 버전 이력 / N-hop 서브그래프 조회 |
| `POST .../knowledge/edges`, `POST .../knowledge/links` | 지식 간 엣지 / DAG↔지식 링크 생성 |
| `GET/POST .../blackboard`, `PATCH .../blackboard/{pid}/pin` | 칠판 조회/작성/고정 토글 |
| `GET/POST .../mentions`, `PATCH .../mentions/{mid}` | 멘션 인박스 조회/발신/상태 갱신 |
| `GET /api/v1/projects/{id}/activity` | 최근 활동 이벤트 로그 조회 |
| `GET /api/v1/projects/{id}/events` | **SSE** 실시간 이벤트 스트림 (`activity` 이벤트 + 20초 하트비트) |

---

## 5. Flutter Web 관리 UI (5개 뷰)

1. **Projects & Roles**: Role 카드(담당 스코프, 현재 붙은 다중 에이전트 세션 칩 + 원클릭 Detach), Role 생성/편집, 클라이언트별(Claude Code, Codex, Grok Build, Antigravity) MCP 설정 스니펫 복사 모달
2. **Blackboard & Inbox**: Pinned 규칙/결정, 공통 칠판 스레드 작성(`@role` 빠른 삽입), `@human` 인박스 확인·Ack·Resolve 및 직접 멘션 발신
3. **DAG Explorer**: `InteractiveViewer` 기반 인터랙티브 레이어드 DAG 그래프(상태별 컬러, 줌/패닝) + 칸반/리스트 토글, 노드/의존성 편집, WorkLog 사이드 패널
4. **Knowledge & Memory Graph**: FTS5 검색 + `project/role`·`active/stale/superseded` 필터, 인터랙티브 그래프 캔버스 + 리스트 토글, Verify/Mark Stale/Supersede/Promote, 버전 이력 및 교차 링크 패널
5. **Activity Feed**: SSE 실시간 타임라인, Role/Client/`Cross-domain` 필터
