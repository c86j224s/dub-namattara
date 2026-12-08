package events

import (
	"sync"

	"dub-namattara/server/internal/domain"
)

// Hub fans out ActivityEvent notifications per project to SSE subscribers.
type Hub struct {
	mu   sync.RWMutex
	subs map[string]map[chan domain.ActivityEvent]struct{}
}

func NewHub() *Hub {
	return &Hub{
		subs: make(map[string]map[chan domain.ActivityEvent]struct{}),
	}
}

func (h *Hub) Subscribe(projectID string) (<-chan domain.ActivityEvent, func()) {
	ch := make(chan domain.ActivityEvent, 64)
	h.mu.Lock()
	if h.subs[projectID] == nil {
		h.subs[projectID] = make(map[chan domain.ActivityEvent]struct{})
	}
	h.subs[projectID][ch] = struct{}{}
	h.mu.Unlock()

	unsubscribe := func() {
		h.mu.Lock()
		if set, ok := h.subs[projectID]; ok {
			delete(set, ch)
			if len(set) == 0 {
				delete(h.subs, projectID)
			}
		}
		h.mu.Unlock()
		close(ch)
	}
	return ch, unsubscribe
}

func (h *Hub) Publish(ev domain.ActivityEvent) {
	h.mu.RLock()
	set := h.subs[ev.ProjectID]
	for ch := range set {
		select {
		case ch <- ev:
		default:
			// Drop if subscriber buffer is full to never block writers.
		}
	}
	h.mu.RUnlock()
}
