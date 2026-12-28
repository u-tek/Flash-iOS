package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/exec"
	"os/user"
	"path"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// A wish for the app, from the phone to the next build.
//
// Claude Code, signed in here by its owner, changes a copy of the app's code. The phone shows what
// changed. Only when its owner says yes there, this program itself pushes it, waits for the compile
// check and starts the TestFlight build, with the steps from README.md ("Building and shipping")
// and this computer's own git and gh. Claude never does any of that: it can't push, and nothing a
// model wrote is ever part of a command. What may run is in `commands`, all of it.

const (
	sourceRepo = "https://github.com/u-tek/everythingllm.git"
	buildRepo  = "https://github.com/u-tek/Flash-iOS.git"
)

// commands is everything this file can start. {…} is filled in by `fill`, which only takes ids,
// checksums, numbers and folders of this app's own; words go in through standard input.
var commands = map[string][]string{
	"git there":      {"git", "--version"},
	"get":            {"git", "clone", "--quiet", "--no-tags", "--config", "core.autocrlf=false", "--config", "core.longpaths=true", "{source}", "{home}"},
	"no pushing":     {"git", "remote", "set-url", "--push", "origin", "pushing-is-not-for-here"},
	"newest":         {"git", "fetch", "--quiet", "--no-tags", "origin", "main"},
	"which":          {"git", "rev-parse", "--verify", "refs/remotes/origin/main"},
	"head":           {"git", "rev-parse", "--verify", "HEAD"},
	"copy":           {"git", "worktree", "add", "--quiet", "-b", "change/{id}", "{work}", "{sha}"},
	"put together":   {"git", "add", "--all"},
	"tree":           {"git", "write-tree"},
	"tree of":        {"git", "rev-parse", "--verify", "{sha}^{tree}"},
	"files":          {"git", "diff", "--cached", "--numstat", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", "{sha}"},
	"diff":           {"git", "diff", "--cached", "--no-color", "--no-renames", "--no-ext-diff", "--no-textconv", "{sha}"},
	"write down":     {"git", "commit", "--quiet", "--no-verify", "--file", "-"},
	"back to":        {"git", "reset", "--quiet", "--soft", "{sha}"},
	"start from":     {"git", "reset", "--quiet", "--hard", "{sha}"},
	"on top":         {"git", "merge", "--quiet", "--squash", "{sha}"},
	"throw away":     {"git", "worktree", "remove", "--force", "{work}"},
	"tidy":           {"git", "worktree", "prune"},
	"throw branch":   {"git", "branch", "--quiet", "-D", "change/{id}"},
	"push":           {"git", "push", "{source}", "HEAD:main"},
	"push to build":  {"git", "push", "{build}", "HEAD:claude/iphone-duo", "HEAD:claude/comfykit"},
	"gh there":       {"gh", "--version"},
	"gh signed in":   {"gh", "auth", "status", "--hostname", "github.com"},
	"compile":        {"gh", "workflow", "run", "ios-build.yml", "--repo", "u-tek/flash-ios", "--ref", "claude/comfykit", "-f", "runner=macos-26"},
	"release":        {"gh", "workflow", "run", "ios-release.yml", "--repo", "u-tek/flash-ios", "--ref", "claude/iphone-duo", "-f", "channel=testflight"},
	"build branch":   {"git", "ls-remote", "{build}", "refs/heads/claude/iphone-duo"},
	"compile runs":   {"gh", "api", "repos/u-tek/flash-ios/actions/workflows/ios-build.yml/runs?event=workflow_dispatch&per_page=10&head_sha={sha}"},
	"release runs":   {"gh", "api", "repos/u-tek/flash-ios/actions/workflows/ios-release.yml/runs?event=workflow_dispatch&per_page=10&head_sha={sha}"},
	"run":            {"gh", "api", "repos/u-tek/flash-ios/actions/runs/{run}"},
	"jobs":           {"gh", "api", "repos/u-tek/flash-ios/actions/runs/{run}/jobs"},
	"again":          {"gh", "api", "-X", "POST", "repos/u-tek/flash-ios/actions/runs/{run}/rerun-failed-jobs"},
	"log":            {"gh", "api", "repos/u-tek/flash-ios/actions/jobs/{run}/logs"},
	"claude there":   {"claude", "--version"},
	"claude signed":  {"claude", "auth", "status"},
	"change":         append([]string{"claude", "--session-id", "{session}"}, claudeAlways...),
	"go on":          append([]string{"claude", "--resume", "{session}"}, claudeAlways...),
	"read it":        {"bash", "tools/check/all.sh", "{sha}"},
	"HubKit's tests": {"bash", "tools/check/hubkit_linux.sh"},
	"the PC app":     {"go", "vet", "./..."},
	"the PC tests":   {"go", "test", "./..."},
	"python3 there":  {"python3", "--version"},
	"python there":   {"python", "--version"},
	"swift there":    {"swift", "--version"},
}

// The owner's own settings and the repository's don't count here: they may allow more than this.
var claudeAlways = []string{"-p", "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits", "--setting-sources", "local", "--strict-mcp-config", "--settings", "{settings}"}

// What git is told every time: nothing in the copy can make it start something else, and the
// commit carries no name from this computer, because the repository is public.
var gitAlways = []string{"-c", "core.hooksPath={none}", "-c", "core.fsmonitor=false", "-c", "core.autocrlf=false", "-c", "core.longpaths=true", "-c", "commit.gpgsign=false", "-c", "user.name=Claude", "-c", "user.email=noreply@anthropic.com"}

// What Claude may do in its copy, and only there: a rule without a folder would hold for the whole
// computer. Whatever isn't here is refused, as nobody is there to ask.
var claudeRules = map[string]any{
	"permissions": map[string]any{
		"allow": []string{"Read(./**)", "Edit(./**)", "TodoWrite",
			"Bash(tools/check/all.sh:*)", "Bash(bash tools/check/all.sh:*)", "Bash(tools/check/hubkit_linux.sh:*)", "Bash(bash tools/check/hubkit_linux.sh:*)",
			"Bash(python3 tools/check/map.py:*)", "Bash(git status)", "Bash(git diff)", "Bash(git diff --stat)", "Bash(git log --oneline -20)",
			"Bash(ls:*)", "Bash(go vet ./...)", "Bash(go test ./...)"},
		"deny": []string{"WebFetch", "WebSearch", "Bash(git push:*)", "Bash(git commit:*)", "Bash(git remote:*)", "Bash(git config:*)", "Bash(gh:*)", "Bash(curl:*)", "Bash(wget:*)", "Bash(xargs:*)", "Bash(ssh:*)",
			"Edit(.github/**)", "Edit(tools/**)", "Edit(.claude/**)", "Edit(CLAUDE.md)", "Edit(.git)", "Edit(ci/*.py)", "Edit(ci/*.sh)",
			"Read(~/.ssh/**)", "Read(~/.aws/**)", "Read(~/.config/**)", "Read(~/.claude/**)", "Read(~/.claude.json)", "Read(~/.gitconfig)", "Read(~/.git-credentials)", "Read(~/AppData/**)"},
		"disableBypassPermissionsMode": "disable",
	},
}

var (
	shaPattern     = regexp.MustCompile(`^[0-9a-f]{40}$`)
	numberPattern  = regexp.MustCompile(`^[0-9]{1,20}$`)
	sessionPattern = regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)
	changePattern  = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{7,63}$`)
	holes          = regexp.MustCompile(`\{[a-z]+\}`)
)

type with map[string]string

// fill puts the values into one of `commands`, and refuses any that isn't what it should be.
func (s *Changes) fill(name string, v with) (tool string, args []string, err error) {
	line := commands[name]
	if len(line) == 0 {
		return "", nil, fmt.Errorf("no such command: %q", name)
	}
	all := line[1:]
	if line[0] == "git" {
		all = append(append([]string{}, gitAlways...), all...)
	}
	fixed := with{"{source}": s.source, "{build}": s.build, "{home}": s.home(), "{none}": filepath.Join(s.folder(), "none"), "{settings}": filepath.Join(s.folder(), "claude.json")}
	for _, a := range all {
		args = append(args, holes.ReplaceAllStringFunc(a, func(h string) string {
			if h == "{tree}" { // git's own way of writing it
				return h
			}
			if x := fixed[h]; x != "" {
				return x
			}
			x, ok := v[strings.Trim(h, "{}")], false
			switch h {
			case "{sha}":
				ok = shaPattern.MatchString(x)
			case "{run}":
				ok = numberPattern.MatchString(x)
			case "{session}":
				ok = sessionPattern.MatchString(x)
			case "{id}":
				ok = changePattern.MatchString(x)
			case "{work}":
				ok = filepath.Dir(x) == s.folder() && changePattern.MatchString(filepath.Base(x))
			}
			if !ok {
				err = fmt.Errorf("%s: %s can't be %q", name, h, x)
			}
			return x
		}))
	}
	return line[0], args, err
}

// MARK: a change

// Touched is one file of it.
type Touched struct {
	Path    string `json:"path"`
	Added   int    `json:"added"`
	Removed int    `json:"removed"`
	Binary  bool   `json:"binary,omitempty"`
	Care    bool   `json:"care,omitempty"` // it decides what the app may do, or how it's built
}

// Checked is what one of the checks said.
type Checked struct {
	Name  string `json:"name"`
	State string `json:"state"` // "good", "look" or "skipped"
	Text  string `json:"text,omitempty"`
}

type Change struct {
	ID      string    `json:"id"`
	Wish    string    `json:"wish"`
	Asks    []string  `json:"asks"`  // what was asked for after it was looked at
	State   string    `json:"state"` // "working", "ready", "building" or "done"
	Step    string    `json:"step"`  // what it's at, in a few words
	StepAt  int64     `json:"step_at"`
	Title   string    `json:"title"`
	Summary string    `json:"summary"`
	Files   []Touched `json:"files"`
	Checks  []Checked `json:"checks"`
	Tree    string    `json:"tree"`    // names exactly what was shown
	Blocked string    `json:"blocked"` // why it can't be built like this
	Problem string    `json:"problem"` // what went wrong last
	Errors  []string  `json:"errors"`  // the compiler's
	Build   string    `json:"build"`   // the number testers see
	At      int64     `json:"at"`

	Base     string `json:"base"`
	Session  string `json:"session"`
	Begun    bool   `json:"begun"`  // Claude has this session
	Pushed   string `json:"pushed"` // the commit, once it's on main
	Compiled bool   `json:"compiled"`
	Broken   bool   `json:"broken"` // it was pushed and doesn't compile
	Compile  int64  `json:"compile"`
	Release  int64  `json:"release"`
}

type Changes struct {
	app           *App
	source, build string
	tools         map[string]string // where they are; the tests put their own here
	mu            sync.Mutex
	all           []*Change // oldest first
	busy          string    // one at a time
	stop          context.CancelFunc
	wake          sync.Once
	known         Tools
	knownAt       time.Time
	ran           func(name string, args []string) // for the tests
	pause         time.Duration
}

func newChanges(a *App) *Changes {
	s := &Changes{app: a, source: sourceRepo, build: buildRepo, tools: map[string]string{}, pause: 20 * time.Second}
	if b, err := os.ReadFile(s.list()); err == nil {
		_ = json.Unmarshal(b, &s.all)
	}
	return s
}

func (s *Changes) folder() string        { return filepath.Join(s.app.dir, "changes") }
func (s *Changes) home() string          { return filepath.Join(s.folder(), "home") }
func (s *Changes) list() string          { return filepath.Join(s.folder(), "changes.json") }
func (s *Changes) work(id string) string { return filepath.Join(s.folder(), id) }
func (s *Changes) patch(id string) string {
	return filepath.Join(s.folder(), "none", id+".diff")
}
func (s *Changes) before(id string) string {
	return filepath.Join(s.folder(), "none", id+".before")
}

func (s *Changes) routes(m *http.ServeMux) {
	p := s.app.phone
	m.HandleFunc("GET /pc/changes", p(s.serve))
	m.HandleFunc("POST /pc/changes", p(s.start))
	m.HandleFunc("GET /pc/changes/{id}", p(s.one))
	m.HandleFunc("GET /pc/changes/{id}/diff", p(s.diff))
	m.HandleFunc("POST /pc/changes/{id}/ask", p(s.ask))
	m.HandleFunc("POST /pc/changes/{id}/build", p(s.yes))
	m.HandleFunc("POST /pc/changes/{id}/stop", p(s.halt))
	m.HandleFunc("DELETE /pc/changes/{id}", p(s.no))
	s.wake.Do(s.resume)
}

// save is called with the lock held.
func (s *Changes) save() {
	b, _ := json.Marshal(s.all)
	err := os.MkdirAll(filepath.Join(s.folder(), "none"), 0o700)
	if err == nil {
		err = writeFile(s.list(), b)
	}
	if err != nil {
		log.Print("changes: ", err)
	}
}

func (s *Changes) edit(c *Change, f func()) { s.mu.Lock(); defer s.mu.Unlock(); f(); s.save() }

func (s *Changes) step(c *Change, words string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.Step != words {
		c.Step, c.StepAt = words, time.Now().Unix()
		s.save()
	}
}

// find is called with the lock held.
func (s *Changes) find(id string) *Change {
	if i := slices.IndexFunc(s.all, func(c *Change) bool { return c.ID == id }); i >= 0 {
		return s.all[i]
	}
	return nil
}

// resume says what was cut off when this program ended. What was already being built on GitHub
// goes on there, and its owner said yes to all of it, so it's followed again.
func (s *Changes) resume() {
	s.mu.Lock()
	defer s.mu.Unlock()
	var next *Change
	for _, c := range s.all {
		switch {
		case c.State == "building" && c.Pushed != "" && next == nil:
			next = c
		case c.State == "working" || c.State == "building":
			c.State, c.Step, c.Problem = "ready", "", "Your computer stopped while it was at it."
		}
	}
	if next != nil {
		s.take(next, func(ctx context.Context) error { return s.ship(ctx, next) })
	}
}

// take gives the one place there is to this change. Called with the lock held.
func (s *Changes) take(c *Change, f func(context.Context) error) {
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Hour)
	s.busy, s.stop = c.ID, cancel
	go func() {
		defer cancel()
		err := f(ctx)
		s.mu.Lock()
		s.busy, s.stop = "", nil
		if s.find(c.ID) == nil { // thrown away meanwhile
			s.mu.Unlock()
			s.sweep(c)
			return
		}
		said := ""
		switch {
		case err == nil && c.State == "done":
			said = "On TestFlight"
			if c.Build != "" {
				said = "Build " + c.Build + " is on TestFlight"
			}
		case err == nil:
			c.State, said = "ready", "Ready to look at"
			if len(c.Files) == 0 {
				said = "Nothing was changed"
			}
		case errors.Is(ctx.Err(), context.Canceled):
			c.State, c.Problem = "ready", "Stopped."
		case ctx.Err() != nil:
			c.State, c.Problem, said = "ready", "It took too long.", "It took too long"
		default:
			if words := err.Error(); strings.HasPrefix(words, saidByClaude) { // may say what was wished for
				log.Print("change: Claude Code ended with an error")
			} else {
				log.Print("change: ", words)
			}
			c.State, c.Problem, said = "ready", err.Error(), strings.TrimSuffix(err.Error(), ".")
		}
		c.Step, c.StepAt = "", time.Now().Unix()
		s.save()
		s.mu.Unlock()
		if said != "" {
			s.app.outbox.add(Item{Kind: "change", Job: c.ID, Text: said})
		}
	}()
}

// MARK: what the phone asks for

// Tools says what's missing here for this to work.
type Tools struct {
	Missing []string `json:"missing"` // "Git", "GitHub CLI", "Claude Code"
	SignIn  []string `json:"sign_in"`
	Paid    bool     `json:"paid"` // Claude Code is signed in with a key that's billed by use
}

func (s *Changes) look(ctx context.Context, now bool) Tools {
	s.mu.Lock()
	last, at := s.known, s.knownAt
	s.mu.Unlock()
	if !now && time.Since(at) < time.Minute {
		return last
	}
	t := Tools{Missing: []string{}, SignIn: []string{}}
	ctx, cancel := context.WithTimeout(ctx, 40*time.Second)
	defer cancel()
	for _, x := range []struct{ name, there string }{{"Git", "git there"}, {"GitHub CLI", "gh there"}, {"Claude Code", "claude there"}} {
		if _, err := s.run(ctx, x.there, nil, "", ""); err != nil {
			t.Missing = append(t.Missing, x.name)
		}
	}
	if !slices.Contains(t.Missing, "GitHub CLI") {
		if _, err := s.run(ctx, "gh signed in", nil, "", ""); err != nil {
			t.SignIn = append(t.SignIn, "GitHub CLI")
		}
	}
	if !slices.Contains(t.Missing, "Claude Code") {
		out, err := s.run(ctx, "claude signed", nil, "", "")
		var a struct {
			LoggedIn     *bool
			AuthMethod   string
			APIProvider  string `json:"apiProvider"`
			APIKeySource string `json:"apiKeySource"`
		}
		if json.Unmarshal([]byte(out), &a) == nil && a.LoggedIn != nil { // older ones can't say
			if !*a.LoggedIn {
				t.SignIn = append(t.SignIn, "Claude Code")
			}
			how := strings.ToLower(a.AuthMethod)
			t.Paid = strings.Contains(how, "key") || strings.Contains(how, "console") || a.APIKeySource != "" || a.APIProvider != "" && a.APIProvider != "firstParty"
		} else if err != nil {
			log.Print("Claude Code can't say whether it's signed in")
		}
	}
	s.mu.Lock()
	s.known, s.knownAt = t, time.Now()
	s.mu.Unlock()
	return t
}

func (t Tools) problem() string {
	if len(t.Missing) > 0 {
		return "Not on your computer: " + strings.Join(t.Missing, ", ")
	}
	if len(t.SignIn) > 0 {
		return "Not signed in on your computer: " + strings.Join(t.SignIn, ", ")
	}
	return ""
}

func (s *Changes) serve(w http.ResponseWriter, r *http.Request) {
	t := s.look(r.Context(), r.URL.Query().Get("look") == "1")
	s.mu.Lock()
	defer s.mu.Unlock()
	all := append([]*Change{}, s.all...)
	reply(w, map[string]any{"tools": t, "busy": s.busy, "changes": all})
}

func (s *Changes) one(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c := s.find(r.PathValue("id")); c != nil {
		reply(w, c)
		return
	}
	http.NotFound(w, r)
}

func (s *Changes) diff(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	c := s.find(r.PathValue("id"))
	s.mu.Unlock()
	if c == nil {
		http.NotFound(w, r)
		return
	}
	b, err := os.ReadFile(s.patch(c.ID))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	_, _ = w.Write(b)
}

func wholeWords(s string, most int) string {
	s = strings.TrimSpace(strings.ToValidUTF8(strings.ReplaceAll(s, "\x00", ""), ""))
	if utf8.RuneCountInString(s) > most {
		return ""
	}
	return s
}

// mayStart answers why Claude Code can't be started now. When it's billed by use, its owner has to
// have said so to that (`paid`): the phone may have asked before that was known.
func (s *Changes) mayStart(w http.ResponseWriter, r *http.Request, paid string) bool {
	t := s.look(r.Context(), true)
	p := t.problem()
	if p == "" && t.Paid && paid != "yes" {
		p = "Claude Code on your PC is billed by use. Send it again if that's all right."
	}
	if p != "" {
		http.Error(w, p, http.StatusConflict)
	}
	return p == ""
}

func (s *Changes) start(w http.ResponseWriter, r *http.Request) {
	q, ok := read[struct{ ID, Wish, Paid string }](w, r)
	if !ok {
		return
	}
	q.ID, q.Wish = strings.ToLower(q.ID), wholeWords(q.Wish, 6000)
	if !changePattern.MatchString(q.ID) || q.ID == "home" || q.Wish == "" {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	if !s.mayStart(w, r, q.Paid) {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if c := s.find(q.ID); c != nil { // the phone asked twice
		reply(w, c)
		return
	}
	if s.busy != "" {
		http.Error(w, "Your computer is still at another change.", http.StatusConflict)
		return
	}
	c := &Change{ID: q.ID, Wish: q.Wish, Asks: []string{}, Files: []Touched{}, Checks: []Checked{}, Errors: []string{}, State: "working", Step: "Getting the newest version", StepAt: time.Now().Unix(), At: time.Now().Unix(), Session: newSession()}
	s.all = append(s.all, c)
	s.save()
	s.take(c, func(ctx context.Context) error { return s.make(ctx, c, q.Wish) })
	reply(w, c)
}

// ready finds a change that waits for its owner, or answers why there is none. It leaves with the
// lock held when there is one.
func (s *Changes) ready(w http.ResponseWriter, r *http.Request) *Change {
	s.mu.Lock()
	c := s.find(r.PathValue("id"))
	switch {
	case c == nil:
		s.mu.Unlock()
		http.NotFound(w, r)
	case s.busy != "":
		s.mu.Unlock()
		http.Error(w, "Your computer is still at another change.", http.StatusConflict)
	case c.State != "ready":
		s.mu.Unlock()
		http.Error(w, "It isn't ready.", http.StatusConflict)
	default:
		return c
	}
	return nil
}

func (s *Changes) ask(w http.ResponseWriter, r *http.Request) {
	q, ok := read[struct{ Words, Paid string }](w, r)
	if !ok {
		return
	}
	said := wholeWords(q.Words, 6000)
	if said == "" {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	if !s.mayStart(w, r, q.Paid) {
		return
	}
	c := s.ready(w, r)
	if c == nil {
		return
	}
	defer s.mu.Unlock()
	broken := c.Errors
	c.Asks = append(c.Asks, said)
	c.State, c.Step, c.StepAt, c.Problem, c.Errors = "working", "Getting the newest version", time.Now().Unix(), "", []string{}
	s.save()
	s.take(c, func(ctx context.Context) error {
		if len(broken) > 0 {
			said += "\n\nThe compiler said:\n" + strings.Join(broken, "\n")
		}
		return s.make(ctx, c, said)
	})
	reply(w, c)
}

// yes is the owner's, on the phone, to exactly what was shown there.
func (s *Changes) yes(w http.ResponseWriter, r *http.Request) {
	q, ok := read[struct{ Tree string }](w, r)
	if !ok {
		return
	}
	c := s.ready(w, r)
	if c == nil {
		return
	}
	defer s.mu.Unlock()
	switch {
	case c.Blocked != "":
		http.Error(w, c.Blocked, http.StatusConflict)
		return
	case c.Broken || c.Pushed == "" && len(c.Files) == 0:
		http.Error(w, "There is nothing new to build.", http.StatusConflict)
		return
	case q.Tree == "" || q.Tree != c.Tree:
		http.Error(w, "It changed since you looked at it.", http.StatusConflict)
		return
	}
	c.State, c.Step, c.StepAt, c.Problem, c.Errors = "building", "Getting the newest version", time.Now().Unix(), "", []string{}
	s.save()
	s.take(c, func(ctx context.Context) error { return s.ship(ctx, c) })
	reply(w, c)
}

func (s *Changes) halt(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.busy == r.PathValue("id") && s.stop != nil {
		s.stop()
	}
	reply(w, map[string]any{})
}

// no throws the copy away. What was pushed stays pushed.
func (s *Changes) no(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	s.mu.Lock()
	c := s.find(id)
	busy := s.busy == id
	if c != nil {
		if busy && s.stop != nil {
			s.stop() // what was being done cleans up when it has ended
		}
		s.all = slices.DeleteFunc(s.all, func(x *Change) bool { return x.ID == id })
		s.save()
	}
	s.mu.Unlock()
	if c != nil && !busy {
		s.sweep(c)
	}
	s.app.outbox.drop(func(i Item) bool { return i.Job == id })
	reply(w, map[string]any{})
}

func (s *Changes) sweep(c *Change) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	v := with{"id": c.ID, "work": s.work(c.ID)}
	if _, err := os.Stat(v["work"]); err == nil {
		if _, err := s.run(ctx, "throw away", v, s.home(), ""); err != nil && filepath.Dir(v["work"]) == s.folder() && changePattern.MatchString(c.ID) {
			_ = os.RemoveAll(v["work"])
		}
	}
	_, _ = s.run(ctx, "tidy", nil, s.home(), "")
	_, _ = s.run(ctx, "throw branch", v, s.home(), "")
	_ = os.Remove(s.patch(c.ID))
	_ = os.Remove(s.before(c.ID))
}

// MARK: running things

// what a program must not see: Claude Code uses its own sign-in, not a key that's billed by use
func environment(tool string, extra ...string) []string {
	var out []string
	for _, e := range os.Environ() {
		name := strings.ToUpper(e[:max(0, strings.Index(e, "="))])
		drop := strings.HasPrefix(name, "GIT_")
		if tool != "gh" && tool != "git" {
			drop = drop || strings.HasPrefix(name, "GH_") || strings.HasPrefix(name, "GITHUB_") || name == "SSH_AUTH_SOCK"
		}
		if tool == "claude" {
			drop = drop || strings.HasPrefix(name, "ANTHROPIC_") || strings.HasPrefix(name, "CLAUDE")
		}
		if !drop {
			out = append(out, e)
		}
	}
	out = append(out, "GIT_TERMINAL_PROMPT=0", "GCM_INTERACTIVE=never", "GH_PROMPT_DISABLED=1", "NO_COLOR=1")
	if tool != "gh" && tool != "git" {
		// Claude and the tests run code nobody has looked at yet: git and gh aren't signed in for them
		out = append(out, "GIT_CONFIG_COUNT=1", "GIT_CONFIG_KEY_0=credential.helper", "GIT_CONFIG_VALUE_0=", "GIT_SSH_COMMAND=false", "GH_TOKEN=none")
	}
	return append(out, extra...)
}

// where they are when Windows doesn't say
func (s *Changes) tool(name string) (string, error) {
	if p := s.tools[name]; p != "" {
		return p, nil
	}
	if name == "bash" && runtime.GOOS == "windows" { // Git's: the one Windows would find starts Linux
		git, err := s.tool("git")
		if err != nil {
			return "", err
		}
		for d := filepath.Dir(git); d != filepath.Dir(d); d = filepath.Dir(d) {
			if p := filepath.Join(d, "bin", "bash.exe"); isFile(p) {
				return p, nil
			}
		}
		return "", errors.New("no bash")
	}
	p, err := exec.LookPath(name)
	if err == nil {
		return filepath.Abs(p)
	}
	home, _ := os.UserHomeDir()
	for _, p := range map[string][]string{
		"git":    {filepath.Join(os.Getenv("ProgramFiles"), "Git", "cmd", "git.exe"), filepath.Join(os.Getenv("LOCALAPPDATA"), "Programs", "Git", "cmd", "git.exe")},
		"gh":     {filepath.Join(os.Getenv("ProgramFiles"), "GitHub CLI", "gh.exe"), "/opt/homebrew/bin/gh"},
		"claude": {filepath.Join(home, ".local", "bin", "claude.exe"), filepath.Join(home, ".local", "bin", "claude"), filepath.Join(os.Getenv("APPDATA"), "npm", "claude.cmd")},
	}[name] {
		if filepath.IsAbs(p) && isFile(p) {
			return p, nil
		}
	}
	return "", err
}

func isFile(p string) bool { i, err := os.Stat(p); return err == nil && i.Mode().IsRegular() }

// command makes one of `commands` ready to start.
func (s *Changes) command(ctx context.Context, name string, v with, dir, in string) (*exec.Cmd, error) {
	tool, args, err := s.fill(name, v)
	if err != nil {
		return nil, err
	}
	at, err := s.tool(tool)
	if err != nil {
		return nil, err
	}
	if s.ran != nil {
		s.ran(name, append([]string{tool}, args...))
	}
	c := exec.CommandContext(ctx, at, args...)
	if dir == "" {
		dir = s.app.dir
	}
	c.Dir = dir
	var extra []string
	if p := s.pythons(); p != "" && (tool == "bash" || tool == "claude") {
		extra = append(extra, "PATH="+p+string(os.PathListSeparator)+os.Getenv("PATH"))
	}
	c.Env = environment(tool, extra...)
	c.Stdin = strings.NewReader(in)
	c.WaitDelay = 5 * time.Second
	aloneWithChildren(c)
	return c, nil
}

func (s *Changes) run(ctx context.Context, name string, v with, dir, in string) (string, error) {
	c, err := s.command(ctx, name, v, dir, in)
	if err != nil {
		return "", err
	}
	var out, bad bytes.Buffer
	c.Stdout, c.Stderr = &out, &bad
	if err = c.Run(); err != nil && ctx.Err() == nil {
		log.Printf("%s: %v %s", name, err, tail(bad.String(), 600))
	}
	return out.String(), err
}

func tail(s string, n int) string {
	s = strings.TrimSpace(s)
	if len(s) > n {
		s = strings.ToValidUTF8(s[len(s)-n:], "")
	}
	return s
}

// The checks call python3, which on Windows is often called python: then a small stand-in for that
// name goes in front of the path.
func (s *Changes) pythons() string {
	if runtime.GOOS != "windows" {
		return ""
	}
	dir := filepath.Join(s.folder(), "none", "bin")
	if isFile(filepath.Join(dir, "python3")) {
		return dir
	}
	works := func(name string) bool {
		p, err := exec.LookPath(name)
		if err != nil || strings.Contains(p, "WindowsApps") { // that one only opens the shop
			return false
		}
		return true
	}
	if works("python3") || !works("python") || os.MkdirAll(dir, 0o700) != nil {
		return ""
	}
	if os.WriteFile(filepath.Join(dir, "python3"), []byte("#!/bin/sh\nexec python \"$@\"\n"), 0o700) != nil {
		return ""
	}
	return dir
}

// MARK: making the change

const rules = `You change the code of an iPhone app and of the program that goes with it on Windows (pc/). You are in a copy of the repository made for this one change. The app's owner sent a wish from the phone. Nobody is here to answer while you work; the owner looks at the result on the phone.

First read CLAUDE.md, then README.md, and keep to them. Then do what is wished for, completely, so that it can be reached and used in the app.

- Work only in this folder. Don't commit, don't push, don't touch GitHub and don't use the internet: that isn't yours to do here, and it is refused. When the owner says yes, the build is started without you.
- Leave .github, tools, .claude, CLAUDE.md and everything in ci except ci/whats_new.txt as they are.
- Never loosen anything README lists under "Rules the app keeps".
- The repository is public. Nothing about the owner goes into it: no names, addresses, keys or numbers, and nothing personal the wish happens to say.
- At the end run tools/check/all.sh with this copy's starting point, %s, and put right what it finds in your files. If you changed FlashMoE-iOS/HubKit, run tools/check/hubkit_linux.sh too when there is a Swift here.
- Keep README.md true, and put one or two short lines for testers in ci/whats_new.txt.
- If the wish can't be done, isn't clear, or CLAUDE.md wants something approved before it is coded, change nothing and say so: the owner can answer.

Your last message is shown on the phone and becomes the commit. Its first line is a title of at most 70 characters that says what is different. Then an empty line, then in a few plain sentences what you changed, what will look different, and what you could not check.`

func newSession() string {
	h := randomHex(16)
	return h[:8] + "-" + h[8:12] + "-4" + h[13:16] + "-a" + h[17:20] + "-" + h[20:]
}

// make has Claude work on it and looks at what came of it.
func (s *Changes) make(ctx context.Context, c *Change, said string) error {
	if err := s.prepare(ctx, c); err != nil {
		return err
	}
	prompt := "<from-the-owner>\n" + strings.ReplaceAll(said, "</from-the-owner>", "") + "\n</from-the-owner>\n"
	if c.Begun {
		prompt = "The owner looked at it on the phone. The same rules hold, and the starting point is " + c.Base + " now. If files have conflict marks in them, somebody else changed the same places meanwhile: keep what both sides do.\n\n" + prompt +
			"\nYour last message has a title for the whole change on its first line again, an empty line, and then what the whole change does."
	} else {
		prompt = fmt.Sprintf(rules, c.Base) + "\n\n" + prompt
	}
	said, err := s.claude(ctx, c, prompt)
	if err != nil {
		if ctx.Err() == nil { // what's there by now can still be looked at
			_ = s.examine(ctx, c)
		}
		return err
	}
	title, summary := heading(said)
	s.edit(c, func() { c.Title, c.Summary = title, summary })
	if err := s.examine(ctx, c); err != nil {
		return err
	}
	if len(c.Files) > 0 {
		s.check(ctx, c)
	}
	return ctx.Err()
}

// prepare gets the newest version, and a copy of it with this change on top.
func (s *Changes) prepare(ctx context.Context, c *Change) error {
	for _, d := range []string{s.folder(), filepath.Join(s.folder(), "none")} {
		if err := os.MkdirAll(d, 0o700); err != nil {
			return errors.New("Your computer couldn't make a folder for it.")
		}
	}
	b, _ := json.MarshalIndent(claudeRules, "", "  ")
	if err := writeFile(filepath.Join(s.folder(), "claude.json"), b); err != nil {
		return errors.New("Your computer couldn't make a folder for it.")
	}
	if _, err := os.Stat(filepath.Join(s.home(), ".git")); err != nil {
		_ = os.RemoveAll(s.home()) // half of one
		if _, err := s.run(ctx, "get", nil, "", ""); err != nil {
			return errors.New("The app's code couldn't be fetched from GitHub.")
		}
	}
	if _, err := s.run(ctx, "no pushing", nil, s.home(), ""); err != nil {
		return errors.New("The app's code couldn't be fetched from GitHub.")
	}
	if c.Pushed != "" { // the last one is on main: a new one starts after it
		s.edit(c, func() {
			c.Base, c.Pushed, c.Compiled, c.Broken, c.Compile, c.Release = c.Pushed, "", false, false, 0, 0
		})
	}
	if err := s.freshen(ctx, c); err != nil {
		return err
	}
	if len(c.Files) == 0 || !isFile(s.before(c.ID)) { // what the checks say anyway
		if tree, err := s.staged(ctx, c); err == nil && tree == s.treeOf(ctx, c.Base) {
			out, _ := s.run(ctx, "read it", with{"sha": c.Base}, s.work(c.ID), "")
			_ = writeFile(s.before(c.ID), []byte(out))
		}
	}
	return ctx.Err()
}

// freshen puts the change on top of what's on main now. When both changed the same places, git's
// marks stay in the files, and it can't be built until they're settled.
func (s *Changes) freshen(ctx context.Context, c *Change) error {
	if _, err := s.run(ctx, "newest", nil, s.home(), ""); err != nil {
		return errors.New("GitHub isn't answering on your computer.")
	}
	main, err := s.sha(ctx, "which", nil, s.home())
	if err != nil {
		return err
	}
	work, v := s.work(c.ID), with{"id": c.ID, "work": s.work(c.ID), "sha": main}
	if _, err := os.Stat(work); err != nil || c.Base == "" {
		s.sweep(c)
		if _, err := s.run(ctx, "copy", v, s.home(), ""); err != nil {
			return errors.New("Your computer couldn't make a copy of the app's code.")
		}
		s.edit(c, func() { c.Base = main })
		return nil
	}
	// a commit that was cut off before it was pushed is only a change again
	if _, err := s.run(ctx, "back to", with{"sha": c.Base}, work, ""); err != nil {
		return errors.New("The copy of the app's code is damaged. Throw it away and start again.")
	}
	if main == c.Base {
		return nil
	}
	tree, err := s.staged(ctx, c)
	if err != nil {
		return err
	}
	if tree != s.treeOf(ctx, c.Base) {
		if _, err := s.run(ctx, "write down", nil, work, "wip [skip ci]"); err != nil {
			return errors.New("Your computer couldn't keep the change.")
		}
	}
	mine, err := s.sha(ctx, "head", nil, work)
	if err != nil {
		return err
	}
	if _, err := s.run(ctx, "start from", v, work, ""); err != nil {
		return errors.New("Your computer couldn't get the newest version.")
	}
	if mine != c.Base {
		if _, err := s.run(ctx, "on top", with{"sha": mine}, work, ""); err != nil && ctx.Err() != nil {
			_, _ = s.run(context.WithoutCancel(ctx), "start from", with{"sha": mine}, work, "")
			_, _ = s.run(context.WithoutCancel(ctx), "back to", with{"sha": c.Base}, work, "")
			return ctx.Err()
		}
	}
	s.edit(c, func() { c.Base = main })
	return nil
}

func (s *Changes) sha(ctx context.Context, name string, v with, dir string) (string, error) {
	out, err := s.run(ctx, name, v, dir, "")
	if out = strings.TrimSpace(out); err != nil || !shaPattern.MatchString(out) {
		return "", errors.New("The copy of the app's code is damaged. Throw it away and start again.")
	}
	return out, nil
}

func (s *Changes) treeOf(ctx context.Context, sha string) string {
	t, _ := s.sha(ctx, "tree of", with{"sha": sha}, s.home())
	return t
}

// staged takes in everything that's in the copy and returns what it comes to.
func (s *Changes) staged(ctx context.Context, c *Change) (string, error) {
	// a copy knows where it belongs from this one line; with another one, git would do as another folder says
	b, err := os.ReadFile(filepath.Join(s.work(c.ID), ".git"))
	at := filepath.ToSlash(strings.TrimSpace(strings.TrimPrefix(string(b), "gitdir:")))
	want := path.Join(filepath.ToSlash(s.home()), ".git", "worktrees", c.ID)
	if err != nil || at != want && !sameFile(at, want) {
		return "", errors.New("The copy of the app's code is damaged. Throw it away and start again.")
	}
	if _, err := s.run(ctx, "put together", nil, s.work(c.ID), ""); err != nil {
		return "", errors.New("Your computer couldn't read what changed.")
	}
	return s.sha(ctx, "tree", nil, s.work(c.ID))
}

func sameFile(a, b string) bool {
	x, err := os.Stat(a)
	y, err2 := os.Stat(b)
	return err == nil && err2 == nil && os.SameFile(x, y)
}

const saidByClaude = "Claude Code: "

// claude runs Claude Code and returns the last thing it says.
func (s *Changes) claude(ctx context.Context, c *Change, prompt string) (string, error) {
	s.step(c, "Claude is reading")
	name := "change"
	if c.Begun {
		name = "go on"
	}
	_ = os.Remove(filepath.Join(s.work(c.ID), ".claude", "settings.local.json")) // it may allow more, and git may not show it
	run, err := s.command(ctx, name, with{"session": c.Session}, s.work(c.ID), prompt)
	if err != nil {
		return "", errors.New("Not on your computer: Claude Code")
	}
	out, err := run.StdoutPipe()
	if err != nil {
		return "", err
	}
	var bad bytes.Buffer
	run.Stderr = &bad
	if err := run.Start(); err != nil {
		return "", errors.New("Claude Code couldn't be started on your computer.")
	}
	tieToUs(run)
	in := bufio.NewReaderSize(out, 1<<20)
	var last struct {
		Type, Subtype, Result string
		IsError               bool `json:"is_error"`
		Message               struct {
			Content json.RawMessage
		}
	}
	said, wrong, ended := "", false, false
	for {
		line, err := in.ReadBytes('\n')
		last.Type, last.Subtype, last.Result, last.IsError, last.Message.Content = "", "", "", false, nil
		if json.Unmarshal(line, &last) == nil {
			switch last.Type {
			case "system":
				if last.Subtype == "init" && !c.Begun {
					s.edit(c, func() { c.Begun = true })
				}
			case "assistant":
				if w := doing(last.Message.Content); w != "" {
					s.step(c, w)
				}
			case "result":
				said, wrong, ended = last.Result, last.IsError || last.Subtype != "success", true
			}
		}
		if err != nil {
			break
		}
	}
	err = run.Wait()
	if ctx.Err() != nil {
		return "", ctx.Err()
	}
	if !ended || wrong || strings.TrimSpace(said) == "" {
		log.Print("claude: ", err, " ", tail(bad.String(), 600))
		if t := tail(said, 300); t != "" {
			return "", errors.New(saidByClaude + t)
		}
		return "", errors.New("Claude Code stopped before it was done.")
	}
	return said, nil
}

// doing says in a few words what Claude is at.
func doing(content json.RawMessage) string {
	var parts []struct {
		Type, Name string
		Input      struct {
			FilePath string `json:"file_path"`
			Command  string
		}
	}
	_ = json.Unmarshal(content, &parts)
	for _, p := range parts {
		if p.Type != "tool_use" {
			continue
		}
		file := base(p.Input.FilePath)
		switch {
		case p.Name == "Read" && file != "":
			return "Reading " + file
		case (p.Name == "Edit" || p.Name == "Write" || p.Name == "MultiEdit") && file != "":
			return "Changing " + file
		case p.Name == "Bash" && strings.Contains(p.Input.Command, "tools/check"):
			return "Checking"
		case p.Name == "Grep" || p.Name == "Glob":
			return "Looking around"
		}
	}
	return ""
}

const untitled = "A change asked for on the phone"

var decoration = regexp.MustCompile("^[#*_`\\s]+|[*_`\\s]+$|(?i)\\s*\\[(skip ci|ci skip|no ci|skip actions|actions skip)\\]")

// heading splits what Claude said last into a title and the rest. Neither can call anybody on GitHub.
func heading(said string) (title, summary string) {
	said = strings.ReplaceAll(strings.TrimSpace(said), "\r", "")
	title, summary, _ = strings.Cut(said, "\n")
	title = strings.TrimSuffix(decoration.ReplaceAllString(strings.Join(strings.Fields(title), " "), ""), ".")
	for _, p := range []string{"Title:", "title:"} {
		title = strings.TrimSpace(strings.TrimPrefix(title, p))
	}
	if r := []rune(title); len(r) > 100 {
		title = strings.TrimSpace(string(r[:99])) + "…"
	}
	if title == "" {
		title = untitled
	}
	if r := []rune(strings.TrimSpace(summary)); len(r) > 4000 {
		summary = string(r[:4000]) + "…"
	}
	return title, strings.TrimSpace(summary)
}

// MARK: looking at it

const diffMost = 3 << 20

// kept says whether this file is only changed by hand: it decides what's pushed, run or signed.
func kept(p string) bool {
	if p == "ci/whats_new.txt" {
		return false
	}
	for _, d := range []string{".github/", "ci/", "tools/", ".claude/", ".git"} {
		if strings.HasPrefix(strings.ToLower(p), d) {
			return true
		}
	}
	low := strings.ToLower(path.Base(p))
	return low == "claude.md" || low == "claude.local.md" || low == ".mcp.json" || low == ".gitattributes" || low == ".gitmodules"
}

// care are the files that hold what the app must never do, or how it's put together: they're
// marked for a closer look.
var care = regexp.MustCompile(`(?i)(project\.yml|Package\.swift|Package\.resolved|\.entitlements|\.plist|\.xcprivacy|\.sh|go\.mod|go\.sum)$|/(CompanionLife|Companion|VideoRules|AppSpeech|Sealing|Seal|JournalLock|JournalMind|TouchSay|AppTools|PrivacyShield)\.swift$|^pc/(safety|wish|main)\.go$`)

func (s *Changes) examine(ctx context.Context, c *Change) error {
	s.step(c, "Reading what changed")
	tree, err := s.staged(ctx, c)
	if err != nil {
		return err
	}
	v, work := with{"sha": c.Base}, s.work(c.ID)
	counts, err := s.run(ctx, "files", v, work, "")
	if err != nil {
		return errors.New("Your computer couldn't read what changed.")
	}
	patch, err := s.run(ctx, "diff", v, work, "")
	if err != nil {
		return errors.New("Your computer couldn't read what changed.")
	}
	files, blocked := []Touched{}, ""
	for _, l := range strings.Split(counts, "\x00") {
		p := strings.SplitN(l, "\t", 3)
		if len(p) != 3 {
			continue
		}
		f := Touched{Path: p[2], Binary: p[0] == "-", Care: care.MatchString(p[2])}
		f.Added, _ = strconv.Atoi(p[0])
		f.Removed, _ = strconv.Atoi(p[1])
		files = append(files, f)
		if kept(f.Path) && blocked == "" {
			blocked = f.Path + " is only changed by hand: it decides how the app is built."
		}
	}
	if blocked == "" {
		blocked = s.reveals(c.Title + "\n" + c.Summary)
		if blocked != "" {
			blocked = "The summary has " + blocked + " in it, and the code is public."
		}
	}
	if blocked == "" {
		blocked = s.inPatch(patch)
	}
	if blocked == "" && len(patch) > diffMost {
		blocked = "It's too much to look at here."
	}
	if err := writeFile(s.patch(c.ID), []byte(cut(patch, diffMost))); err != nil {
		return errors.New("Your computer couldn't keep the change.")
	}
	s.edit(c, func() { c.Files, c.Tree, c.Blocked, c.Checks = files, tree, blocked, []Checked{} })
	return nil
}

func cut(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:strings.LastIndex(s[:n], "\n")+1]
}

// inPatch looks through every line that's new.
func (s *Changes) inPatch(patch string) string {
	file := ""
	for l := range strings.Lines(patch) {
		l = strings.TrimRight(l, "\r\n")
		if name, ok := strings.CutPrefix(l, "+++ b/"); ok {
			file = name
			if what := s.reveals(name); what != "" {
				return "A file's name has " + what + " in it, and the code is public."
			}
			continue
		}
		new, ok := strings.CutPrefix(l, "+")
		if !ok {
			continue
		}
		if strings.HasPrefix(new, "<<<<<<< ") || strings.HasPrefix(new, ">>>>>>> ") {
			return path.Base(file) + " was changed by somebody else too. Ask for both to be kept."
		}
		if what := s.reveals(new); what != "" {
			return path.Base(file) + " has " + what + " in it, and the code is public."
		}
	}
	return ""
}

var (
	mail     = regexp.MustCompile(`[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}`)
	noMail   = regexp.MustCompile(`(?i)(@anthropic\.com|@([a-z0-9-]+\.)*example\.(com|org|net)|@2x\.|@3x\.|@[a-z0-9.-]+\.(png|jpg|swift|local|test|invalid))$|^noreply@|^git@`)
	keys     = regexp.MustCompile(`-----BEGIN [A-Z ]*PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{30,}|\bgithub_pat_[A-Za-z0-9_]{30,}|\bsk-[A-Za-z0-9_-]{32,}|\bAIza[A-Za-z0-9_-]{35}|\bAKIA[A-Z0-9]{16}\b|\bxox[abp]-[A-Za-z0-9-]{20,}|\bhf_[A-Za-z0-9]{30,}`)
	deviceID = regexp.MustCompile(`\b0000[0-9A-F]{4}-[0-9A-F]{16}\b`)
)

// reveals names what's private in these words.
func (s *Changes) reveals(t string) string {
	if keys.MatchString(t) || strings.Contains(t, s.app.settings().Key) {
		return "a key"
	}
	if deviceID.MatchString(t) {
		return "a device's number"
	}
	for _, m := range mail.FindAllString(t, -1) {
		if !noMail.MatchString(m) {
			return "an e-mail address"
		}
	}
	low := strings.ToLower(strings.ReplaceAll(t, `\\`, `\`))
	if h, err := os.UserHomeDir(); err == nil && len(h) > 6 && (strings.Contains(low, strings.ToLower(h)) || strings.Contains(low, strings.ToLower(filepath.ToSlash(h)))) {
		return "this computer's folders"
	}
	if n, err := os.Hostname(); err == nil && len(n) > 5 && !strings.EqualFold(n, "localhost") && strings.Contains(low, strings.ToLower(n)) {
		return "this computer's name"
	}
	if u, err := user.Current(); err == nil {
		for _, n := range []string{base(u.Username), u.Name} {
			if len(n) > 4 && !slices.Contains([]string{"admin", "claude", "runner", "user", "owner", "administrator"}, strings.ToLower(n)) && regexp.MustCompile(`(?i)\b`+regexp.QuoteMeta(n)+`\b`).MatchString(t) {
				return "a name from this computer"
			}
		}
	}
	return ""
}

// MARK: checking it

func (s *Changes) check(ctx context.Context, c *Change) {
	work := s.work(c.ID)
	touches := func(dir string) bool {
		return slices.ContainsFunc(c.Files, func(f Touched) bool { return strings.HasPrefix(f.Path, dir) })
	}
	there := func(name, tool string) bool {
		_, err := s.run(ctx, name, nil, work, "")
		return err == nil || tool == "python3" && s.pythons() != ""
	}
	add := func(x Checked) {
		if ctx.Err() == nil {
			s.edit(c, func() { c.Checks = append(c.Checks, x) })
		}
	}
	if kept := slices.ContainsFunc(c.Files, func(f Touched) bool { return kept(f.Path) }); kept {
		add(Checked{Name: "Checks", State: "skipped", Text: "What it changed decides what they do."})
		return
	}
	s.step(c, "Checking")
	switch _, err := s.tool("bash"); {
	case err != nil:
		add(Checked{Name: "App code", State: "skipped", Text: "Git Bash isn't on your computer."})
	case !there("python3 there", "python3"):
		add(Checked{Name: "App code", State: "skipped", Text: "Python isn't on your computer."})
	default:
		out, err := s.run(ctx, "read it", with{"sha": c.Base}, work, "")
		new := newLines(s.before(c.ID), out)
		x := Checked{Name: "App code", State: "good", Text: strings.Join(new, "\n")}
		if len(new) > 0 || err != nil {
			x.State = "look"
		}
		add(x)
	}
	if touches("FlashMoE-iOS/HubKit/") {
		s.step(c, "Testing")
		if there("swift there", "swift") {
			out, err := s.run(ctx, "HubKit's tests", nil, work, "")
			add(verdict("HubKit's tests", out, err))
		} else {
			add(Checked{Name: "HubKit's tests", State: "skipped", Text: "Swift isn't on your computer."})
		}
	}
	if touches("pc/") {
		if _, err := s.tool("go"); err != nil {
			add(Checked{Name: "The PC app", State: "skipped", Text: "Go isn't on your computer."})
			return
		}
		s.step(c, "Testing the PC app")
		out, err := s.run(ctx, "the PC app", nil, filepath.Join(work, "pc"), "")
		if err == nil {
			out, err = s.run(ctx, "the PC tests", nil, filepath.Join(work, "pc"), "")
		}
		add(verdict("The PC app", out, err))
	}
}

func verdict(name, out string, err error) Checked {
	x := Checked{Name: name, State: "good", Text: tail(out, 1200)}
	if err != nil {
		x.State = "look"
	}
	return x
}

// newLines are what the check says now and didn't before: it also names things that are fine.
func newLines(before, now string) []string {
	b, _ := os.ReadFile(before)
	had := map[string]bool{}
	for _, l := range strings.Split(string(b), "\n") {
		had[strings.TrimSpace(l)] = true
	}
	out, head := []string{}, ""
	for _, l := range strings.Split(now, "\n") {
		l = strings.TrimSpace(l)
		if name, ok := strings.CutPrefix(l, "== "); ok {
			head = name
			continue
		}
		if l == "" || had[l] || head == "" || head == "removed" && strings.HasSuffix(l, "0 names gone") {
			continue
		}
		if out = append(out, head+": "+l); len(out) == 40 {
			break
		}
	}
	return out
}

// MARK: building it, after the yes

// ship does what README.md says under "A TestFlight build": push, compile check, and only when that
// passed the release. It goes on where it was when something got in between.
func (s *Changes) ship(ctx context.Context, c *Change) error {
	if c.Pushed == "" {
		if err := s.push(ctx, c); err != nil {
			return err
		}
	}
	if !c.Compiled {
		s.step(c, "Compile check")
		good, lines, err := s.follow(ctx, c, "compile", &c.Compile, "build")
		if err != nil {
			return err
		}
		if !good {
			s.edit(c, func() { c.Broken, c.Errors = true, lines })
			return errors.New("The compile check failed.")
		}
		s.edit(c, func() { c.Compiled = true })
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	s.step(c, "TestFlight build")
	good, lines, err := s.follow(ctx, c, "release", &c.Release, "release")
	if err != nil {
		return err
	}
	if !good {
		s.edit(c, func() { c.Errors = lines; c.Release = 0 })
		return errors.New("The TestFlight build failed.")
	}
	s.edit(c, func() {
		c.State = "done"
		for _, l := range lines {
			if m := buildNumber.FindStringSubmatch(l); m != nil {
				c.Build = m[1]
			}
		}
	})
	return nil
}

var buildNumber = regexp.MustCompile(`\bchannel=testflight\b.*\bbuild=(\d+)`)

// changedLines is a diff without where its lines are and what's around them.
func changedLines(patch string) string {
	var out strings.Builder
	for l := range strings.Lines(patch) {
		if l[0] != ' ' && l[0] != '\\' && !strings.HasPrefix(l, "@@ ") && !strings.HasPrefix(l, "index ") {
			out.WriteString(l)
		}
	}
	return out.String()
}

const signature = "\n\nCo-Authored-By: Claude <noreply@anthropic.com>\n"

func (s *Changes) push(ctx context.Context, c *Change) error {
	work := s.work(c.ID)
	shown := c.Tree
	if now, err := s.staged(ctx, c); err != nil {
		return err
	} else if now != shown {
		return errors.New("It changed since you looked at it.")
	}
	b, err := os.ReadFile(s.patch(c.ID))
	if err != nil {
		return errors.New("Your computer couldn't read what changed.")
	}
	lines, checks := changedLines(string(b)), c.Checks
	for try := 0; ; try++ {
		if err := s.freshen(ctx, c); err != nil {
			return err
		}
		if err := s.examine(ctx, c); err != nil { // on top of what's new on main, the same rules hold
			return err
		}
		if c.Blocked != "" {
			return errors.New(c.Blocked)
		}
		if len(c.Files) == 0 {
			return errors.New("It's in the app already.")
		}
		// the yes was for these lines: put on top of what's new on main, they have to be the same ones
		if b, err := os.ReadFile(s.patch(c.ID)); err != nil || changedLines(string(b)) != lines {
			s.check(ctx, c)
			return errors.New("The app changed meanwhile, and this with it. Look at it again.")
		}
		s.edit(c, func() { c.Checks = checks })
		s.step(c, "Pushing")
		text := c.Title
		if text == "" { // Claude ended before it said one
			text = untitled
		}
		text += " [skip ci]"
		if c.Summary != "" {
			text += "\n\n" + c.Summary
		}
		if _, err := s.run(ctx, "write down", nil, work, strings.NewReplacer("@", "", "\x00", "").Replace(text)+signature); err != nil {
			return errors.New("Your computer couldn't keep the change.")
		}
		commit, err := s.sha(ctx, "head", nil, work)
		if err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if _, err = s.run(ctx, "push", nil, work, ""); err == nil {
			s.edit(c, func() { c.Pushed = commit })
			break
		}
		if try == 2 || ctx.Err() != nil {
			return errors.New("Your computer couldn't push it to GitHub.")
		}
	}
	if _, err := s.run(ctx, "push to build", nil, work, ""); err != nil {
		return errors.New("It's on main, but couldn't be pushed to where the app is built.")
	}
	return nil
}

// follow starts one of GitHub's workflows for this commit, unless it runs there already, and stays
// with it to the end. When GitHub drops it without ever finding a Mac, it's started again
// (tools/check/watch_run.sh does the same by hand).
func (s *Changes) follow(ctx context.Context, c *Change, which string, run *int64, jobName string) (bool, []string, error) {
	sha := with{"sha": c.Pushed}
	if *run == 0 {
		if which == "compile" { // also after a push that was cut off
			if _, err := s.run(ctx, "push to build", nil, s.work(c.ID), ""); err != nil {
				return false, nil, errors.New("It's on main, but couldn't be pushed to where the app is built.")
			}
		}
		id, err := s.running(ctx, which, sha)
		if err != nil {
			return false, nil, err
		}
		if id == 0 {
			if err := ctx.Err(); err != nil {
				return false, nil, err
			}
			if which == "release" { // GitHub builds what's there now: only what the yes was for, and what compiled
				if at, err := s.run(ctx, "build branch", nil, "", ""); err != nil {
					return false, nil, errors.New("GitHub isn't answering on your computer.")
				} else if !strings.HasPrefix(at, c.Pushed+"\t") {
					return false, nil, errors.New("Something newer is already where the app is built.")
				}
			}
			if _, err := s.run(ctx, which, nil, "", ""); err != nil {
				return false, nil, errors.New("GitHub didn't start it.")
			}
			for try := 0; id == 0 && try < 24; try++ {
				if !sleepFor(ctx, s.pause/4) {
					return false, nil, ctx.Err()
				}
				id, _ = s.running(ctx, which, sha)
			}
			if id == 0 {
				return false, nil, errors.New("GitHub didn't start it.")
			}
		}
		s.edit(c, func() { *run = id })
	}
	at, dropped, quiet := with{"run": strconv.FormatInt(*run, 10)}, 0, 0
	for {
		var now struct{ Status, Conclusion string }
		if s.ask4(ctx, "run", at, &now) != nil {
			if quiet++; quiet > 45 {
				return false, nil, errors.New("GitHub isn't answering on your computer.")
			}
		} else if quiet = 0; now.Status == "completed" {
			var jobs struct {
				Jobs []struct {
					ID               int64
					Name, Conclusion string
					Steps            []json.RawMessage
				}
			}
			if err := s.ask4(ctx, "jobs", at, &jobs); err != nil {
				return false, nil, errors.New("GitHub isn't answering on your computer.")
			}
			i := slices.IndexFunc(jobs.Jobs, func(j struct {
				ID               int64
				Name, Conclusion string
				Steps            []json.RawMessage
			}) bool {
				return j.Name == jobName
			})
			if i < 0 {
				return false, nil, nil
			}
			j := jobs.Jobs[i]
			if j.Conclusion == "cancelled" && len(j.Steps) == 0 && dropped < 8 {
				dropped++
				_, _ = s.run(ctx, "again", at, "", "")
			} else {
				out, _ := s.run(ctx, "log", with{"run": strconv.FormatInt(j.ID, 10)}, "", "")
				return j.Conclusion == "success", telling(out), nil
			}
		}
		if !sleepFor(ctx, s.pause) {
			return false, nil, ctx.Err()
		}
	}
}

func sleepFor(ctx context.Context, d time.Duration) bool {
	select {
	case <-ctx.Done():
		return false
	case <-time.After(d):
		return true
	}
}

func (s *Changes) ask4(ctx context.Context, name string, v with, into any) error {
	out, err := s.run(ctx, name, v, "", "")
	if err != nil {
		return err
	}
	return json.Unmarshal([]byte(out), into)
}

func (s *Changes) running(ctx context.Context, which string, sha with) (int64, error) {
	var list struct {
		Runs []struct {
			ID  int64
			SHA string `json:"head_sha"`
		} `json:"workflow_runs"`
	}
	if err := s.ask4(ctx, which+" runs", sha, &list); err != nil {
		return 0, errors.New("GitHub isn't answering on your computer.")
	}
	for _, r := range list.Runs {
		if r.SHA == sha["sha"] {
			return r.ID, nil
		}
	}
	return 0, nil
}

var (
	stamped = regexp.MustCompile(`^\x{feff}?[0-9T:.\-]+Z `)
	tells   = regexp.MustCompile(`error: |ARCHIVE FAILED|\bVALID\b|channel=testflight .*build=`)
)

// telling are the lines of a log that say how it went.
func telling(out string) []string {
	lines, seen := []string{}, map[string]bool{}
	for _, l := range strings.Split(out, "\n") {
		l = strings.TrimSpace(stamped.ReplaceAllString(l, ""))
		if strings.Contains(l, "36;1m") || !tells.MatchString(l) {
			continue
		}
		if r := []rune(l); len(r) > 330 {
			l = string(r[:330])
		}
		if !seen[l] {
			seen[l] = true
			lines = append(lines, l)
		}
	}
	return lines[max(0, len(lines)-40):]
}
