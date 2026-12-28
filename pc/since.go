package main

import (
	"context"
	"sync"
	"time"
)

// Since knows when this PC was last switched on or woken up, as far as this program can tell: when
// it began, or when the clock jumped while it was running. The phone's routines that start "when my
// PC is on" go by it, so one start of the PC counts once, however often the phone asks.
type Since struct {
	mu       sync.Mutex
	at, last time.Time
}

const slept = 3 * time.Minute

func newSince(now time.Time) *Since { return &Since{at: now.Round(0), last: now.Round(0)} }

func (s *Since) tick(now time.Time) {
	now = now.Round(0) // the time on the wall: the other clock may stand still while the PC sleeps
	s.mu.Lock()
	defer s.mu.Unlock()
	if now.Sub(s.last) > slept {
		s.at = now
	}
	s.last = now
}

func (s *Since) unix(now time.Time) int64 {
	s.tick(now)
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.at.Unix()
}

func (s *Since) keep(ctx context.Context) {
	t := time.NewTicker(30 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.tick(time.Now())
		}
	}
}
