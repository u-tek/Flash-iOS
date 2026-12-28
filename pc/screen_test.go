package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"image/jpeg"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"regexp"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

// table is a pretended desk: what's under the mouse is what the test puts there.
type table struct {
	mu      sync.Mutex
	stopped func(string)
	open    bool
	watched bool
	spot    Spot
	focus   Spot
	right   *Spot // what's on the right side of the screen, when that's something else
	did     []Act
	pix     []byte
	slow    bool
}

func (d *table) Able() bool { return true }
func (d *table) Open(f func(string)) (string, error) {
	d.stopped, d.open = f, true
	return "Ctrl+Alt+Esc", nil
}
func (d *table) Close()              { d.open = false }
func (d *table) Watch(on bool)       { d.watched = on }
func (d *table) Displays() []Display { return []Display{{W: 64, H: 32}} }
func (d *table) Look(n int, into *Shot) error {
	if n != 0 {
		return errors.New("That screen is gone.")
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	into.W, into.H, into.Pix = 64, 32, slices.Clone(d.pix)
	return nil
}
func (d *table) At(_ int, x, _ float64) Spot {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.right != nil && x > 0.7 {
		return *d.right
	}
	return d.spot
}
func (d *table) Focus() Spot { d.mu.Lock(); defer d.mu.Unlock(); return d.focus }
func (d *table) Do(ctx context.Context, a Act) error {
	if d.slow {
		<-ctx.Done()
		return ctx.Err()
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	d.did = append(d.did, a)
	return nil
}
func (d *table) put(s Spot) { d.mu.Lock(); defer d.mu.Unlock(); d.spot, d.focus = s, s }

func startScreen(t *testing.T) (*fakes, *table, string) {
	t.Helper()
	f := start(t, func(map[string]any) string { return "" })
	d := &table{pix: make([]byte, 64*32*4)}
	f.app.screen.desk = d
	if code, b := f.ask(t, "POST", "/pc/screen", nil); code != 409 || strings.TrimSpace(string(b)) != "off" {
		t.Fatal("it's off at first", code, string(b))
	}
	if err := f.app.screen.turn(true); err != nil {
		t.Fatal(err)
	}
	return f, d, open(t, f)
}

func open(t *testing.T, f *fakes) string {
	t.Helper()
	code, b := f.ask(t, "POST", "/pc/screen", nil)
	var x struct {
		ID       string
		Displays []Display
		Steps    int
	}
	if code != 200 || json.Unmarshal(b, &x) != nil || len(x.Displays) != 1 || x.Steps != stepsMost {
		t.Fatal(code, string(b))
	}
	f.ask(t, "POST", "/pc/screen/"+x.ID+"/task", nil)
	return "/pc/screen/" + x.ID
}

func (f *fakes) step(t *testing.T, at string, s step) (int, stepped) {
	t.Helper()
	code, b := f.ask(t, "POST", at+"/do", s)
	var x stepped
	_ = json.Unmarshal(b, &x)
	return code, x
}

var quiet = Spot{App: "notepad", Title: "Notes", Name: "View", Kind: "menuitem", Known: true, hwnd: 7}

func TestAStepWaitsForAYes(t *testing.T) {
	f, d, at := startScreen(t)
	d.put(quiet)
	click := Act{Do: "click", X: 0.5, Y: 0.5}
	_, one := f.step(t, at, step{Act: click, Model: true})
	if one.Done || !slices.Equal(one.Needs, []string{needNew}) || one.Ticket == "" || one.Spot.Name != "View" {
		t.Fatal(one)
	}
	// saying it's fine without a yes, or with a made-up ticket, only looks again
	for _, s := range []step{{Act: click, Model: true, Ticket: one.Ticket}, {Act: click, Model: true, Ticket: "x", Yes: true}, {Act: click, Model: true, Yes: true}} {
		if _, got := f.step(t, at, s); got.Done {
			t.Error("done without a yes", s)
		}
	}
	_, one = f.step(t, at, step{Act: click, Model: true})
	if _, got := f.step(t, at, step{Act: click, Model: true, Ticket: one.Ticket, Yes: true}); !got.Done || got.Left != stepsMost-1 {
		t.Fatal(got)
	}
	if _, got := f.step(t, at, step{Act: click, Model: true, Ticket: one.Ticket, Yes: true}); got.Done {
		t.Error("one yes was used twice")
	}
	if len(d.did) != 1 {
		t.Fatal(d.did)
	}
	// the program is known now: what's harmless in it goes through, but still in two halves
	_, two := f.step(t, at, step{Act: click, Model: true})
	if two.Done || len(two.Needs) != 0 {
		t.Fatal(two)
	}
	if _, got := f.step(t, at, step{Act: click, Model: true, Ticket: two.Ticket}); !got.Done {
		t.Fatal(got)
	}
	// what sends asks every time
	send := quiet
	send.Name, send.Kind = "Send", "button"
	d.put(send)
	_, three := f.step(t, at, step{Act: click, Model: true})
	if !slices.Equal(three.Needs, []string{needSend}) {
		t.Fatal(three)
	}
	// a yes for one thing isn't a yes for what's there a moment later, nor for another step
	send.Name = "Delete"
	d.put(send)
	if _, got := f.step(t, at, step{Act: click, Model: true, Ticket: three.Ticket, Yes: true}); got.Done || !slices.Contains(got.Needs, needDelete) {
		t.Error(got)
	}
	_, four := f.step(t, at, step{Act: click, Model: true})
	other := click
	other.X = 0.6
	if _, got := f.step(t, at, step{Act: other, Model: true, Ticket: four.Ticket, Yes: true}); got.Done {
		t.Error("a yes for another place was taken")
	}
	// it runs out
	was := ticketLasts
	ticketLasts = -time.Second
	_, five := f.step(t, at, step{Act: click, Model: true})
	ticketLasts = was
	if _, got := f.step(t, at, step{Act: click, Model: true, Ticket: five.Ticket, Yes: true}); got.Done {
		t.Error("an old yes was taken")
	}
	if len(d.did) != 2 {
		t.Error(d.did)
	}
}

func TestDraggedToWhereItWasAllowed(t *testing.T) {
	f, d, at := startScreen(t)
	d.put(Spot{App: "explorer", Name: "report.docx", Kind: "item", Known: true})
	d.right = &Spot{App: "explorer", Name: "Documents", Kind: "item", Known: true}
	drag := Act{Do: "drag", X: 0.2, Y: 0.2, X2: 0.9, Y2: 0.2}
	_, one := f.step(t, at, step{Act: drag, Model: true})
	d.right = &Spot{App: "explorer", Name: "Shared with everyone", Kind: "item", Known: true}
	_, two := f.step(t, at, step{Act: drag, Model: true, Ticket: one.Ticket, Yes: true})
	if two.Done || two.To == nil || two.To.Name != "Shared with everyone" {
		t.Fatal("a yes for one folder was taken for another", two)
	}
	if _, got := f.step(t, at, step{Act: drag, Model: true, Ticket: two.Ticket, Yes: true}); !got.Done {
		t.Error(got)
	}
}

func TestTypedLettersThatAreShortcuts(t *testing.T) {
	a := Act{Do: "type", Text: "a\x16b\x1b\nc\td"}
	if err := a.clean(); err != nil || a.Text != "ab\nc\td" {
		t.Errorf("%q %v", a.Text, err)
	}
	if a = (Act{Do: "type", Text: "\x03"}); a.clean() == nil {
		t.Error("there was nothing left to type")
	}
}

func TestAPageInAProgramIsAPage(t *testing.T) {
	for _, c := range []struct {
		framework, class string
		want             bool
	}{{"Chrome", "", true}, {"Gecko", "MozillaWindowClass", true}, {"Win32", "Chrome_RenderWidgetHostHWND", true}, {"", "_WwG", false}, {"Win32", "RichEditD2DPT", false}} {
		if webPlace(c.framework, c.class) != c.want {
			t.Error(c)
		}
	}
}

func TestTheOwnersOwnFinger(t *testing.T) {
	f, d, at := startScreen(t)
	d.put(Spot{App: "cmd", Title: "Command Prompt", Kind: "document", Known: true})
	for _, a := range []Act{{Do: "click"}, {Do: "type", Text: "dir"}, {Do: "key", Keys: "enter"}, {Do: "scroll", By: 3}} {
		if code, got := f.step(t, at, step{Act: a}); code != 200 || !got.Done {
			t.Error(a, code, got)
		}
	}
	d.put(Spot{App: "chrome", Title: "Shop", Name: "Buy now", Kind: "button", Known: true})
	_, got := f.step(t, at, step{Act: Act{Do: "click"}})
	if got.Done || !slices.Equal(got.Needs, []string{needBuy}) {
		t.Fatal(got)
	}
	if _, got = f.step(t, at, step{Act: Act{Do: "click"}, Ticket: got.Ticket, Yes: true}); !got.Done {
		t.Error(got)
	}
}

func TestStepsRunOut(t *testing.T) {
	f, d, at := startScreen(t)
	d.put(quiet)
	f.app.screen.ses.known["notepad"] = true
	click := Act{Do: "click"}
	for i := range stepsMost + 1 {
		code, got := f.step(t, at, step{Act: click, Model: true})
		if i == stepsMost {
			if code != 409 {
				t.Error("one step more", code, got)
			}
			break
		}
		if _, got = f.step(t, at, step{Act: click, Model: true, Ticket: got.Ticket}); !got.Done || got.Left != stepsMost-1-i {
			t.Fatal(i, got)
		}
	}
	if code, _ := f.ask(t, "POST", at+"/task", nil); code != 200 {
		t.Error(code)
	}
	if code, _ := f.step(t, at, step{Act: click, Model: true}); code != 200 {
		t.Error("a new task", code)
	}
}

func TestTheMouseAndTheKeysStopIt(t *testing.T) {
	f, d, at := startScreen(t)
	d.put(Spot{App: "notepad", Kind: "document", Known: true})
	d.slow = true
	go func() { time.Sleep(100 * time.Millisecond); d.stopped("mouse") }()
	code, b := f.ask(t, "POST", at+"/do", step{Act: Act{Do: "type", Text: "a long text"}})
	if code != http.StatusGone || strings.TrimSpace(string(b)) != "mouse" {
		t.Error(code, string(b))
	}
	if code, b = f.ask(t, "GET", at, nil); code != http.StatusGone || strings.TrimSpace(string(b)) != "mouse" || d.watched {
		t.Error(code, string(b))
	}
	if !f.app.screen.isOn() {
		t.Error("the mouse only stops the phone")
	}
	at = open(t, f)
	d.stopped("keys")
	if code, b = f.ask(t, "GET", at, nil); code != http.StatusGone || strings.TrimSpace(string(b)) != "keys" {
		t.Error(code, string(b))
	}
	for i := 0; f.app.screen.isOn() || f.app.settings().Screen; i++ {
		if time.Sleep(20 * time.Millisecond); i > 100 {
			t.Fatal("the keys turn it off")
		}
	}
	if code, _ = f.ask(t, "POST", "/pc/screen", nil); code != 409 || d.open {
		t.Error("it's still open", code)
	}
}

func TestOneSessionAndItEnds(t *testing.T) {
	was := screenAway
	defer func() { screenAway = was }()
	f, _, at := startScreen(t)
	second := open(t, f)
	if code, _ := f.ask(t, "GET", at, nil); code != http.StatusGone {
		t.Error("two at once", code)
	}
	if code, _ := f.ask(t, "DELETE", second, nil); code != 200 {
		t.Error(code)
	}
	if code, _ := f.ask(t, "GET", second, nil); code != http.StatusGone {
		t.Error(code)
	}
	screenAway = 50 * time.Millisecond
	open(t, f)
	time.Sleep(200 * time.Millisecond)
	if f.app.screen.state()["watching"] != false {
		t.Error("the phone is long gone")
	}
}

func TestPicturesOnlyWhenSomethingChanges(t *testing.T) {
	was := frameWait
	frameWait = 700 * time.Millisecond
	defer func() { frameWait = was }()
	f, d, at := startScreen(t)
	get := func(q string) (int, string, []byte) {
		r, _ := http.NewRequest("GET", f.at+at+q, nil)
		r.Header.Set("Authorization", "Bearer "+f.app.settings().Key)
		resp, err := http.DefaultClient.Do(r)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, resp.Header.Get("X-Frame"), b
	}
	code, n, b := get("?after=0&width=1400")
	pic, err := jpeg.Decode(bytes.NewReader(b))
	if code != 200 || err != nil || pic.Bounds().Dx() != 64 || pic.Bounds().Dy() != 32 {
		t.Fatal(code, err)
	}
	if code, _, _ = get("?after=" + n); code != http.StatusNoContent {
		t.Error("the same picture again", code)
	}
	d.mu.Lock()
	for i := range 3 * 4 { // a cursor blinks
		d.pix[i] = 255
	}
	d.mu.Unlock()
	if code, _, _ = get("?after=" + n); code != http.StatusNoContent {
		t.Error("a picture for a cursor", code)
	}
	d.mu.Lock()
	for i := range d.pix {
		d.pix[i] = 200
	}
	d.mu.Unlock()
	code, next, _ := get("?after=" + n)
	if code != 200 || next == n {
		t.Error(code, next)
	}
	if code, _, _ = get(""); code != 200 {
		t.Error("the model's own look", code)
	}
	if code, _, _ = get("?display=4&after=0"); code != 503 {
		t.Error(code)
	}
}

func TestTheScreenNeedsThePhonesKey(t *testing.T) {
	f, _, at := startScreen(t)
	for _, m := range [][2]string{{"POST", "/pc/screen"}, {"GET", at}, {"POST", at + "/do"}, {"POST", at + "/task"}, {"DELETE", at}} {
		for _, key := range []string{"", f.app.help.key()} {
			r, _ := http.NewRequest(m[0], f.at+m[1], strings.NewReader(`{}`))
			r.Header.Set("Authorization", "Bearer "+key)
			resp, err := http.DefaultClient.Do(r)
			if err != nil || resp.StatusCode != 401 {
				t.Error(m, resp, err)
			}
		}
	}
	// the phone can't turn the switch on: that's done here
	r := httptest.NewRequest("POST", "/do/screen", strings.NewReader(`{"on":true}`))
	r.RemoteAddr, r.Host = "100.64.0.2:5000", "100.64.0.1:8799"
	r.Header.Set("X-Page", "1")
	r.Header.Set("Authorization", "Bearer "+f.app.settings().Key)
	w := httptest.NewRecorder()
	f.app.handler().ServeHTTP(w, r)
	if w.Code != 404 {
		t.Error(w.Code)
	}
}

func TestStepsThatMakeNoSense(t *testing.T) {
	f, _, at := startScreen(t)
	for _, a := range []string{`{"do":"run"}`, `{"do":"click","x":1.2}`, `{"do":"click","y":-1}`, `{"do":"key","keys":"ctrl"}`, `{"do":"key","keys":"ctrl+alt"}`, `{"do":"key","keys":"nonsense"}`, `{"do":"key","keys":""}`, `{"do":"type"}`} {
		if code, _ := f.ask(t, "POST", at+"/do", json.RawMessage(`{"act":`+a+`}`)); code != 400 {
			t.Error(a, code)
		}
	}
	for keys, want := range map[string][]uint16{"ctrl+shift+t": {0x11, 0x10, 'T'}, "f12": {0x7b}, "win": {0x5b}, "win+r": {0x5b, 'R'}, "alt+f4": {0x12, 0x73}, "f13": nil, "a+b": nil, "ctrl+ctrl": nil} {
		if got := codes(keys); !slices.Equal(got, want) {
			t.Error(keys, got)
		}
	}
}

// the same steps are tested in HubKit, out of the same list: both have to agree
func TestWhatNeedsAYes(t *testing.T) {
	b, err := os.ReadFile("../FlashMoE-iOS/HubKit/Tests/HubKitTests/PCRiskTests.swift")
	if err != nil {
		t.Skip("no app beside this folder")
	}
	_, list, _ := strings.Cut(string(b), `#"""`)
	list, _, _ = strings.Cut(list, `"""#`)
	var all []struct {
		Note     string
		Act      Act
		Spot, To Spot
		Known    bool
		Needs    []string
		ByHand   []string
	}
	if err := json.Unmarshal([]byte(list), &all); err != nil {
		t.Fatal(err)
	}
	if len(all) < 40 {
		t.Fatal(len(all))
	}
	for _, c := range all {
		got := risks(c.Act, c.Spot, c.To, c.Known)
		want := slices.Clone(c.Needs)
		slices.Sort(got)
		slices.Sort(want)
		if !slices.Equal(got, want) {
			t.Errorf("%s: %v instead of %v", c.Note, got, want)
		}
		hand := byHand(c.Act, risks(c.Act, c.Spot, c.To, c.Known))
		if !slices.Equal(hand, c.ByHand) && len(hand)+len(c.ByHand) > 0 {
			t.Errorf("%s, by hand: %v instead of %v", c.Note, hand, c.ByHand)
		}
	}
}

// the words are kept twice, here and in the app
func TestTheWordsAreTheSameInTheApp(t *testing.T) {
	b, err := os.ReadFile("../FlashMoE-iOS/HubKit/Sources/HubKit/PCRisk.swift")
	if err != nil {
		t.Skip("no app beside this folder")
	}
	here, _ := os.ReadFile("screenrisk.go")
	inGo := regexp.MustCompile("(?m)^\\t([a-z][A-Za-z]+Words) += `([^`]+)`$").FindAllStringSubmatch(string(here), -1)
	if len(inGo) != 10 {
		t.Fatal(len(inGo))
	}
	for _, m := range inGo {
		if !strings.Contains(string(b), m[1]+` = "`+m[2]+`"`) {
			t.Error(m[1], "is another list in the app")
		}
	}
	quoted := regexp.MustCompile(`"[^"]+"`)
	for _, name := range []string{"terminalApps", "settingsApps", "secretApps", "installApps", "browserApps", "quietKeys"} {
		find := func(s string) string {
			i := strings.Index(s, name+" ")
			if i < 0 {
				return ""
			}
			s = s[i:]
			open, shut := "[", "]"
			if j := strings.Index(s, "[]string{"); j >= 0 && j < 20 {
				open, shut = "[]string{", "}"
			}
			s = s[strings.Index(s, open)+len(open):]
			if j := strings.Index(s, "= ["); open == "[" && j >= 0 && j < 20 { // Swift: name: [String] = [
				s = s[j+3:]
			}
			return strings.Join(quoted.FindAllString(s[:strings.Index(s, shut)], -1), ",")
		}
		inApp := strings.Replace(string(b), name+":", name+" ", 1)
		if a, b := find(string(here)), find(inApp); a == "" || a != b {
			t.Error(name, "is another list in the app\n", a, "\n", b)
		}
	}
}
