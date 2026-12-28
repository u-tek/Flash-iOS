// Flash-MoE for PC: runs a language model and ComfyUI for the iPhone app, over Tailscale.
//
// The phone sends a chat; the reply, the photos in it and the messages a companion writes first
// are made here and kept until the phone has them, so they also arrive with the app closed.
//
// It only listens on this computer itself and on its Tailscale address, and every request from
// the phone needs the key it got when it was paired.
package main

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

var version = "dev"

const defaultPort = 8799

// Settings are kept in the user's own folder, readable by them alone.
type Settings struct {
	Key    string `json:"key"`
	Port   int    `json:"port"`
	Model  string `json:"model"` // "own:<file>", "ollama:<name>", "lmstudio:<name>" or "strata:<name>"
	Comfy  string `json:"comfy"` // where ComfyUI answers, when it isn't found by itself
	Awake  bool   `json:"awake"`
	Paired bool   `json:"paired"`
	Screen bool   `json:"screen,omitempty"` // the phone may see and steer this screen
	// how fast each model writes here, in tokens a second
	Speeds map[string]float64 `json:"speeds,omitempty"`
}

type App struct {
	dir string
	mu  sync.Mutex
	set Settings

	brain  *Brain
	comfy  *Comfy
	outbox *Outbox
	jobs   *Jobs
	help   *Help   // what Claude Code asks the phone
	screen *Screen // this screen on the phone
	since  *Since

	seen     time.Time // when the phone was last here
	bound    map[string]bool
	quit     chan struct{}
	quitOnce sync.Once

	videos  *Videos
	changes *Changes // wishes for this app itself
}

func newApp(dir string) (*App, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	a := &App{dir: dir, bound: map[string]bool{}, quit: make(chan struct{})}
	a.set = Settings{Port: defaultPort, Awake: true}
	if b, err := os.ReadFile(filepath.Join(dir, "settings.json")); err == nil {
		_ = json.Unmarshal(b, &a.set)
	}
	if len(a.set.Key) != 64 {
		a.set.Key = randomHex(32)
	}
	if a.set.Port == 0 {
		a.set.Port = defaultPort
	}
	a.videos = newVideos(a)
	a.changes = newChanges(a)
	a.brain = newBrain(a)
	a.comfy = newComfy(a)
	a.outbox = openOutbox(filepath.Join(dir, "outbox.json"))
	a.jobs = newJobs(a)
	a.help = newHelp(a)
	a.screen = newScreen(a, theDesk())
	a.since = newSince(time.Now())
	return a, a.save()
}

func (a *App) settings() Settings { a.mu.Lock(); defer a.mu.Unlock(); return a.set }

func (a *App) change(f func(*Settings)) {
	a.mu.Lock()
	f(&a.set)
	a.mu.Unlock()
	if err := a.save(); err != nil {
		log.Print("settings: ", err)
	}
}

func (a *App) save() error {
	a.mu.Lock()
	b, _ := json.MarshalIndent(a.set, "", "  ")
	a.mu.Unlock()
	return writeFile(filepath.Join(a.dir, "settings.json"), b)
}

// writeFile replaces a file whole, so a crash never leaves half of one.
func writeFile(path string, b []byte) error {
	if err := os.WriteFile(path+".new", b, 0o600); err != nil {
		return err
	}
	return os.Rename(path+".new", path)
}

func randomHex(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

// MARK: who may ask

// phone serves requests from the paired phone.
func (a *App) phone(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		key := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		if subtle.ConstantTimeCompare([]byte(key), []byte(a.settings().Key)) != 1 {
			http.Error(w, "not paired", http.StatusUnauthorized)
			return
		}
		a.mu.Lock()
		a.seen = time.Now()
		first := !a.set.Paired
		a.mu.Unlock()
		if first {
			a.change(func(s *Settings) { s.Paired = true })
		}
		r.Body = http.MaxBytesReader(w, r.Body, 32<<20)
		h(w, r)
	}
}

// here serves the status page: only to a browser on this computer, and only when the page was
// opened by its own address (another site can't reach it through the browser).
func (a *App) here(h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		host, _, err := net.SplitHostPort(r.RemoteAddr)
		ip, err2 := netip.ParseAddr(host)
		name, _, err3 := net.SplitHostPort(r.Host)
		ok := err == nil && err2 == nil && err3 == nil && ip.Unmap().IsLoopback() && (name == "127.0.0.1" || name == "localhost")
		if o := r.Header.Get("Origin"); ok && o != "" {
			u, err := url.Parse(o)
			ok = err == nil && u.Host == r.Host
		}
		if ok && r.Method != http.MethodGet && r.Header.Get("X-Page") != "1" {
			ok = false
		}
		if !ok {
			http.NotFound(w, r)
			return
		}
		h(w, r)
	}
}

func (a *App) handler() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("GET /pc/hello", a.phone(a.hello))
	m.HandleFunc("GET /v1/models", a.phone(a.brain.models))
	m.HandleFunc("POST /v1/chat/completions", a.phone(a.brain.chat))
	m.HandleFunc("POST /pc/jobs", a.phone(a.jobs.start))
	m.HandleFunc("GET /pc/jobs/{id}", a.phone(a.jobs.follow))
	m.HandleFunc("DELETE /pc/jobs/{id}", a.phone(a.jobs.stop))
	m.HandleFunc("POST /pc/ahead", a.phone(a.jobs.ahead))
	m.HandleFunc("POST /pc/photo", a.phone(a.jobs.photo))
	m.HandleFunc("GET /pc/outbox", a.phone(a.outbox.serve))
	a.help.routes(m)
	a.screen.routes(m)
	m.HandleFunc("GET /{$}", a.here(a.page))
	m.HandleFunc("GET /state", a.here(a.state))
	m.HandleFunc("POST /do/{what}", a.here(a.do))
	a.videos.routes(m)
	a.changes.routes(m)
	return m
}

func (a *App) hello(w http.ResponseWriter, r *http.Request) {
	name, _ := os.Hostname()
	reply(w, map[string]any{"name": name, "version": version, "model": a.brain.name(), "ready": a.brain.ready(r.Context()), "speed": a.settings().Speeds[a.settings().Model], "pictures": a.comfy.canDraw(r.Context()),
		"asks": a.help.used(), "screen": a.screen.isOn(), "since": a.since.unix(time.Now())})
}

func reply(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(v)
}

func read[T any](w http.ResponseWriter, r *http.Request) (T, bool) {
	var v T
	if err := json.NewDecoder(r.Body).Decode(&v); err != nil {
		http.Error(w, "bad request", http.StatusBadRequest)
		return v, false
	}
	return v, true
}

// MARK: listening

var tailscale4, tailscale6 = netip.MustParsePrefix("100.64.0.0/10"), netip.MustParsePrefix("fd7a:115c:a1e0::/48")

// tailscaleAddresses are this computer's own addresses in the user's Tailscale network.
func tailscaleAddresses() []netip.Addr {
	var out []netip.Addr
	all, _ := net.InterfaceAddrs()
	for _, x := range all {
		n, ok := x.(*net.IPNet)
		if !ok {
			continue
		}
		if ip, ok := netip.AddrFromSlice(n.IP); ok && isTailscale(ip) {
			out = append(out, ip.Unmap())
		}
	}
	return out
}

func isTailscale(ip netip.Addr) bool {
	ip = ip.Unmap()
	return tailscale4.Contains(ip) || tailscale6.Contains(ip)
}

// listen follows Tailscale being started, stopped or signed in again.
func (a *App) listen(ctx context.Context, h http.Handler) {
	for {
		for _, ip := range tailscaleAddresses() {
			at := netip.AddrPortFrom(ip, uint16(a.settings().Port)).String()
			a.mu.Lock()
			have := a.bound[at]
			a.mu.Unlock()
			if have {
				continue
			}
			l, err := net.Listen("tcp", at)
			if err != nil {
				continue
			}
			a.setBound(at, true)
			go func() {
				_ = server(h).Serve(l)
				a.setBound(at, false)
			}()
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(5 * time.Second):
		}
	}
}

func (a *App) setBound(at string, on bool) { a.mu.Lock(); defer a.mu.Unlock(); a.bound[at] = on }

func server(h http.Handler) *http.Server {
	return &http.Server{Handler: h, ReadHeaderTimeout: 15 * time.Second, IdleTimeout: 2 * time.Minute}
}

// link is what the phone opens to pair: the address and the key.
func (a *App) link() string {
	ips := tailscaleAddresses()
	if len(ips) == 0 {
		return ""
	}
	at := ips[0]
	for _, ip := range ips {
		if ip.Is4() {
			at = ip
		}
	}
	name, _ := os.Hostname()
	s := a.settings()
	q := url.Values{"at": {netip.AddrPortFrom(at, uint16(s.Port)).String()}, "key": {s.Key}, "name": {name}}
	return "flashmoe://pc?" + q.Encode()
}

func (a *App) stop() { a.quitOnce.Do(func() { close(a.quit) }) }

func main() {
	base, err := os.UserConfigDir()
	if err != nil {
		base = "."
	}
	dir := filepath.Join(base, "FlashMoE-PC")
	if d := os.Getenv("FLASHMOE_PC_DIR"); d != "" {
		dir = d
	}
	if len(os.Args) > 1 && os.Args[1] == "phone" { // Claude Code started this one, to ask the phone things
		os.Exit(phoneServer(dir, os.Stdin, os.Stdout))
	}
	a, err := newApp(dir)
	if err != nil {
		log.Fatal(err)
	}
	if f, err := os.OpenFile(filepath.Join(dir, "log.txt"), os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600); err == nil {
		log.SetOutput(io.MultiWriter(f, os.Stderr))
	}
	page := fmt.Sprintf("http://127.0.0.1:%d/", a.settings().Port)
	l, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", a.settings().Port))
	if err != nil {
		openPage(page) // it's running already
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	h := a.handler()
	go a.listen(ctx, h)
	go a.brain.keep(ctx)
	go a.since.keep(ctx)
	go func() { // what else runs here is known before the phone asks
		for ctx.Err() == nil {
			a.brain.others(ctx)
			a.comfy.state(ctx)
			time.Sleep(15 * time.Second)
		}
	}()
	go func() {
		if err := server(h).Serve(l); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Print(err)
		}
	}()
	stayAwake(a.settings().Awake)
	a.screen.resume()
	if len(os.Args) < 2 || os.Args[1] != "--quiet" {
		openPage(page)
	}
	log.Print("running ", version)
	<-a.quit
	a.screen.close()
	a.brain.shutdown()
}
