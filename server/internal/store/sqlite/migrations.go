package sqlite

import "database/sql"

func Migrate(db *sql.DB) error {
	stmts := []string{
		`CREATE TABLE IF NOT EXISTS projects (
			id TEXT PRIMARY KEY,
			slug TEXT NOT NULL UNIQUE,
			name TEXT NOT NULL,
			description TEXT NOT NULL DEFAULT '',
			autopilot INTEGER NOT NULL DEFAULT 0,
			root_path TEXT NOT NULL DEFAULT '',
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL
		);`,
		`CREATE TABLE IF NOT EXISTS roles (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			slug TEXT NOT NULL,
			name TEXT NOT NULL,
			description TEXT NOT NULL DEFAULT '',
			scope_json TEXT NOT NULL DEFAULT '{}',
			launcher_json TEXT NOT NULL DEFAULT '{}',
			is_human INTEGER NOT NULL DEFAULT 0,
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL,
			UNIQUE(project_id, slug)
		);`,
		`CREATE TABLE IF NOT EXISTS agent_sessions (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			role_id TEXT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
			mcp_session_id TEXT NOT NULL DEFAULT '',
			client_type TEXT NOT NULL,
			client_label TEXT NOT NULL DEFAULT '',
			model TEXT NOT NULL DEFAULT '',
			reasoning_effort TEXT NOT NULL DEFAULT '',
			last_tool TEXT NOT NULL DEFAULT '',
			last_action_at TEXT,
			status TEXT NOT NULL DEFAULT 'active',
			attached_at TEXT NOT NULL,
			last_seen_at TEXT NOT NULL,
			detached_at TEXT
		);`,
		`CREATE INDEX IF NOT EXISTS idx_agent_sessions_project_status ON agent_sessions(project_id, status);`,
		`CREATE INDEX IF NOT EXISTS idx_agent_sessions_role_status ON agent_sessions(role_id, status);`,
		`UPDATE agent_sessions
		 SET status = 'detached', detached_at = COALESCE(detached_at, last_seen_at)
		 WHERE status = 'active'
		   AND id NOT IN (
		     SELECT id FROM (
		       SELECT id, ROW_NUMBER() OVER (PARTITION BY project_id, role_id ORDER BY attached_at DESC, rowid DESC) AS rn
		       FROM agent_sessions
		       WHERE status = 'active'
		     ) WHERE rn = 1
		   );`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_agent_sessions_one_active_per_role
		 ON agent_sessions(project_id, role_id) WHERE status = 'active';`,
		`CREATE TABLE IF NOT EXISTS dag_nodes (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			kind TEXT NOT NULL,
			title TEXT NOT NULL,
			description TEXT NOT NULL DEFAULT '',
			status TEXT NOT NULL DEFAULT 'todo',
			priority INTEGER NOT NULL DEFAULT 0,
			owner_role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			claimed_by_session_id TEXT REFERENCES agent_sessions(id) ON DELETE SET NULL,
			revision INTEGER NOT NULL DEFAULT 1,
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_dag_nodes_project ON dag_nodes(project_id, status);`,
		`CREATE TABLE IF NOT EXISTS dag_edges (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			from_node_id TEXT NOT NULL REFERENCES dag_nodes(id) ON DELETE CASCADE,
			to_node_id TEXT NOT NULL REFERENCES dag_nodes(id) ON DELETE CASCADE,
			relation TEXT NOT NULL,
			created_at TEXT NOT NULL,
			UNIQUE(from_node_id, to_node_id, relation)
		);`,
		`CREATE INDEX IF NOT EXISTS idx_dag_edges_project ON dag_edges(project_id);`,
		`CREATE TABLE IF NOT EXISTS work_logs (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			dag_node_id TEXT NOT NULL REFERENCES dag_nodes(id) ON DELETE CASCADE,
			role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			session_id TEXT REFERENCES agent_sessions(id) ON DELETE SET NULL,
			client_type TEXT NOT NULL DEFAULT '',
			kind TEXT NOT NULL DEFAULT 'progress',
			content TEXT NOT NULL,
			artifacts_json TEXT NOT NULL DEFAULT '[]',
			created_at TEXT NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_work_logs_node ON work_logs(dag_node_id, created_at);`,
		`CREATE TABLE IF NOT EXISTS knowledge_nodes (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			scope TEXT NOT NULL DEFAULT 'project',
			owner_role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			kind TEXT NOT NULL DEFAULT 'fact',
			title TEXT NOT NULL,
			content TEXT NOT NULL,
			tags_json TEXT NOT NULL DEFAULT '[]',
			status TEXT NOT NULL DEFAULT 'active',
			revision INTEGER NOT NULL DEFAULT 1,
			supersedes_id TEXT REFERENCES knowledge_nodes(id) ON DELETE SET NULL,
			verified_at TEXT,
			verified_by_role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_knowledge_project_status ON knowledge_nodes(project_id, status, scope);`,
		`CREATE VIRTUAL TABLE IF NOT EXISTS knowledge_fts USING fts5(
			node_id UNINDEXED,
			project_id UNINDEXED,
			title,
			content,
			tags
		);`,
		`CREATE TABLE IF NOT EXISTS knowledge_edges (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			from_id TEXT NOT NULL REFERENCES knowledge_nodes(id) ON DELETE CASCADE,
			to_id TEXT NOT NULL REFERENCES knowledge_nodes(id) ON DELETE CASCADE,
			relation TEXT NOT NULL,
			note TEXT NOT NULL DEFAULT '',
			created_at TEXT NOT NULL,
			UNIQUE(from_id, to_id, relation)
		);`,
		`CREATE INDEX IF NOT EXISTS idx_knowledge_edges_project ON knowledge_edges(project_id);`,
		`CREATE TABLE IF NOT EXISTS dag_knowledge_links (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			dag_node_id TEXT NOT NULL REFERENCES dag_nodes(id) ON DELETE CASCADE,
			knowledge_node_id TEXT NOT NULL REFERENCES knowledge_nodes(id) ON DELETE CASCADE,
			relation TEXT NOT NULL,
			created_at TEXT NOT NULL,
			UNIQUE(dag_node_id, knowledge_node_id, relation)
		);`,
		`CREATE INDEX IF NOT EXISTS idx_dag_knowledge_links_project ON dag_knowledge_links(project_id);`,
		`CREATE TABLE IF NOT EXISTS blackboard_posts (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			author_role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			author_session_id TEXT REFERENCES agent_sessions(id) ON DELETE SET NULL,
			parent_post_id TEXT REFERENCES blackboard_posts(id) ON DELETE CASCADE,
			title TEXT NOT NULL DEFAULT '',
			content TEXT NOT NULL,
			pinned INTEGER NOT NULL DEFAULT 0,
			tags_json TEXT NOT NULL DEFAULT '[]',
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_blackboard_project ON blackboard_posts(project_id, pinned, created_at);`,
		`CREATE TABLE IF NOT EXISTS mentions (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			target_role_id TEXT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
			from_role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			from_session_id TEXT REFERENCES agent_sessions(id) ON DELETE SET NULL,
			source_type TEXT NOT NULL,
			source_id TEXT NOT NULL DEFAULT '',
			message TEXT NOT NULL,
			status TEXT NOT NULL DEFAULT 'unread',
			handled_by_session_id TEXT REFERENCES agent_sessions(id) ON DELETE SET NULL,
			read_at TEXT,
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_mentions_target_status ON mentions(project_id, target_role_id, status);`,
		`CREATE TABLE IF NOT EXISTS activity_events (
			id TEXT PRIMARY KEY,
			project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
			actor_role_id TEXT REFERENCES roles(id) ON DELETE SET NULL,
			actor_session_id TEXT REFERENCES agent_sessions(id) ON DELETE SET NULL,
			client_type TEXT NOT NULL DEFAULT '',
			action TEXT NOT NULL,
			target_type TEXT NOT NULL,
			target_id TEXT NOT NULL,
			cross_domain INTEGER NOT NULL DEFAULT 0,
			summary TEXT NOT NULL,
			payload_json TEXT NOT NULL DEFAULT '{}',
			created_at TEXT NOT NULL
		);`,
		`CREATE INDEX IF NOT EXISTS idx_activity_project_time ON activity_events(project_id, created_at DESC);`,
		`CREATE TABLE IF NOT EXISTS team_presets (
			id TEXT PRIMARY KEY,
			name TEXT NOT NULL UNIQUE,
			description TEXT NOT NULL DEFAULT '',
			roles_json TEXT NOT NULL DEFAULT '[]',
			created_at TEXT NOT NULL,
			updated_at TEXT NOT NULL
		);`,
	}

	for _, s := range stmts {
		if _, err := db.Exec(s); err != nil {
			return err
		}
	}
	for _, col := range []struct{ table, name, typ string }{
		{"projects", "autopilot", "INTEGER NOT NULL DEFAULT 0"},
		{"projects", "root_path", "TEXT NOT NULL DEFAULT ''"},
		{"roles", "launcher_json", "TEXT NOT NULL DEFAULT '{}'"},
		{"mentions", "read_at", "TEXT"},
		{"agent_sessions", "model", "TEXT NOT NULL DEFAULT ''"},
		{"agent_sessions", "reasoning_effort", "TEXT NOT NULL DEFAULT ''"},
		{"agent_sessions", "last_tool", "TEXT NOT NULL DEFAULT ''"},
		{"agent_sessions", "last_action_at", "TEXT"},
	} {
		if err := ensureColumn(db, col.table, col.name, col.typ); err != nil {
			return err
		}
	}
	return nil
}

func ensureColumn(db *sql.DB, table, column, colType string) error {
	rows, err := db.Query("PRAGMA table_info(" + table + ")")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var cid int
		var name, ctype string
		var notNull int
		var dflt sql.NullString
		var pk int
		if err := rows.Scan(&cid, &name, &ctype, &notNull, &dflt, &pk); err != nil {
			return err
		}
		if name == column {
			return nil
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	_, err = db.Exec("ALTER TABLE " + table + " ADD COLUMN " + column + " " + colType)
	return err
}
