package main

import (
	"encoding/json"
	"testing"
	"time"
)

func TestSinceIsWhenThePCWokeUp(t *testing.T) {
	t0 := time.Unix(1_800_000_000, 0)
	s := newSince(t0)
	for i := 1; i <= 20; i++ {
		s.tick(t0.Add(time.Duration(i) * 30 * time.Second))
	}
	if got := s.unix(t0.Add(11 * time.Minute)); got != t0.Unix() {
		t.Error("it was on all the time", got)
	}
	woke := t0.Add(8 * time.Hour)
	if got := s.unix(woke); got != woke.Unix() {
		t.Error("it slept", got)
	}
	if got := s.unix(woke.Add(time.Minute)); got != woke.Unix() {
		t.Error("asked twice", got)
	}
}

func TestHelloSaysSinceWhen(t *testing.T) {
	f := start(t, func(map[string]any) string { return "hi" })
	_, b := f.ask(t, "GET", "/pc/hello", nil)
	var got struct{ Since int64 }
	if err := json.Unmarshal(b, &got); err != nil || time.Now().Unix()-got.Since > 120 || got.Since == 0 {
		t.Error(string(b), err)
	}
}
