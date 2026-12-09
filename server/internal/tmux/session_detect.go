package tmux

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"dub-namattara/server/internal/domain"
)

const (
	defaultSessionDetectTimeout  = 45 * time.Second
	defaultSessionDetectInterval = 500 * time.Millisecond
)

var trailingUUIDRegex = regexp.MustCompile(`([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\.jsonl$`)

type watcherEntry struct {
	id     uint64
	cancel context.CancelFunc
}

func (m *Manager) codexSessionsDir() string {
	if m != nil && strings.TrimSpace(m.CodexSessionsDir) != "" {
		return expandHome(m.CodexSessionsDir)
	}
	return expandHome("~/.codex/sessions")
}

func (m *Manager) agyBrainDir() string {
	if m != nil && strings.TrimSpace(m.AgyBrainDir) != "" {
		return expandHome(m.AgyBrainDir)
	}
	return expandHome("~/.gemini/antigravity-cli/brain")
}

func (m *Manager) sessionDetectTimeout() time.Duration {
	if m != nil && m.SessionDetectTimeout > 0 {
		return m.SessionDetectTimeout
	}
	return defaultSessionDetectTimeout
}

func (m *Manager) sessionDetectInterval() time.Duration {
	if m != nil && m.SessionDetectInterval > 0 {
		return m.SessionDetectInterval
	}
	return defaultSessionDetectInterval
}

func watcherKey(projectID, roleID string) string {
	return projectID + ":" + roleID
}

func (m *Manager) cancelWatcher(projectID, roleID string) {
	if m == nil {
		return
	}
	key := watcherKey(projectID, roleID)
	m.watcherMu.Lock()
	entry, ok := m.watchers[key]
	if ok {
		delete(m.watchers, key)
	}
	m.watcherMu.Unlock()
	if ok && entry.cancel != nil {
		entry.cancel()
	}
}

func (m *Manager) startSessionIDWatcher(
	proj domain.Project,
	role domain.Role,
	agent string,
	launchTime time.Time,
	onAssigned func(roleID, cliSessionID string),
) {
	if m == nil || onAssigned == nil {
		return
	}
	key := watcherKey(proj.ID, role.ID)
	ctx, cancel := context.WithTimeout(context.Background(), m.sessionDetectTimeout())

	m.watcherMu.Lock()
	if prev, ok := m.watchers[key]; ok {
		delete(m.watchers, key)
		if prev.cancel != nil {
			prev.cancel()
		}
	}
	if m.watchers == nil {
		m.watchers = make(map[string]watcherEntry)
	}
	m.watcherSeq++
	seq := m.watcherSeq
	m.watchers[key] = watcherEntry{id: seq, cancel: cancel}
	m.watcherMu.Unlock()

	codexDir := m.codexSessionsDir()
	agyDir := m.agyBrainDir()
	interval := m.sessionDetectInterval()
	prevID := strings.TrimSpace(role.Launcher.LastSessionID)

	go func() {
		ticker := time.NewTicker(interval)
		defer func() {
			ticker.Stop()
			cancel()
			m.watcherMu.Lock()
			if cur, ok := m.watchers[key]; ok && cur.id == seq {
				delete(m.watchers, key)
			}
			m.watcherMu.Unlock()
		}()

		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				var detected string
				switch agent {
				case "codex":
					detected = detectCodexSessionID(codexDir, proj.Slug, role.Slug, launchTime)
				case "antigravity":
					detected = detectAntigravitySessionID(agyDir, proj.Slug, role.Slug, launchTime)
				default:
					return
				}
				if detected != "" && detected != prevID {
					onAssigned(role.ID, detected)
					return
				}
			}
		}
	}()
}

func rolePromptMarkers(projectSlug, roleSlug string) ([]byte, []byte) {
	raw := fmt.Sprintf("dub-namattara project %q as role '@%s'", projectSlug, roleSlug)
	marshaled, err := json.Marshal(raw)
	if err != nil || len(marshaled) < 2 {
		return []byte(raw), []byte(raw)
	}
	escaped := marshaled[1 : len(marshaled)-1]
	return []byte(raw), escaped
}

func fileContainsAnyMarker(path string, raw, escaped []byte) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer func() { _ = f.Close() }()

	st, err := f.Stat()
	if err != nil {
		return false
	}
	size := st.Size()

	const headLimit = 131072 // 128 KB
	const tailLimit = 65536  // 64 KB

	headBuf := make([]byte, headLimit)
	n, err := io.ReadFull(f, headBuf)
	if err != nil && err != io.EOF && err != io.ErrUnexpectedEOF {
		return false
	}
	headChunk := headBuf[:n]
	if bytes.Contains(headChunk, raw) || bytes.Contains(headChunk, escaped) {
		return true
	}

	if size > int64(headLimit) {
		offset := size - int64(tailLimit)
		if offset < 0 {
			offset = 0
		}
		tailBuf := make([]byte, int(size-offset))
		tn, rErr := f.ReadAt(tailBuf, offset)
		if rErr != nil && rErr != io.EOF {
			return false
		}
		tailChunk := tailBuf[:tn]
		if bytes.Contains(tailChunk, raw) || bytes.Contains(tailChunk, escaped) {
			return true
		}
	}
	return false
}

func detectAntigravitySessionID(brainDir, projSlug, roleSlug string, since time.Time) string {
	entries, err := os.ReadDir(brainDir)
	if err != nil {
		return ""
	}
	raw, escaped := rolePromptMarkers(projSlug, roleSlug)

	var bestID string
	var bestMod time.Time
	for _, entry := range entries {
		if !entry.IsDir() || strings.HasPrefix(entry.Name(), ".") {
			continue
		}
		transcriptPath := filepath.Join(brainDir, entry.Name(), ".system_generated", "logs", "transcript.jsonl")
		st, err := os.Stat(transcriptPath)
		if err != nil || st.ModTime().Before(since) {
			continue
		}
		if fileContainsAnyMarker(transcriptPath, raw, escaped) {
			if bestID == "" || st.ModTime().After(bestMod) {
				bestID = entry.Name()
				bestMod = st.ModTime()
			}
		}
	}
	return bestID
}

func detectCodexSessionID(sessionsDir, projSlug, roleSlug string, since time.Time) string {
	if _, err := os.Stat(sessionsDir); err != nil {
		return ""
	}
	raw, escaped := rolePromptMarkers(projSlug, roleSlug)

	var bestID string
	var bestMod time.Time
	_ = filepath.WalkDir(sessionsDir, func(path string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return nil
		}
		if d.IsDir() {
			if path != sessionsDir && strings.HasPrefix(d.Name(), ".") {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(d.Name(), ".jsonl") {
			return nil
		}
		info, err := d.Info()
		if err != nil || info.ModTime().Before(since) {
			return nil
		}
		if !fileContainsAnyMarker(path, raw, escaped) {
			return nil
		}
		sid := extractCodexSessionID(path)
		if sid == "" {
			return nil
		}
		if bestID == "" || info.ModTime().After(bestMod) {
			bestID = sid
			bestMod = info.ModTime()
		}
		return nil
	})
	return bestID
}

func extractCodexSessionID(path string) string {
	f, err := os.Open(path)
	if err == nil {
		defer func() { _ = f.Close() }()
		reader := bufio.NewReader(f)
		line, lErr := reader.ReadBytes('\n')
		if len(line) > 0 && (lErr == nil || lErr == io.EOF) {
			var meta struct {
				Payload struct {
					ID        string `json:"id"`
					SessionID string `json:"session_id"`
				} `json:"payload"`
			}
			if json.Unmarshal(bytes.TrimSpace(line), &meta) == nil {
				if id := strings.TrimSpace(meta.Payload.ID); id != "" {
					return id
				}
				if id := strings.TrimSpace(meta.Payload.SessionID); id != "" {
					return id
				}
			}
		}
	}
	if matches := trailingUUIDRegex.FindStringSubmatch(filepath.Base(path)); len(matches) == 2 {
		return matches[1]
	}
	return ""
}
