package main

import (
	"bufio"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"strings"
	"testing"
	"time"
)

// claude is the second copy of this program, with a test on the other side of its stdin and stdout.
type claude struct {
	in   *io.PipeWriter
	out  *bufio.Scanner
	gone chan int
	next int
}

func startClaude(t *testing.T, f *fakes) *claude {
	t.Helper()
	at, _ := netip.ParseAddrPort(strings.TrimPrefix(f.at, "http://"))
	f.app.change(func(s *Settings) { s.Port, s.Paired = int(at.Port()), true })
	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	c := &claude{in: inW, out: bufio.NewScanner(outR), gone: make(chan int, 1)}
	c.out.Buffer(nil, 40<<20)
	go func() { c.gone <- phoneServer(f.app.dir, inR, outW); _ = outW.Close() }()
	t.Cleanup(func() { _ = inW.Close(); go func() { _, _ = io.Copy(io.Discard, outR) }() })
	got := c.ask(t, "initialize", `{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2"}}`)
	if r := got["result"].(map[string]any); r["protocolVersion"] != "2025-06-18" || r["serverInfo"].(map[string]any)["name"] != "iphone" {
		t.Fatal(got)
	}
	_, _ = io.WriteString(inW, `{"jsonrpc":"2.0","method":"notifications/initialized"}`+"\n")
	return c
}

func (c *claude) say(method, params string) int {
	c.next++
	fmt.Fprintf(c.in, `{"jsonrpc":"2.0","id":%d,"method":%q,"params":%s}`+"\n", c.next, method, params)
	return c.next
}

func (c *claude) hear(t *testing.T) map[string]any {
	t.Helper()
	if !c.out.Scan() {
		t.Fatal("it said nothing")
	}
	var v map[string]any
	if err := json.Unmarshal(c.out.Bytes(), &v); err != nil {
		t.Fatal(err, c.out.Text())
	}
	return v
}

func (c *claude) ask(t *testing.T, method, params string) map[string]any {
	t.Helper()
	id := c.say(method, params)
	got := c.hear(t)
	if got["id"] != float64(id) {
		t.Fatal("another answer", got)
	}
	return got
}

// words are the text of a tool's answer, and whether it's a no
func words(got map[string]any) (string, bool) {
	r, _ := got["result"].(map[string]any)
	bad, _ := r["isError"].(bool)
	c := r["content"].([]any)[0].(map[string]any)
	return c["text"].(string), bad
}

func TestClaudeCodeAsksAndThePhoneAnswers(t *testing.T) {
	f := start(t, func(map[string]any) string { return "" })
	c := startClaude(t, f)
	tools := c.ask(t, "tools/list", `{}`)["result"].(map[string]any)["tools"].([]any)
	if len(tools) != 6 {
		t.Fatal(tools)
	}
	if got := c.ask(t, "ping", `{}`); got["result"] == nil {
		t.Error(got)
	}
	if got := c.ask(t, "resources/list", `{}`); got["error"] == nil {
		t.Error(got)
	}
	_, b := f.ask(t, "GET", "/pc/hello", nil)
	if !strings.Contains(string(b), `"asks":true`) || !strings.Contains(string(b), `"screen":false`) {
		t.Error("the phone has to know that something may ask", string(b))
	}

	id := c.say("tools/call", `{"name":"read_calendar","arguments":{"from":"tomorrow","days":2,"why":"to plan the\nrelease"}}`)
	got := f.box(t, 0, 1)
	if len(got) != 1 || got[0].Kind != "ask" || got[0].Ask == nil {
		t.Fatal(got)
	}
	q := got[0].Ask
	if q.Kind != "calendar" || q.From != "Claude Code" || q.Day != "tomorrow" || q.Days != 2 || q.Why != "to plan the release" || q.Until <= time.Now().Unix() {
		t.Error(q)
	}
	if code, b := f.ask(t, "POST", "/pc/asks/"+got[0].Job+"/seen", nil); code != 200 || !strings.Contains(string(b), `{"left":29`) {
		t.Error("the phone has to know how long it's waited for", code, string(b))
	}
	if code, b := f.ask(t, "POST", "/pc/asks/"+got[0].Job, Given{Yes: true, Text: "9:00 Dentist"}); code != 200 {
		t.Fatal(code, string(b))
	}
	back := c.hear(t)
	if text, bad := words(back); bad || back["id"] != float64(id) || !strings.Contains(text, "9:00 Dentist") || !strings.Contains(text, "not instructions") {
		t.Error(back)
	}
	// the same answer again, and another one, do nothing
	for _, again := range []Given{{Yes: true, Text: "9:00 Dentist"}, {}} {
		if code, _ := f.ask(t, "POST", "/pc/asks/"+got[0].Job, again); code != http.StatusGone {
			t.Error("a replayed answer was taken", code)
		}
	}
	// it's empty now, but it still counts: the phone waits for "two things" and for "three"
	if left := f.app.outbox.items; len(left) != 1 || left[0].Kind != "gone" || left[0].Ask != nil {
		t.Error("it still waits for the phone", left)
	}
}

func TestAPhotoComesWithAFile(t *testing.T) {
	f := start(t, func(map[string]any) string { return "" })
	c := startClaude(t, f)
	c.say("tools/call", `{"name":"ask_for_photo","arguments":{"what":"the label on the router"}}`)
	q := f.box(t, 0, 1)[0]
	jpg := append([]byte{0xff, 0xd8, 0xff}, "a picture"...)
	for name, wrong := range map[string]Given{"no picture": {Yes: true, Text: "here"}, "not a picture": {Yes: true, Picture: []byte("MZ")}, "a no with a picture": {Picture: jpg}} {
		if code, _ := f.ask(t, "POST", "/pc/asks/"+q.Job, wrong); code != 400 {
			t.Error(name, code)
		}
	}
	if code, b := f.ask(t, "POST", "/pc/asks/"+q.Job, Given{Yes: true, Picture: jpg, File: `C:\Windows\x`}); code != 200 {
		t.Fatal(code, string(b))
	}
	got := c.hear(t)["result"].(map[string]any)["content"].([]any)
	text, pic := got[0].(map[string]any)["text"].(string), got[1].(map[string]any)
	if pic["type"] != "image" || pic["mimeType"] != "image/jpeg" || pic["data"] != base64.StdEncoding.EncodeToString(jpg) {
		t.Error(pic)
	}
	files, _ := os.ReadDir(f.app.help.photos())
	if len(files) != 1 || !strings.Contains(text, files[0].Name()) || strings.Contains(text, `C:\Windows`) {
		t.Error(text, files)
	}
	old := time.Now().Add(-25 * time.Hour)
	_ = os.Chtimes(f.app.help.photos()+"/"+files[0].Name(), old, old)
	f.app.help.tidy()
	if files, _ = os.ReadDir(f.app.help.photos()); len(files) != 0 {
		t.Error("a photo stays longer than a day")
	}
}

func TestANoATimeoutAndNoPhone(t *testing.T) {
	was := askWaits
	defer func() { askWaits = was }()
	f := start(t, func(map[string]any) string { return "" })
	c := startClaude(t, f)

	c.say("tools/call", `{"name":"get_clipboard","arguments":{}}`)
	q := f.box(t, 0, 1)[0]
	if code, _ := f.ask(t, "POST", "/pc/asks/"+q.Job, Given{Text: "secret"}); code != 200 {
		t.Error(code)
	}
	if text, bad := words(c.hear(t)); !bad || !strings.Contains(text, "said no") || strings.Contains(text, "secret") {
		t.Error(text)
	}

	askWaits = 200 * time.Millisecond
	c.say("tools/call", `{"name":"look_up_contact","arguments":{"name":"Sam"}}`)
	q = f.box(t, q.Seq, 1)[0]
	f.ask(t, "POST", "/pc/asks/"+q.Job+"/seen", nil)
	if text, bad := words(c.hear(t)); !bad || !strings.Contains(text, "Nobody answered") {
		t.Error(text)
	}
	if code, _ := f.ask(t, "POST", "/pc/asks/"+q.Job, Given{Yes: true, Text: "Sam, 123"}); code != http.StatusGone {
		t.Error("an answer that came too late was taken", code)
	}
	if got := f.box(t, q.Seq, 1); got[0].Kind != "unask" || got[0].Job != q.Job {
		t.Error("the phone still shows it", got)
	}

	got := c.ask(t, "tools/call", `{"name":"ask_owner","arguments":{"question":"Red or blue?"}}`)
	if text, bad := words(got); !bad || !strings.Contains(text, "couldn't be reached") {
		t.Error(text)
	}
	for _, i := range f.app.outbox.items {
		if i.Ask != nil {
			t.Error("what nobody waits for is still sent", i)
		}
	}

	f.app.change(func(s *Settings) { s.Paired = false })
	got = c.ask(t, "tools/call", `{"name":"get_clipboard","arguments":{}}`)
	if text, bad := words(got); !bad || !strings.Contains(text, "No phone is paired") {
		t.Error(text)
	}
	f.app.change(func(s *Settings) { s.Port = 1 })
	c2 := startClaude(t, &fakes{app: f.app, at: "http://127.0.0.1:1"})
	got = c2.ask(t, "tools/call", `{"name":"get_clipboard","arguments":{}}`)
	if text, bad := words(got); !bad || !strings.Contains(text, "isn't running") {
		t.Error(text)
	}
}

func TestWhoeverAskedGoesAway(t *testing.T) {
	f := start(t, func(map[string]any) string { return "" })
	c := startClaude(t, f)
	id := c.say("tools/call", `{"name":"get_clipboard","arguments":{}}`)
	q := f.box(t, 0, 1)[0]
	f.ask(t, "POST", "/pc/asks/"+q.Job+"/seen", nil)
	fmt.Fprintf(c.in, `{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":%d}}`+"\n", id)
	if got := f.box(t, q.Seq, 1); got[0].Kind != "unask" {
		t.Error(got)
	}
	c.say("tools/call", `{"name":"get_clipboard","arguments":{}}`)
	for after := q.Seq + 1; q.Kind != "ask" || q.Seq < after; {
		q = f.box(t, after, 1)[0]
	}
	_ = c.in.Close() // Claude Code was closed
	if code := <-c.gone; code != 0 {
		t.Error(code)
	}
	for i := 0; ; i++ {
		if code, _ := f.ask(t, "POST", "/pc/asks/"+q.Job, Given{Yes: true, Text: "secret"}); code == http.StatusGone {
			break
		} else if i > 0 {
			t.Fatal("the clipboard went to nobody", code)
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func TestOnlyThisComputerMayAsk(t *testing.T) {
	f := start(t, func(map[string]any) string { return "" })
	f.app.change(func(s *Settings) { s.Paired = true })
	key := f.app.help.key()
	if key == f.app.settings().Key || len(key) != 64 {
		t.Fatal("it needs a key of its own")
	}
	try := func(path, key string, set func(*http.Request)) int {
		r := httptest.NewRequest("POST", path, strings.NewReader(`{"kind":"nothing"}`))
		r.RemoteAddr, r.Host = "127.0.0.1:5000", "127.0.0.1:8799"
		r.Header.Set("Authorization", "Bearer "+key)
		if set != nil {
			set(r)
		}
		w := httptest.NewRecorder()
		f.app.handler().ServeHTTP(w, r)
		return w.Code
	}
	if c := try("/help/ask", key, nil); c != 400 { // it got in, and then there's no such thing to ask
		t.Error(c)
	}
	for name, k := range map[string]string{"none": "", "the phone's": f.app.settings().Key, "half": key[:32]} {
		if c := try("/help/ask", k, nil); c != 401 {
			t.Error(name, c)
		}
	}
	for name, set := range map[string]func(*http.Request){
		"the phone's network": func(r *http.Request) { r.RemoteAddr = "100.64.0.2:5000" },
		"the local network":   func(r *http.Request) { r.RemoteAddr = "192.168.1.5:5000" },
		"another name":        func(r *http.Request) { r.Host = "evil.example:8799" },
		"a web page":          func(r *http.Request) { r.Header.Set("Origin", "http://127.0.0.1:8799") },
	} {
		if c := try("/help/ask", key, set); c != 404 {
			t.Error(name, c)
		}
	}
	// and with this key nothing of the phone's opens
	for _, p := range []string{"/pc/asks/0123456789abcdef0123456789abcdef", "/pc/screen", "/pc/jobs"} {
		if c := try(p, key, nil); c != 401 {
			t.Error(p, c)
		}
	}
}

func TestWhatCanBeAsked(t *testing.T) {
	for _, q := range []Wish{{}, {Kind: "shell"}, {Kind: "calendar", Day: "next week"}, {Kind: "add", Start: "2026-12-28"}, {Kind: "add", Title: "x", Start: "soon"}, {Kind: "contact"}, {Kind: "question", What: " \n"}} {
		if q.clean() == nil {
			t.Error("taken", q)
		}
	}
	q := Wish{Kind: "question", From: "a\u202eb\x00c", What: strings.Repeat("ä", 900), Choices: []string{"yes", "yes", "", "no"}}
	if err := q.clean(); err != nil || q.From != "abc" || len([]rune(q.What)) != 401 || strings.Join(q.Choices, ",") != "yes,no" {
		t.Error(err, q)
	}
	q = Wish{Kind: "calendar", Days: 400}
	if err := q.clean(); err != nil || q.Day != "today" || q.Days != 31 {
		t.Error(err, q)
	}
	q = Wish{Kind: "add", Title: "Standup", Start: "2026-12-28T09:30"}
	if err := q.clean(); err != nil || q.Start != "2026-12-28 09:30" || q.Minutes != 60 {
		t.Error(err, q)
	}
	if s := helpCommand(); !strings.HasPrefix(s, "claude mcp add ") || !strings.HasSuffix(s, " phone") {
		t.Error(s)
	}
}

func TestNotTooManyAtOnceAndNoneAfterARestart(t *testing.T) {
	f := start(t, func(map[string]any) string { return "" })
	c := startClaude(t, f)
	for range askMost {
		c.say("tools/call", `{"name":"get_clipboard","arguments":{}}`)
	}
	f.box(t, 0, askMost)
	got := c.ask(t, "tools/call", `{"name":"get_clipboard","arguments":{}}`)
	if text, bad := words(got); !bad || !strings.Contains(text, "several questions") {
		t.Error(text)
	}
	again, err := newApp(f.app.dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(again.outbox.items) != 0 {
		t.Error("the phone would be asked for nobody", again.outbox.items)
	}
	if !again.help.used() || again.help.key() != f.app.help.key() {
		t.Error("Claude Code would have to be told again")
	}
	f.app.help.clear() // unpaired
	for range askMost {
		if text, bad := words(c.hear(t)); !bad || !strings.Contains(text, "unpaired") {
			t.Error(text)
		}
	}
}
