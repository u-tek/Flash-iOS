package main

import (
	_ "embed"
	"encoding/base64"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"rsc.io/qr"
)

//go:embed page.html
var pageHTML []byte

func (a *App) page(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; connect-src 'self'; frame-ancestors 'none'")
	w.Header().Set("Cache-Control", "no-store")
	_, _ = w.Write(pageHTML)
}

func (a *App) state(w http.ResponseWriter, r *http.Request) {
	s, link := a.settings(), a.link()
	code := ""
	if link != "" {
		if c, err := qr.Encode(link, qr.M); err == nil {
			c.Scale = 6
			code = "data:image/png;base64," + base64.StdEncoding.EncodeToString(c.PNG())
		}
	}
	own := a.brain.own()
	list := []map[string]any{}
	for _, m := range catalogue {
		list = append(list, map[string]any{"id": "own:" + m.File, "file": m.File, "name": m.Name, "note": m.Needs, "gb": m.GB, "here": slices.Contains(own, m.File)})
	}
	for _, f := range own {
		if !slices.ContainsFunc(catalogue, func(m Model) bool { return m.File == f }) {
			list = append(list, map[string]any{"id": "own:" + f, "file": f, "name": title(f), "here": true})
		}
	}
	for _, c := range a.brain.others(r.Context()) {
		list = append(list, map[string]any{"id": c.ID, "name": c.Name, "note": c.Via, "here": true})
	}
	a.brain.mu.Lock()
	problem := a.brain.problem
	a.brain.mu.Unlock()
	a.mu.Lock()
	seen := a.seen
	a.mu.Unlock()
	ago := -1
	if !seen.IsZero() {
		ago = int(time.Since(seen).Seconds())
	}
	reply(w, map[string]any{
		"videos":  a.videos.look(r.Context(), false),
		"version": version, "link": link, "qr": code, "paired": s.Paired, "seen": ago,
		"model": s.Model, "speed": s.Speeds[s.Model], "ready": a.brain.ready(r.Context()), "problem": problem, "models": list, "downloads": append(a.brain.get.list(), a.comfy.get.list()...),
		"comfy": a.comfy.state(r.Context()), "comfyAt": s.Comfy, "awake": s.Awake, "startup": startsWithComputer(), "firewall": firewallOpen(),
		"help": a.help.state(), "screen": a.screen.state(),
	})
}

func (a *App) do(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 1<<16)
	q, ok := read[struct {
		Value string `json:"value"`
		On    bool   `json:"on"`
	}](w, r)
	if !ok {
		return
	}
	var err error
	switch r.PathValue("what") {
	case "use":
		a.brain.use(q.Value)
	case "add":
		err = a.brain.add(q.Value)
	case "remove":
		if slices.Contains(a.brain.own(), q.Value) {
			if a.settings().Model == "own:"+q.Value {
				a.brain.use("")
				a.brain.halt()
				time.Sleep(time.Second)
			}
			err = os.Remove(filepath.Join(a.brain.folder(), q.Value))
		}
	case "comfy":
		at := strings.TrimRight(strings.TrimSpace(q.Value), "/")
		if u, e := url.Parse(at); at != "" && (e != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https")) {
			http.Error(w, "Write it like http://127.0.0.1:8188", http.StatusBadRequest)
			return
		}
		a.change(func(s *Settings) { s.Comfy = at })
	case "pictures":
		err = a.comfy.fetch(r.Context())
	case "videos":
		err = a.videos.fetch(r.Context())
	case "awake":
		a.change(func(s *Settings) { s.Awake = q.On })
		stayAwake(q.On)
	case "firewall":
		err = openFirewall(a.settings().Port)
	case "startup":
		err = startWithComputer(q.On)
	case "unpair":
		a.change(func(s *Settings) { s.Key, s.Paired = randomHex(32), false })
		a.help.clear()
		a.screen.finish(nil, "unpaired")
	case "screen":
		err = a.screen.turn(q.On)
	case "quit":
		reply(w, map[string]any{})
		go func() { time.Sleep(300 * time.Millisecond); a.stop() }()
		return
	default:
		http.NotFound(w, r)
		return
	}
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	reply(w, map[string]any{})
}
