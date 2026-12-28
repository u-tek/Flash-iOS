package main

import (
	"bytes"
	"context"
	"errors"
	"image"
	"image/jpeg"
	"log"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

// This computer's screen on the phone, and the mouse and the keyboard from there.
//
// It's off until someone sits here and turns it on, on this computer's own page. While it's on a
// sign says so on the screen, and one key combination ends it. The phone's hand may do what it
// likes, but a tap on what sends, buys, deletes or installs is asked about once more. A model's
// steps go in two halves: first the phone says what it wants to do and hears what is really there
// and what needs a yes; then it does exactly that, once.

// Desk is a screen, a mouse and a keyboard: Windows' (screen_windows.go), or a pretended one in tests.
type Desk interface {
	Able() bool
	Open(stopped func(why string)) (keys string, err error) // the sign, and what stops it: "keys" or "mouse"
	Close()
	Watch(on bool) // the sign says whether the phone is looking right now
	Displays() []Display
	Look(display int, into *Shot) error
	At(display int, x, y float64) Spot
	Focus() Spot
	Do(ctx context.Context, a Act) error
}

type Display struct {
	W int `json:"w"`
	H int `json:"h"`
}

// Shot is a picture as Windows makes it: rows of blue, green, red and nothing.
type Shot struct {
	W, H int
	Pix  []byte
}

type Screen struct {
	app     *App
	desk    Desk
	turning sync.Mutex
	mu      sync.Mutex
	on      bool
	keys    string
	last    string // why the last session ended
	ses     *session
}

// session is the phone looking at this screen, from opening the page to leaving it.
type session struct {
	id     string
	ctx    context.Context
	end    context.CancelFunc
	away   *time.Timer
	known  map[string]bool // programs the owner said yes to
	left   int             // steps the model may still take
	ticket *ticket
	acting sync.Mutex // one step at a time

	shots  sync.Pool
	looks  sync.Mutex
	seen   *image.RGBA // what the phone has
	screen int
	number int
	sentAt time.Time
}

// ticket is a step that was looked at and may be done once, as it was.
type ticket struct {
	id    string
	act   Act
	spot  Spot
	to    Spot // where something is dragged to
	needs []string
	until time.Time
}

var (
	screenAway  = 45 * time.Second // the phone went quiet
	ticketLasts = 3 * time.Minute
	frameWait   = 15 * time.Second
	frameGap    = 300 * time.Millisecond
)

const stepsMost = 40 // the same as HubKit's PCScreen.stepsMost

func newScreen(a *App, d Desk) *Screen { return &Screen{app: a, desk: d} }

// resume turns it on again when it was on before this computer was started again.
func (s *Screen) resume() {
	if s.app.settings().Screen {
		if err := s.turn(true); err != nil {
			log.Print("screen: ", err)
		}
	}
}

func (s *Screen) isOn() bool { s.mu.Lock(); defer s.mu.Unlock(); return s.on }

// turn is the switch on this computer's page. Nothing else turns it on.
func (s *Screen) turn(on bool) error {
	s.turning.Lock()
	defer s.turning.Unlock()
	if on == s.isOn() {
		return nil
	}
	if !on {
		s.finish(nil, "off")
		s.mu.Lock()
		s.on = false
		s.mu.Unlock()
		s.desk.Close()
		s.app.change(func(x *Settings) { x.Screen = false })
		return nil
	}
	if !s.desk.Able() {
		return errors.New("Only on Windows.")
	}
	keys, err := s.desk.Open(func(why string) {
		if why == "keys" { // everything, at once
			s.finish(nil, why)
			go func() { _ = s.turn(false) }()
			return
		}
		s.finish(nil, why)
	})
	if err != nil {
		return err
	}
	s.mu.Lock()
	s.on, s.keys = true, keys
	s.mu.Unlock()
	s.app.change(func(x *Settings) { x.Screen = true })
	return nil
}

// close is for when this app ends: the switch stays as it is.
func (s *Screen) close() {
	s.finish(nil, "off")
	s.mu.Lock()
	on := s.on
	s.on = false
	s.mu.Unlock()
	if on {
		s.desk.Close()
	}
}

// finish ends a session (or whichever there is) and says why to the phone when it asks next.
func (s *Screen) finish(which *session, why string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ses == nil || which != nil && which != s.ses {
		return
	}
	s.last = why
	s.ses.away.Stop()
	s.ses.end()
	s.ses = nil
	s.desk.Watch(false)
}

func (s *Screen) state() map[string]any {
	s.mu.Lock()
	defer s.mu.Unlock()
	return map[string]any{"able": s.desk.Able(), "on": s.on, "watching": s.ses != nil, "keys": s.keys}
}

func (s *Screen) routes(m *http.ServeMux) {
	m.HandleFunc("POST /pc/screen", s.app.phone(s.start))
	m.HandleFunc("GET /pc/screen/{id}", s.with(s.frame))
	m.HandleFunc("POST /pc/screen/{id}/task", s.with(s.task))
	m.HandleFunc("POST /pc/screen/{id}/do", s.with(s.act))
	m.HandleFunc("DELETE /pc/screen/{id}", s.with(func(w http.ResponseWriter, r *http.Request, x *session) {
		s.finish(x, "phone")
		reply(w, map[string]any{})
	}))
}

// with finds the session a request is about, or says that it ended and why.
func (s *Screen) with(h func(http.ResponseWriter, *http.Request, *session)) http.HandlerFunc {
	return s.app.phone(func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		x := s.ses
		if x != nil && x.id == r.PathValue("id") {
			x.away.Reset(screenAway)
		} else {
			x = nil
		}
		s.mu.Unlock()
		if x == nil {
			s.over(w)
			return
		}
		h(w, r, x)
	})
}

func (s *Screen) over(w http.ResponseWriter) {
	s.mu.Lock()
	why := s.last
	s.mu.Unlock()
	http.Error(w, why, http.StatusGone)
}

func (s *Screen) start(w http.ResponseWriter, r *http.Request) {
	x := &session{id: randomHex(16), known: map[string]bool{}, screen: -1, number: 1}
	x.ctx, x.end = context.WithCancel(context.Background())
	s.finish(nil, "again") // one at a time
	s.mu.Lock()
	if !s.on {
		s.mu.Unlock()
		x.end()
		http.Error(w, "off", http.StatusConflict)
		return
	}
	x.away = time.AfterFunc(screenAway, func() { s.finish(x, "away") })
	s.ses = x
	s.desk.Watch(true)
	s.mu.Unlock()
	reply(w, map[string]any{"id": x.id, "displays": s.desk.Displays(), "steps": stepsMost})
}

// MARK: seeing

// frame answers with a picture once the screen looks different enough from the last one, or with
// nothing when it stays the same for a while.
func (s *Screen) frame(w http.ResponseWriter, r *http.Request, x *session) {
	q := r.URL.Query()
	display, _ := strconv.Atoi(q.Get("display"))
	after, _ := strconv.Atoi(q.Get("after"))
	width, _ := strconv.Atoi(q.Get("width"))
	width = min(max(width, 320), 2600)
	if width == 320 {
		width = 1400
	}
	live := q.Get("after") != "" // else someone wants one picture, now
	shot, _ := x.shots.Get().(*Shot)
	if shot == nil {
		shot = &Shot{}
	}
	defer x.shots.Put(shot)
	until := time.Now().Add(frameWait)
	for {
		if x.ctx.Err() != nil {
			s.over(w)
			return
		}
		if r.Context().Err() != nil {
			return
		}
		x.looks.Lock()
		wait := frameGap - time.Since(x.sentAt)
		x.looks.Unlock()
		if live && wait > 0 {
			sleep(r.Context(), x.ctx, wait)
			continue
		}
		if err := s.desk.Look(display, shot); err != nil {
			http.Error(w, err.Error(), http.StatusServiceUnavailable)
			return
		}
		pic := smaller(shot, width)
		number := 0
		x.looks.Lock()
		send := !live || after != x.number || display != x.screen || x.changed(pic)
		if send && live {
			x.number++
			number = x.number
			x.seen, x.screen, x.sentAt = pic, display, time.Now()
		}
		x.looks.Unlock()
		if send {
			var b bytes.Buffer
			if err := jpeg.Encode(&b, pic, &jpeg.Options{Quality: 72}); err != nil {
				http.Error(w, "no picture", http.StatusInternalServerError)
				return
			}
			w.Header().Set("Content-Type", "image/jpeg")
			w.Header().Set("Cache-Control", "no-store")
			w.Header().Set("X-Frame", strconv.Itoa(number))
			_, _ = w.Write(b.Bytes())
			return
		}
		if time.Now().After(until) {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		sleep(r.Context(), x.ctx, frameGap)
	}
}

// sleep says no when either of them ended first.
func sleep(a, b context.Context, d time.Duration) bool {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-t.C:
		return true
	case <-a.Done():
	case <-b.Done():
	}
	return false
}

// changed looks past a blinking cursor and a clock: a few dots count only every few seconds.
func (x *session) changed(p *image.RGBA) bool {
	if x.seen == nil || x.seen.Rect != p.Rect {
		return true
	}
	n := different(x.seen.Pix, p.Pix, 60)
	return n >= 60 || n > 0 && time.Since(x.sentAt) > 3*time.Second
}

// different counts the dots that aren't what they were, up to `most`.
func different(a, b []byte, most int) int {
	n := 0
	for i := 0; i+3 < len(a) && i+3 < len(b); i += 4 {
		d := 0
		for c := range 3 {
			v := int(a[i+c]) - int(b[i+c])
			d += max(v, -v)
		}
		if d > 48 {
			if n++; n >= most {
				return n
			}
		}
	}
	return n
}

// smaller makes a picture at most `width` wide; each dot is the middle of those it stands for.
func smaller(s *Shot, width int) *image.RGBA {
	if s.W < 1 || s.H < 1 || len(s.Pix) < s.W*s.H*4 {
		return image.NewRGBA(image.Rect(0, 0, 1, 1))
	}
	w := min(width, s.W)
	h := max(1, s.H*w/s.W)
	out := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := range h {
		y0, y1 := y*s.H/h, max((y+1)*s.H/h, y*s.H/h+1)
		for x := range w {
			x0, x1 := x*s.W/w, max((x+1)*s.W/w, x*s.W/w+1)
			var r, g, b, n int
			for yy := y0; yy < y1; yy++ {
				row := s.Pix[(yy*s.W+x0)*4 : (yy*s.W+x1)*4]
				for i := 0; i < len(row); i += 4 {
					b += int(row[i])
					g += int(row[i+1])
					r += int(row[i+2])
					n++
				}
			}
			i := out.PixOffset(x, y)
			out.Pix[i], out.Pix[i+1], out.Pix[i+2], out.Pix[i+3] = byte(r/n), byte(g/n), byte(b/n), 255
		}
	}
	return out
}

// MARK: doing

// task: the owner gave the model something to do, so it may take steps, up to a fixed number.
func (s *Screen) task(w http.ResponseWriter, r *http.Request, x *session) {
	s.mu.Lock()
	x.left, x.ticket = stepsMost, nil
	s.mu.Unlock()
	reply(w, map[string]any{"left": stepsMost})
}

type step struct {
	Act    Act    `json:"act"`
	Model  bool   `json:"model"`            // a model wants it; else it's the owner's own finger
	Ticket string `json:"ticket,omitempty"` // from when it was looked at
	Yes    bool   `json:"yes,omitempty"`    // the owner said yes to it
}

type stepped struct {
	Done   bool     `json:"done"`
	Needs  []string `json:"needs"`
	Ticket string   `json:"ticket,omitempty"`
	Spot   Spot     `json:"spot"`
	To     *Spot    `json:"to,omitempty"` // where something is dragged to
	Left   int      `json:"left"`
}

func (a *Act) clean() error {
	if !slices.Contains([]string{"click", "double", "right", "drag", "scroll", "type", "key"}, a.Do) {
		return errors.New("There's no such step.")
	}
	for _, v := range []*float64{&a.X, &a.Y, &a.X2, &a.Y2} {
		if !(*v >= 0 && *v <= 1) { // also what isn't a number
			return errors.New("That's not on the screen.")
		}
	}
	a.By = min(max(a.By, -30), 30)
	a.Keys = strings.ToLower(strings.ReplaceAll(a.Keys, " ", ""))
	a.Says = plainLine(a.Says, 200)
	a.Text = strings.Map(func(r rune) rune { // some programs take the others for shortcuts: 0x16 pastes
		if unicode.IsControl(r) && r != '\n' && r != '\r' && r != '\t' {
			return -1
		}
		return r
	}, a.Text)
	if a.Do == "type" && (a.Text == "" || len([]rune(a.Text)) > 4000) {
		return errors.New("There's nothing to type, or too much.")
	}
	if a.Do == "key" && !keysKnown(a.Keys) {
		return errors.New("There's no such key.")
	}
	return nil
}

// under is what a step is about: what's under the mouse, or what has the keyboard.
func (s *Screen) under(a Act) (spot, to Spot) {
	switch a.Do {
	case "type", "key":
		return s.desk.Focus(), Spot{}
	case "drag":
		return s.desk.At(a.Screen, a.X, a.Y), s.desk.At(a.Screen, a.X2, a.Y2)
	}
	return s.desk.At(a.Screen, a.X, a.Y), Spot{}
}

// byHand: the owner's finger is a yes already. Only where a slip of it can't be taken back is it asked about.
func byHand(a Act, needs []string) []string {
	out := []string{}
	if a.Do == "click" || a.Do == "double" || a.Do == "drag" {
		for _, n := range needs {
			if n == needSend || n == needBuy || n == needDelete || n == needInstall {
				out = append(out, n)
			}
		}
	}
	return out
}

func (s *Screen) act(w http.ResponseWriter, r *http.Request, x *session) {
	q, ok := read[step](w, r)
	if !ok {
		return
	}
	if err := q.Act.clean(); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	x.acting.Lock()
	defer x.acting.Unlock()
	if x.ctx.Err() != nil {
		s.over(w)
		return
	}
	a := q.Act
	spot, to := s.under(a)
	app := strings.ToLower(spot.App)
	s.mu.Lock()
	left := x.left
	needs := risks(a, spot, to, x.known[app])
	if !q.Model {
		needs = byHand(a, needs)
	} else if needs == nil {
		needs = []string{}
	}
	had := x.ticket
	x.ticket = nil // whatever comes of this, it's used
	s.mu.Unlock()
	if q.Model && left <= 0 {
		http.Error(w, "steps", http.StatusConflict)
		return
	}
	good := had != nil && q.Ticket == had.id && time.Now().Before(had.until) && had.act == a && same(had.spot, spot) && same(had.to, to) &&
		!slices.ContainsFunc(needs, func(n string) bool { return !slices.Contains(had.needs, n) }) && (len(had.needs) == 0 || q.Yes)
	if !good && (q.Model || len(needs) > 0) {
		t := &ticket{id: randomHex(16), act: a, spot: spot, to: to, needs: needs, until: time.Now().Add(ticketLasts)}
		s.mu.Lock()
		x.ticket = t
		s.mu.Unlock()
		out := stepped{Needs: needs, Ticket: t.id, Spot: spot, Left: left}
		if a.Do == "drag" {
			out.To = &to
		}
		reply(w, out)
		return
	}
	if q.Model {
		s.mu.Lock()
		x.left--
		left = x.left
		if q.Yes && app != "" {
			x.known[app] = true
		}
		s.mu.Unlock()
	}
	if err := s.desk.Do(x.ctx, a); err != nil {
		if x.ctx.Err() != nil {
			s.over(w)
			return
		}
		http.Error(w, err.Error(), http.StatusServiceUnavailable)
		return
	}
	reply(w, stepped{Done: true, Needs: []string{}, Spot: spot, Left: left})
}

// same: a yes was for this, not for what took its place in the meantime.
func same(a, b Spot) bool {
	return a.App == b.App && a.Name == b.Name && a.ID == b.ID && a.Kind == b.Kind && a.Password == b.Password && a.Known == b.Known && a.hwnd == b.hwnd
}

// MARK: keys

var keyCodes = map[string]uint16{
	"enter": 0x0d, "tab": 0x09, "escape": 0x1b, "space": 0x20, "backspace": 0x08, "delete": 0x2e, "insert": 0x2d,
	"up": 0x26, "down": 0x28, "left": 0x25, "right": 0x27, "home": 0x24, "end": 0x23, "pageup": 0x21, "pagedown": 0x22,
	"ctrl": 0x11, "shift": 0x10, "alt": 0x12, "win": 0x5b,
	"plus": 0xbb, "minus": 0xbd, "comma": 0xbc, "period": 0xbe,
}

// codes turns "ctrl+shift+t" into the keys to hold and the one to press.
func codes(keys string) []uint16 {
	var out []uint16
	parts := strings.Split(keys, "+")
	for i, p := range parts {
		c, ok := keyCodes[p]
		if !ok && len(p) == 1 && (p[0] >= 'a' && p[0] <= 'z' || p[0] >= '0' && p[0] <= '9') {
			c, ok = uint16(strings.ToUpper(p)[0]), true
		}
		if n, err := strconv.Atoi(strings.TrimPrefix(p, "f")); !ok && err == nil && p[0] == 'f' && n >= 1 && n <= 12 {
			c, ok = uint16(0x6f+n), true
		}
		holds := p == "ctrl" || p == "shift" || p == "alt" || p == "win"
		if !ok || i < len(parts)-1 && !holds || i == len(parts)-1 && holds && p != "win" || slices.Contains(out, c) {
			return nil
		}
		out = append(out, c)
	}
	return out
}

func keysKnown(keys string) bool { return len(codes(keys)) > 0 }
