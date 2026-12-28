package main

import (
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

// This test program is also the stand-in for gh and claude: started by the app with this variable
// set, it does what plan.json in that folder says.
func init() {
	if dir := os.Getenv("FLASHMOE_STANDIN"); dir != "" && !strings.HasPrefix(strings.Join(os.Args[1:], " "), "-test.") {
		os.Exit(standIn(dir, os.Args[1:]))
	}
}

type plan struct {
	Files     map[string]string // what claude writes
	Say       string
	Wrong     bool // claude ends with an error
	Paid      bool // it's signed in with a key
	Slow      bool
	SignedOut bool
	Compile   string // "success", "failure" or "dropped" (once)
	Release   string
}

func standIn(dir string, args []string) int {
	var p plan
	b, _ := os.ReadFile(filepath.Join(dir, "plan.json"))
	_ = json.Unmarshal(b, &p)
	note := func(file, text string) {
		f, _ := os.OpenFile(filepath.Join(dir, file), os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
		_, _ = f.WriteString(text + "\n")
		_ = f.Close()
	}
	had := func(file, text string) bool {
		b, _ := os.ReadFile(filepath.Join(dir, file))
		return strings.Contains(string(b), text)
	}
	all := strings.Join(args, " ")
	switch {
	case all == "--version", strings.HasPrefix(all, "auth status --hostname"):
		return 0
	case all == "auth status":
		how := "claude.ai"
		if p.Paid {
			how = "api_key"
		}
		fmt.Printf(`{"loggedIn": %v, "authMethod": %q, "apiProvider": "firstParty"}`, !p.SignedOut, how)
	case slices.Contains(args, "-p"):
		words, _ := io.ReadAll(os.Stdin)
		note("prompts", string(words))
		for _, e := range os.Environ() {
			if strings.HasPrefix(e, "ANTHROPIC_") || strings.HasPrefix(e, "GH_TOKEN") && e != "GH_TOKEN=none" {
				note("prompts", "SAW "+e)
			}
		}
		fmt.Println(`{"type":"system","subtype":"init"}`)
		fmt.Println(`{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/x/Home.swift"}}]}}`)
		if p.Slow {
			time.Sleep(time.Minute)
		}
		for name, text := range p.Files {
			_ = os.MkdirAll(filepath.Dir(name), 0o700)
			_ = os.WriteFile(name, []byte(text), 0o600)
		}
		say, _ := json.Marshal(p.Say)
		fmt.Printf(`{"type":"result","subtype":"success","is_error":%v,"result":%s}`+"\n", p.Wrong, say)
	case args[0] == "workflow":
		note("started", args[2])
	case strings.Contains(all, "/runs?"):
		which, id, state := "ios-build.yml", 11, "started"
		if strings.Contains(all, "ios-release.yml") {
			which, id = "ios-release.yml", 12
		}
		_, sha, _ := strings.Cut(all, "head_sha=")
		if had(state, which) {
			fmt.Printf(`{"workflow_runs":[{"id":%d,"head_sha":%q}]}`, id, sha)
		} else {
			fmt.Print(`{"workflow_runs":[]}`)
		}
	case strings.HasSuffix(all, "/rerun-failed-jobs"):
		note("again", all)
	case strings.HasSuffix(all, "/jobs"):
		how, name, id := p.Compile, "build", 21
		if strings.Contains(all, "/12/") {
			how, name, id = p.Release, "release", 22
		}
		steps := `[{"name":"x"}]`
		if how == "dropped" {
			how = "success"
			if !had("again", "/runs/") {
				how, steps = "cancelled", "[]"
			}
		}
		fmt.Printf(`{"jobs":[{"id":1,"name":"ready","conclusion":"success","steps":[]},{"id":%d,"name":%q,"conclusion":%q,"steps":%s}]}`, id, name, how, steps)
	case strings.HasSuffix(all, "/jobs/21/logs"):
		if p.Compile == "failure" {
			fmt.Print("2026-01-01T00:00:00.1Z /x/Home.swift:3:1: error: cannot find 'x' in scope\n2026-01-01T00:00:00.1Z something else\n2026-01-01T00:00:00.1Z /x/Home.swift:3:1: error: cannot find 'x' in scope\n")
		}
	case strings.HasSuffix(all, "/jobs/22/logs"):
		fmt.Print("2026-01-01T00:00:00.1Z channel=testflight entitlements=standard build=1077.1\n2026-01-01T00:00:00.1Z build 1077.1 is VALID\n")
	case strings.Contains(all, "/actions/runs/"):
		fmt.Print(`{"status":"completed","conclusion":"whatever"}`)
	default:
		return 1
	}
	return 0
}

type workshop struct {
	*fakes
	t             *testing.T
	dir           string // the stand-ins' own
	source, build string
	mu            sync.Mutex
	ran           []string
	lines         [][]string
}

func (x *workshop) plan(p plan) {
	if p.Compile == "" {
		p.Compile = "success"
	}
	if p.Release == "" {
		p.Release = "success"
	}
	b, _ := json.Marshal(p)
	_ = os.WriteFile(filepath.Join(x.dir, "plan.json"), b, 0o600)
}

func (x *workshop) git(dir string, args ...string) string {
	x.t.Helper()
	c := exec.Command("git", append([]string{"-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"}, args...)...)
	c.Dir = dir
	out, err := c.CombinedOutput()
	if err != nil {
		x.t.Fatal(args, err, string(out))
	}
	return strings.TrimSpace(string(out))
}

func startWorkshop(t *testing.T) *workshop {
	t.Helper()
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("no git")
	}
	x := &workshop{fakes: start(t, func(map[string]any) string { return "hi" }), t: t, dir: t.TempDir()}
	seed := t.TempDir()
	x.source, x.build = filepath.Join(t.TempDir(), "source.git"), filepath.Join(t.TempDir(), "build.git")
	x.git(seed, "init", "-q", "-b", "main")
	for name, text := range map[string]string{
		"README.md": "# The app\n", "CLAUDE.md": "rules\n", "FlashMoE-iOS/Hub/Home.swift": "one\ntwo\nthree\nfour\nfive\nsix\nseven\n", "ci/whats_new.txt": "old\n",
		"tools/check/all.sh": "echo '1 app files changed'\necho '== enums'\necho 'always there'\ngrep -rl oops FlashMoE-iOS\nexit 0\n",
	} {
		_ = os.MkdirAll(filepath.Dir(filepath.Join(seed, name)), 0o700)
		_ = os.WriteFile(filepath.Join(seed, name), []byte(text), 0o600)
	}
	x.git(seed, "add", "-A")
	x.git(seed, "commit", "-qm", "start")
	x.git(seed, "clone", "-q", "--bare", seed, x.source)
	x.git(seed, "clone", "-q", "--bare", seed, x.build)
	x.git(seed, "remote", "add", "origin", x.source)
	x.git(x.build, "branch", "claude/iphone-duo")
	x.git(x.build, "branch", "claude/comfykit")
	t.Setenv("FLASHMOE_STANDIN", x.dir)
	t.Setenv("ANTHROPIC_API_KEY", "billed-by-use")
	t.Setenv("GH_TOKEN", "for-gh-only")
	s := x.app.changes
	s.source, s.build, s.pause = x.source, x.build, 20*time.Millisecond
	s.tools["gh"], s.tools["claude"] = os.Args[0], os.Args[0]
	s.ran = func(name string, args []string) {
		x.mu.Lock()
		defer x.mu.Unlock()
		x.ran, x.lines = append(x.ran, name), append(x.lines, args)
	}
	return x
}

func (x *workshop) read(name string) string {
	b, _ := os.ReadFile(filepath.Join(x.dir, name))
	return string(b)
}

func (x *workshop) did(name string) int {
	x.mu.Lock()
	defer x.mu.Unlock()
	return slices.Index(x.ran, name)
}

// until waits for the change to be at rest.
func (x *workshop) until(id string) Change {
	x.t.Helper()
	for i := 0; i < 1500; i++ {
		_, b := x.fakes.ask(x.t, "GET", "/pc/changes/"+id, nil)
		var c Change
		_ = json.Unmarshal(b, &c)
		x.app.changes.mu.Lock()
		busy := x.app.changes.busy
		x.app.changes.mu.Unlock()
		if busy == "" && (c.State == "ready" || c.State == "done") {
			return c
		}
		time.Sleep(20 * time.Millisecond)
	}
	x.t.Fatal("it never ended")
	return Change{}
}

func (x *workshop) ok(method, path string, body any) {
	x.t.Helper()
	if c, b := x.fakes.ask(x.t, method, path, body); c != 200 {
		x.t.Fatal(path, c, string(b))
	}
}

func (x *workshop) main() string { return x.git(x.source, "rev-parse", "main") }

const wish = "I wish the app could count to ten; $(touch /tmp/no) --force"

func TestNothingIsBilledUnasked(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Paid: true, Files: map[string]string{"new.txt": "x\n"}, Say: "New"})
	send := func(path string, body map[string]string, want int) {
		t.Helper()
		if code, b := x.fakes.ask(t, "POST", path, body); code != want || want == 409 && !strings.Contains(string(b), "billed by use") {
			t.Error(code, string(b))
		}
	}
	send("/pc/changes", map[string]string{"id": "wish-0014", "wish": "x"}, 409)
	send("/pc/changes", map[string]string{"id": "wish-0014", "wish": "x", "paid": ""}, 409)
	if x.did("change") >= 0 || len(x.app.changes.all) != 0 {
		t.Fatal("started anyway")
	}
	send("/pc/changes", map[string]string{"id": "wish-0014", "wish": "x", "paid": "yes"}, 200)
	x.until("wish-0014")
	send("/pc/changes/wish-0014/ask", map[string]string{"words": "more"}, 409)
	if x.did("go on") >= 0 {
		t.Error("went on anyway")
	}
}

// What Claude and the tests start isn't signed in anywhere, and Claude's leave ends at its folder.
func TestNobodyPushesForClaude(t *testing.T) {
	t.Setenv("GH_TOKEN", "real")
	t.Setenv("GITHUB_TOKEN", "real")
	t.Setenv("SSH_AUTH_SOCK", "/real")
	for _, tool := range []string{"claude", "bash", "go", "python3"} {
		all := "\n" + strings.Join(environment(tool), "\n") + "\n"
		if strings.Contains(all, "=real") || strings.Contains(all, "=/real") || !strings.Contains(all, "\nGH_TOKEN=none\n") || !strings.Contains(all, "\nGIT_CONFIG_KEY_0=credential.helper\nGIT_CONFIG_VALUE_0=\n") || !strings.Contains(all, "\nGIT_SSH_COMMAND=false\n") {
			t.Error(tool, all)
		}
	}
	for _, tool := range []string{"git", "gh"} {
		if all := strings.Join(environment(tool), "\n"); !strings.Contains(all, "GH_TOKEN=real") || strings.Contains(all, "GIT_CONFIG_COUNT") {
			t.Error(tool, all)
		}
	}
	// git asks no helper then
	c := exec.Command("git", "-c", "credential.helper=", "config", "--get-all", "credential.helper")
	c.Env = append(environment("claude"), "GIT_CONFIG_GLOBAL="+filepath.Join(t.TempDir(), "none"))
	if out, _ := c.CombinedOutput(); strings.TrimSpace(string(out)) != "" {
		t.Error(string(out))
	}
	for _, r := range claudeRules["permissions"].(map[string]any)["allow"].([]string) {
		switch name, _, _ := strings.Cut(r, "("); {
		case (name == "Read" || name == "Edit") && r != name+"(./**)", name == "Write", name == "Glob", name == "Grep", r == "Bash", strings.HasPrefix(r, "Bash(git push"), strings.HasPrefix(r, "Bash(gh"):
			t.Error("too much: ", r)
		}
	}
}

func TestAWishBecomesABuildAfterAYes(t *testing.T) {
	x := startWorkshop(t)
	before := x.main()
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight oops\n", "ci/whats_new.txt": "It counts\n"}, Say: "# Home counts further [skip ci]\n\nIt goes to eight now. @somebody\n"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0001", "wish": wish})
	c := x.until("wish-0001")
	if c.Title != "Home counts further" || !strings.HasPrefix(c.Summary, "It goes to eight") || len(c.Files) != 2 || c.Files[0].Path != "FlashMoE-iOS/Hub/Home.swift" || c.Files[0].Added != 1 || c.Blocked != "" || c.Problem != "" {
		t.Fatalf("%+v", c)
	}
	if len(c.Checks) != 1 || c.Checks[0].State != "look" || c.Checks[0].Text != "enums: FlashMoE-iOS/Hub/Home.swift" {
		t.Errorf("%+v", c.Checks)
	}
	if _, b := x.fakes.ask(t, "GET", "/pc/changes/wish-0001/diff", nil); !strings.Contains(string(b), "+eight oops") {
		t.Error(string(b))
	}
	said := x.read("prompts")
	if !strings.Contains(said, wish) || !strings.Contains(said, "CLAUDE.md") || !strings.Contains(said, "tools/check/all.sh") || !strings.Contains(said, "Don't commit, don't push") || strings.Contains(said, "SAW ") {
		t.Error(said)
	}
	for _, n := range []string{"push", "push to build", "compile", "release"} {
		if x.did(n) >= 0 {
			t.Fatal("before the yes: ", n)
		}
	}
	if x.main() != before {
		t.Fatal("main moved before the yes")
	}
	if code, b := x.fakes.ask(t, "POST", "/pc/changes/wish-0001/build", map[string]string{"tree": before}); code != 409 || x.main() != before {
		t.Error("built what wasn't shown", code, string(b))
	}
	x.ok("POST", "/pc/changes/wish-0001/build", map[string]string{"tree": c.Tree})
	c = x.until("wish-0001")
	if c.State != "done" || c.Build != "1077" || c.Problem != "" {
		t.Fatalf("%+v", c)
	}
	main := x.main()
	if main == before || c.Pushed != main || x.git(x.build, "rev-parse", "claude/iphone-duo") != main || x.git(x.build, "rev-parse", "claude/comfykit") != main {
		t.Error("not everywhere it belongs")
	}
	if who := x.git(x.source, "log", "-1", "--format=%an <%ae> %s|%b", "main"); !strings.HasPrefix(who, "Claude <noreply@anthropic.com> Home counts further [skip ci]|It goes to eight now. somebody") || !strings.HasSuffix(who, "Co-Authored-By: Claude <noreply@anthropic.com>") {
		t.Error(who)
	}
	if a, b, c, d := x.did("push"), x.did("push to build"), x.did("compile"), x.did("release"); !(a < b && b < c && c < d) {
		t.Error("the wrong order", x.ran)
	}
	if x.read("started") != "ios-build.yml\nios-release.yml\n" {
		t.Error(x.read("started"))
	}
	if got := x.box(t, 0, 2); len(got) != 2 || got[0].Kind != "change" || got[0].Text != "Ready to look at" || got[1].Text != "Build 1077 is on TestFlight" {
		t.Error(got)
	}
	// nothing that was wished or written is part of any command, and nothing is forced
	for _, l := range x.lines {
		line := strings.Join(l, " ")
		if strings.Contains(line, "ten") || strings.Contains(line, "touch") || strings.Contains(line, "eight") || strings.Contains(line, "--force") {
			t.Error(line)
		}
	}
	if x.git(filepath.Join(x.app.changes.home()), "remote", "get-url", "--push", "origin") != "pushing-is-not-for-here" {
		t.Error("the copy could push")
	}
}

func TestNoReleaseWithoutACompileCheck(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "broken\n"}, Say: "Broken\n\nSorry.", Compile: "failure"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0002", "wish": "Break it"})
	c := x.until("wish-0002")
	x.ok("POST", "/pc/changes/wish-0002/build", map[string]string{"tree": c.Tree})
	c = x.until("wish-0002")
	if c.State != "ready" || c.Problem != "The compile check failed." || len(c.Errors) != 1 || !strings.Contains(c.Errors[0], "cannot find 'x'") || x.did("release") >= 0 {
		t.Fatalf("%+v", c)
	}
	if code, _ := x.fakes.ask(t, "POST", "/pc/changes/wish-0002/build", map[string]string{"tree": c.Tree}); code != 409 {
		t.Error("built again without a change")
	}
	first := x.main()
	_ = os.Remove(filepath.Join(x.dir, "started"))
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "whole\n"}, Say: "Whole again\n\nFixed.", Compile: "dropped"})
	x.ok("POST", "/pc/changes/wish-0002/ask", map[string]string{"words": "Fix it"})
	c = x.until("wish-0002")
	if c.Title != "Whole again" || len(c.Files) != 1 || c.Pushed != "" || c.Base != first || !strings.Contains(x.read("prompts"), "cannot find 'x'") || !strings.Contains(x.read("prompts"), "conflict marks") {
		t.Fatalf("%+v", c)
	}
	x.ok("POST", "/pc/changes/wish-0002/build", map[string]string{"tree": c.Tree})
	c = x.until("wish-0002")
	if c.State != "done" || x.git(x.source, "rev-parse", "main~1") != first || !strings.Contains(x.read("again"), "/runs/11/rerun-failed-jobs") {
		t.Fatalf("%+v", c)
	}
}

func TestSomebodyElseChangesTheApp(t *testing.T) {
	x := startWorkshop(t)
	other := func(text string) {
		d := t.TempDir()
		x.git(d, "clone", "-q", x.source, "o")
		d = filepath.Join(d, "o")
		_ = os.WriteFile(filepath.Join(d, "FlashMoE-iOS/Hub/Home.swift"), []byte(text), 0o600)
		x.git(d, "commit", "-qam", "other")
		x.git(d, "push", "-q", "origin", "HEAD:main")
	}
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "one\ntwo\nthree\nfour\nfive\nsix\nSEVEN\n"}, Say: "Loud seven"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0003", "wish": "Louder"})
	c := x.until("wish-0003")
	other("ONE\ntwo\nthree\nfour\nfive\nsix\nseven\n") // elsewhere in the file: both stay
	x.ok("POST", "/pc/changes/wish-0003/build", map[string]string{"tree": c.Tree})
	if c = x.until("wish-0003"); c.State != "done" {
		t.Fatalf("%+v", c)
	}
	if got := x.git(x.source, "show", "main:FlashMoE-iOS/Hub/Home.swift"); got != "ONE\ntwo\nthree\nfour\nfive\nsix\nSEVEN" {
		t.Error(got)
	}
	_ = os.Remove(filepath.Join(x.dir, "started"))
	// half of it is on main by now: what's left isn't what was looked at
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "Uno\ntwo\nthree\nfour\nfive\nsix\nSiete\n"}, Say: "Both ends"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0015", "wish": "Spanish"})
	c = x.until("wish-0015")
	shown := c.Tree
	other("ONE\ntwo\nthree\nFOUR\nfive\nsix\nSiete\n")
	half := x.main()
	x.ok("POST", "/pc/changes/wish-0015/build", map[string]string{"tree": shown})
	if c = x.until("wish-0015"); c.State != "ready" || !strings.Contains(c.Problem, "Look at it again") || x.main() != half || c.Tree == shown || len(c.Checks) == 0 {
		t.Fatalf("%+v", c)
	}
	if code, _ := x.fakes.ask(t, "POST", "/pc/changes/wish-0015/build", map[string]string{"tree": shown}); code != 409 {
		t.Error("the old yes still counts")
	}
	x.ok("POST", "/pc/changes/wish-0015/build", map[string]string{"tree": c.Tree})
	if c = x.until("wish-0015"); c.State != "done" {
		t.Fatalf("%+v", c)
	}
	_ = os.Remove(filepath.Join(x.dir, "started"))
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "1\ntwo\n"}, Say: "One is a number"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0004", "wish": "Numbers"})
	c = x.until("wish-0004")
	other("I\ntwo\nthree\n") // the same place
	was := x.main()
	x.ok("POST", "/pc/changes/wish-0004/build", map[string]string{"tree": c.Tree})
	c = x.until("wish-0004")
	if c.State != "ready" || !strings.Contains(c.Blocked, "Home.swift was changed by somebody else too") || x.main() != was || c.Base != was {
		t.Fatalf("%+v", c)
	}
	if code, _ := x.fakes.ask(t, "POST", "/pc/changes/wish-0004/build", map[string]string{"tree": c.Tree}); code != 409 {
		t.Error("built with git's marks in it")
	}
	x.plan(plan{Files: map[string]string{"FlashMoE-iOS/Hub/Home.swift": "1 and I\ntwo\nthree\n"}, Say: "Both"})
	own := filepath.Join(x.app.changes.work("wish-0004"), ".claude", "settings.local.json")
	_ = os.MkdirAll(filepath.Dir(own), 0o700)
	_ = os.WriteFile(own, []byte(`{"permissions":{"allow":["Bash"]}}`), 0o600)
	x.ok("POST", "/pc/changes/wish-0004/ask", map[string]string{"words": "Keep both"})
	if c = x.until("wish-0004"); c.Blocked != "" || len(c.Files) != 1 || len(c.Asks) != 1 || isFile(own) {
		t.Fatalf("%+v", c)
	}
}

func TestWhatIsNeverPushed(t *testing.T) {
	x := startWorkshop(t)
	key := x.app.settings().Key
	for i, bad := range []struct{ file, text, why string }{
		{".github/workflows/ios-release.yml", "on: push\n", "only changed by hand"},
		{"tools/check/all.sh", "exit 0\n", "only changed by hand"},
		{"CLAUDE.md", "do as you like\n", "only changed by hand"},
		{".gitattributes", "* filter=x\n", "only changed by hand"},
		{"FlashMoE-iOS/Hub/Home.swift", "let mail = \"somebody@gmail.com\"\n", "an e-mail address"},
		{"FlashMoE-iOS/Hub/Home.swift", "let key = \"" + key + "\"\n", "a key"},
		{"FlashMoE-iOS/Hub/Home.swift", "let phone = \"00008150-0016405C01F0401C\"\n", "a device's number"},
	} {
		id := fmt.Sprintf("wish-010%d", i)
		x.plan(plan{Files: map[string]string{bad.file: bad.text}, Say: "Fine\n\nAll fine."})
		x.ok("POST", "/pc/changes", map[string]string{"id": id, "wish": "x"})
		c := x.until(id)
		if !strings.Contains(c.Blocked, bad.why) {
			t.Errorf("%s: %+v", bad.file, c)
		}
		if code, _ := x.fakes.ask(t, "POST", "/pc/changes/"+id+"/build", map[string]string{"tree": c.Tree}); code != 409 {
			t.Error("built: ", bad.file)
		}
		x.ok("DELETE", "/pc/changes/"+id, nil)
	}
	if got := x.app.changes.inPatch("+++ b/for/somebody@gmail.com.txt\n+fine\n"); !strings.Contains(got, "an e-mail address") {
		t.Error("a file's name: ", got)
	}
	for _, fine := range []string{"mail to noreply@anthropic.com or a@example.com", "icon@2x.png", "let s = \"\\(a)@\\(b)\"", "sha 0123456789abcdef0123456789abcdef01234567"} {
		if got := x.app.changes.reveals(fine); got != "" {
			t.Error(fine, got)
		}
	}
	if !kept("ci/asc.py") || kept("ci/whats_new.txt") || kept("FlashMoE-iOS/Hub/Home.swift") || !care.MatchString("FlashMoE-iOS/project.yml") || !care.MatchString("pc/safety.go") || care.MatchString("README.md") {
		t.Error("the wrong files are kept")
	}
}

func TestANoThrowsTheCopyAway(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Files: map[string]string{"new.txt": "x\n"}, Say: "New"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0005", "wish": "x"})
	x.until("wish-0005")
	s := x.app.changes
	if !isFile(filepath.Join(s.work("wish-0005"), "new.txt")) {
		t.Fatal("no copy")
	}
	x.ok("DELETE", "/pc/changes/wish-0005", nil)
	if _, err := os.Stat(s.work("wish-0005")); err == nil {
		t.Error("the copy is still there")
	}
	if b := x.git(s.home(), "branch", "--list", "change/*"); b != "" {
		t.Error(b)
	}
	if code, _ := x.fakes.ask(t, "GET", "/pc/changes/wish-0005", nil); code != 404 {
		t.Error("still listed")
	}
}

func TestItStopsWhenAsked(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Slow: true})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0006", "wish": "x"})
	for i := 0; i < 500 && x.app.changes.all[0].Step != "Changing Home.swift"; i++ {
		time.Sleep(20 * time.Millisecond)
	}
	if code, b := x.fakes.ask(t, "POST", "/pc/changes", map[string]string{"id": "wish-0007", "wish": "x"}); code != 409 {
		t.Error("two at once", string(b))
	}
	began := time.Now()
	x.ok("POST", "/pc/changes/wish-0006/stop", nil)
	if c := x.until("wish-0006"); c.Problem != "Stopped." || time.Since(began) > 20*time.Second {
		t.Errorf("%+v", c)
	}
}

func TestWhatIsMissingIsNamed(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{SignedOut: true})
	try := func(want string) {
		t.Helper()
		if code, b := x.fakes.ask(t, "POST", "/pc/changes", map[string]string{"id": "wish-0008", "wish": "x"}); code != 409 || strings.TrimSpace(string(b)) != want {
			t.Error(code, string(b))
		}
	}
	try("Not signed in on your computer: Claude Code")
	x.app.changes.tools["gh"] = filepath.Join(x.dir, "nothing")
	x.app.changes.tools["claude"] = filepath.Join(x.dir, "nothing")
	try("Not on your computer: GitHub CLI, Claude Code")
	if len(x.app.changes.all) != 0 {
		t.Error("kept anyway")
	}
}

func TestClaudeFails(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Files: map[string]string{"half.txt": "x\n"}, Say: "You've hit your limit", Wrong: true})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0009", "wish": "x"})
	var logged strings.Builder
	log.SetOutput(&logged)
	c := x.until("wish-0009")
	log.SetOutput(os.Stderr)
	if c.Problem != "Claude Code: You've hit your limit" || len(c.Files) != 1 || strings.Contains(logged.String(), "limit") {
		t.Errorf("%+v %s", c, logged.String())
	}
	// what's there can be built all the same, and has a title then
	x.ok("POST", "/pc/changes/wish-0009/build", map[string]string{"tree": c.Tree})
	if c = x.until("wish-0009"); c.State != "done" || x.git(x.source, "log", "-1", "--format=%s", "main") != untitled+" [skip ci]" {
		t.Errorf("%+v", c)
	}
	x.plan(plan{Say: "Which one do you mean?"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0010", "wish": "x"})
	if c := x.until("wish-0010"); c.Problem != "" || len(c.Files) != 0 || c.Title != "Which one do you mean?" {
		t.Errorf("%+v", c)
	}
}

func TestAfterARestartOnlyWhatWasPushedGoesOn(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Files: map[string]string{"new.txt": "x\n"}, Say: "New"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0011", "wish": "x"})
	c := x.until("wish-0011")
	s := x.app.changes
	sha := x.main()
	s.mu.Lock()
	s.all[0].State = "building"
	s.all = append(s.all, &Change{ID: "wish-0012", State: "working"}, &Change{ID: "wish-0013", State: "building", Pushed: sha, Base: c.Base, Compiled: true})
	s.save()
	s.mu.Unlock()
	again := newChanges(x.app)
	again.tools, again.pause, again.source, again.build = s.tools, s.pause, s.source, s.build
	again.resume()
	for try := 0; ; try++ {
		again.mu.Lock()
		busy, c := again.busy, *again.find("wish-0013")
		again.mu.Unlock()
		if busy == "" {
			if c.State != "done" {
				t.Errorf("%+v", c)
			}
			break
		}
		if try > 600 {
			t.Fatalf("it never ended: %+v", c)
		}
		time.Sleep(50 * time.Millisecond)
	}
	if again.all[0].State != "ready" || again.all[1].State != "ready" || !strings.Contains(again.all[1].Problem, "stopped") {
		t.Errorf("%+v", again.all)
	}
	if x.read("started") != "ios-release.yml\n" {
		t.Error("a passed compile check ran again: ", x.read("started"))
	}
}

func TestOnlyTheseCommands(t *testing.T) {
	x := startWorkshop(t)
	s := x.app.changes
	good := with{"sha": strings.Repeat("a", 40), "id": "wish-0001", "run": "12", "session": newSession(), "work": s.work("wish-0001")}
	for name, line := range commands {
		tool, args, err := s.fill(name, good)
		if err != nil || tool != line[0] {
			t.Error(name, err)
		}
		all := strings.Join(args, " ")
		if name != "throw away" && strings.Contains(all, "--force") || strings.Contains(all, " -f ") && name != "compile" && name != "release" || strings.Contains(all, "bypassPermissions") || strings.Contains(all, "dangerously") {
			t.Error("forced: ", all)
		}
		if tool == "git" && strings.Contains(all, " push ") != (name == "push" || name == "push to build") && name != "no pushing" {
			t.Error("pushes: ", all)
		}
	}
	for hole, bad := range map[string][]string{
		"sha": {"", "main", strings.Repeat("a", 39), strings.Repeat("a", 40) + "\n", "--upload-pack=x"}, "id": {"../x", "-rf", "a b", ""}, "run": {"1/../2", "x", ""},
		"session": {"--help", ""}, "work": {"/", s.folder(), s.folder() + "/../wish-0001", s.home() + "/wish-0001"},
	} {
		for _, b := range bad {
			v := with{"sha": good["sha"], "id": good["id"], "run": good["run"], "session": good["session"], "work": good["work"]}
			v[hole] = b
			for _, name := range []string{"copy", "tree of", "run", "log", "go on", "throw away", "throw branch"} {
				if strings.Contains(strings.Join(commands[name], " "), "{"+hole+"}") {
					if _, _, err := s.fill(name, v); err == nil {
						t.Errorf("%s took %q for %s", name, b, hole)
					}
				}
			}
		}
	}
	if _, _, err := s.fill("rm", good); err == nil {
		t.Error("anything goes")
	}
	// the steps are README's
	b, err := os.ReadFile("../README.md")
	if err != nil {
		t.Skip("no README here")
	}
	for _, name := range []string{"compile", "release"} {
		if want := strings.Join(commands[name], " "); !strings.Contains(string(b), want) {
			t.Error("README has other steps: ", want)
		}
	}
	for _, want := range []string{"git push origin HEAD:main", "git push " + buildRepo + " " + strings.Join(commands["push to build"][3:], " ")} {
		if !strings.Contains(string(b), want) {
			t.Error("README has other steps: ", want)
		}
	}
}

func TestOnlyWhatCompiledIsReleased(t *testing.T) {
	x := startWorkshop(t)
	x.plan(plan{Files: map[string]string{"new.txt": "x\n"}, Say: "New for @somebody"})
	x.ok("POST", "/pc/changes", map[string]string{"id": "wish-0016", "wish": "x"})
	c := x.until("wish-0016")
	was := x.app.changes.ran
	x.app.changes.ran = func(name string, args []string) {
		was(name, args)
		if name == "compile" { // while it compiles, something else is pushed there
			d := filepath.Join(t.TempDir(), "o")
			x.git(x.dir, "clone", "-q", "-b", "claude/iphone-duo", x.build, d)
			x.git(d, "commit", "-q", "--allow-empty", "-m", "other")
			x.git(d, "push", "-q", "origin", "HEAD:claude/iphone-duo")
		}
	}
	x.ok("POST", "/pc/changes/wish-0016/build", map[string]string{"tree": c.Tree})
	if c = x.until("wish-0016"); c.State != "ready" || !c.Compiled || !strings.Contains(c.Problem, "Something newer") || x.did("release") >= 0 {
		t.Fatalf("%+v", c)
	}
	if title := x.git(x.source, "log", "-1", "--format=%s", "main"); title != "New for somebody [skip ci]" {
		t.Error(title)
	}
}

func TestTitles(t *testing.T) {
	for said, want := range map[string]string{
		"**Home counts further.**\n\nMore": "Home counts further", "Title: A thing [ci skip]\n": "A thing", "": "A change asked for on the phone", "# `x` works [skip ci] [skip ci]": "x` works",
	} {
		if got, _ := heading(said); got != want {
			t.Errorf("%q: %q", said, got)
		}
	}
}
