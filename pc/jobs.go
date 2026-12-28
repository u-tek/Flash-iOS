package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

// MARK: what waits for the phone

// Item is something made here that the phone hasn't got yet.
type Item struct {
	Seq       int64  `json:"seq"`
	Kind      string `json:"kind"` // "reply", "calls", "photo", "ahead", "failed", or "ask" and "unask" (phonehelp.go)
	Job       string `json:"job"`
	Chat      string `json:"chat,omitempty"`
	Companion string `json:"companion,omitempty"`
	Text      string `json:"text,omitempty"`
	Picture   []byte `json:"picture,omitempty"`
	Ask       *Wish  `json:"ask,omitempty"`
	At        int64  `json:"at"`
}

type Outbox struct {
	path  string
	mu    sync.Mutex
	next  int64
	items []Item
	wake  chan struct{}
}

func openOutbox(path string) *Outbox {
	o := &Outbox{path: path, next: time.Now().UnixMilli(), wake: make(chan struct{})}
	if b, err := os.ReadFile(path); err == nil {
		_ = json.Unmarshal(b, &o.items)
	}
	for _, i := range o.items {
		o.next = max(o.next, i.Seq+1)
	}
	return o
}

func (o *Outbox) save() {
	b, _ := json.Marshal(o.items)
	if err := writeFile(o.path, b); err != nil {
		log.Print("outbox: ", err)
	}
}

func (o *Outbox) add(i Item) {
	o.mu.Lock()
	defer o.mu.Unlock()
	i.Seq, i.At = o.next, time.Now().Unix()
	o.next++
	o.items = append(o.items, i)
	if len(o.items) > 200 {
		o.items = o.items[len(o.items)-200:]
	}
	o.save()
	close(o.wake)
	o.wake = make(chan struct{})
}

// drop lets go of what isn't wanted any more.
func (o *Outbox) drop(which func(Item) bool) {
	o.mu.Lock()
	defer o.mu.Unlock()
	kept := o.items[:0:0]
	for _, i := range o.items {
		if !which(i) {
			kept = append(kept, i)
		}
	}
	if len(kept) != len(o.items) {
		o.items = kept
		o.save()
	}
}

// blank empties what's no longer meant, and leaves its place: the phone's downloads count them.
func (o *Outbox) blank(job string) {
	o.mu.Lock()
	defer o.mu.Unlock()
	for n, i := range o.items {
		if i.Job == job {
			o.items[n] = Item{Seq: i.Seq, Kind: "gone", Job: job, At: i.At}
			o.save()
		}
	}
}

func (o *Outbox) since(n int64) ([]Item, chan struct{}) {
	o.mu.Lock()
	defer o.mu.Unlock()
	out := []Item{}
	for _, i := range o.items {
		if i.Seq > n {
			out = append(out, i)
		}
	}
	return out, o.wake
}

// serve answers once there are `count` things newer than `after`, however long that takes. The
// phone leaves these requests with iOS, which wakes the app when one is answered. What came
// before `after` has arrived, so it goes.
func (o *Outbox) serve(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	count, _ := strconv.Atoi(r.URL.Query().Get("count"))
	wait, _ := strconv.Atoi(r.URL.Query().Get("wait"))
	count = max(1, count)
	o.drop(func(i Item) bool { return i.Seq <= after })
	w.Header().Set("Content-Type", "application/json")
	until := time.NewTimer(time.Duration(min(max(wait, 0), 48*3600)) * time.Second)
	defer until.Stop()
	beat := time.NewTicker(4 * time.Minute)
	defer beat.Stop()
	flush := func() {
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
	}
	for {
		items, wake := o.since(after)
		if len(items) >= count {
			_ = json.NewEncoder(w).Encode(map[string]any{"items": items})
			return
		}
		if wait > 0 {
			flush()
		}
		select {
		case <-wake:
		case <-beat.C:
			if _, err := w.Write([]byte(" ")); err != nil { // still here; JSON doesn't mind
				return
			}
		case <-until.C:
			_ = json.NewEncoder(w).Encode(map[string]any{"items": items})
			return
		case <-r.Context().Done():
			return
		}
	}
}

// MARK: work

// Photo is how a companion's photos are drawn. The phone puts the words together; `{scene}` is
// where what's in this one goes.
type Photo struct {
	Prompt   string `json:"prompt"`
	Fallback string `json:"fallback"`
	Wanted   bool   `json:"wanted"` // the user asked for one
	Face     []byte `json:"face,omitempty"`
	Width    int    `json:"width"`
	Height   int    `json:"height"`
	Seed     int64  `json:"seed"`
	// What goes around a scene the model writes: how the photo was taken, and what it left out.
	Frame  string `json:"frame"`
	Outfit string `json:"outfit"`
	Light  string `json:"light"`
	// She, her, her, is: the model writes about itself, the picture is about them.
	They  string `json:"they"`
	Them  string `json:"them"`
	Their string `json:"their"`
	Are   string `json:"are"`
}

// Slot is a message they write first: when is the phone's business, what is written here.
type Slot struct {
	ID    string `json:"id"`
	Ask   string `json:"ask"`
	Photo *Photo `json:"photo,omitempty"`
}

type Ahead struct {
	Companion string `json:"companion"`
	Name      string `json:"name"`
	System    string `json:"system"`
	Talk      string `json:"talk"`
	Said      string `json:"said"`
	Quiet     bool   `json:"quiet"` // the reply isn't for what shows on the Lock Screen
	Slots     []Slot `json:"slots"`
}

type Request struct {
	ID        string            `json:"id"`
	Chat      string            `json:"chat"`
	Companion string            `json:"companion"`
	Messages  []json.RawMessage `json:"messages"`
	Tools     json.RawMessage   `json:"tools,omitempty"`
	MaxTokens int               `json:"max_tokens"`
	Lively    bool              `json:"lively"`
	Photo     *Photo            `json:"photo,omitempty"`
	Then      *Ahead            `json:"then,omitempty"`
}

type Job struct {
	mu      sync.Mutex
	events  []json.RawMessage
	done    bool
	wake    chan struct{}
	cancel  context.CancelFunc
	started time.Time
}

func (j *Job) add(v any) {
	b, _ := json.Marshal(v)
	j.mu.Lock()
	defer j.mu.Unlock()
	j.events = append(j.events, b)
	close(j.wake)
	j.wake = make(chan struct{})
}

func (j *Job) finish() {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.done = true
	close(j.wake)
	j.wake = make(chan struct{})
}

type Jobs struct {
	app *App
	mu  sync.Mutex
	all map[string]*Job
	// one plan per companion: a newer one takes over
	plans map[string]context.CancelFunc
	art   sync.Mutex // one picture at a time
}

func newJobs(a *App) *Jobs {
	return &Jobs{app: a, all: map[string]*Job{}, plans: map[string]context.CancelFunc{}}
}

var idPattern = regexp.MustCompile(`^[A-Za-z0-9-]{8,64}$`)

func (s *Jobs) start(w http.ResponseWriter, r *http.Request) {
	q, ok := read[Request](w, r)
	if !ok {
		return
	}
	if !idPattern.MatchString(q.ID) || len(q.Messages) == 0 {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	for id, j := range s.all {
		if time.Since(j.started) > 24*time.Hour {
			delete(s.all, id)
		}
	}
	if s.all[q.ID] != nil { // the phone asked twice
		s.mu.Unlock()
		reply(w, map[string]any{"id": q.ID})
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
	j := &Job{wake: make(chan struct{}), cancel: cancel, started: time.Now()}
	s.all[q.ID] = j
	s.mu.Unlock()
	if q.Companion != "" {
		s.takeBack(q.Companion) // the user wrote: what was going to be said without knowing that goes
	}
	go s.run(ctx, q, j)
	reply(w, map[string]any{"id": q.ID})
}

func (s *Jobs) run(ctx context.Context, q Request, j *Job) {
	defer j.cancel()
	defer j.finish()
	var text strings.Builder
	speed := 0.0
	calls, err := s.app.brain.stream(ctx, Ask{Messages: q.Messages, Tools: q.Tools, MaxTokens: q.MaxTokens, Lively: q.Lively, Speed: &speed}, func(t string) {
		text.WriteString(t)
		j.add(map[string]any{"text": t, "speed": speed})
	})
	if ctx.Err() == context.Canceled {
		return
	}
	if err != nil {
		log.Print("reply: ", err)
		j.add(map[string]any{"error": err.Error()})
		s.app.outbox.add(Item{Kind: "failed", Job: q.ID, Chat: q.Chat, Companion: q.Companion, Text: err.Error()})
		return
	}
	for _, c := range calls {
		j.add(map[string]any{"call": c})
	}
	j.add(map[string]any{"end": true, "speed": speed})
	if len(calls) > 0 { // the tools are on the phone, which goes on from here: this wakes it
		s.app.outbox.add(Item{Kind: "calls", Job: q.ID, Chat: q.Chat, Companion: q.Companion})
		return
	}
	said := strings.TrimSpace(text.String())
	s.app.outbox.add(Item{Kind: "reply", Job: q.ID, Chat: q.Chat, Companion: q.Companion, Text: said})
	if q.Then != nil {
		go s.write(*q.Then, said)
	}
	if q.Photo != nil {
		scene, sent := photoIn(said)
		if sent || q.Photo.Wanted {
			go s.draw(q.ID, q.Companion, *q.Photo, scene)
		}
	}
}

var photoLine = regexp.MustCompile(`(?i)[\[(*]+\s*(?:sends? (?:a |you a )?)?(?:photo|picture|selfie|pic|image)\b\s*(?:of me|of myself)?\s*[:\-–,]?\s*([^\])*\n]{0,300})`)

// photoIn finds the line that sends a photo, as the phone does.
func photoIn(text string) (string, bool) {
	m := photoLine.FindStringSubmatch(text)
	if m == nil {
		return "", false
	}
	return strings.Trim(m[1], "[]()* .\n"), true
}

func (s *Jobs) follow(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	j := s.all[r.PathValue("id")]
	s.mu.Unlock()
	if j == nil {
		http.NotFound(w, r)
		return
	}
	from, _ := strconv.Atoi(r.URL.Query().Get("from"))
	from = max(0, from)
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-store")
	beat := time.NewTicker(15 * time.Second)
	defer beat.Stop()
	for {
		j.mu.Lock()
		var new []json.RawMessage
		if from < len(j.events) {
			new = append(new, j.events[from:]...)
		}
		done, wake := j.done, j.wake
		j.mu.Unlock()
		for _, e := range new {
			if _, err := fmt.Fprintf(w, "data: %s\n\n", e); err != nil {
				return
			}
			from++
		}
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		if done {
			return
		}
		select {
		case <-wake:
		case <-beat.C:
			_, _ = w.Write([]byte(": here\n\n"))
		case <-r.Context().Done():
			return
		}
	}
}

func (s *Jobs) stop(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	s.mu.Lock()
	j := s.all[id]
	s.mu.Unlock()
	if j != nil {
		j.cancel()
	}
	s.app.outbox.drop(func(i Item) bool { return i.Job == id })
	reply(w, map[string]any{})
}

// MARK: writing first

func (s *Jobs) takeBack(companion string) {
	s.mu.Lock()
	if c := s.plans[companion]; c != nil {
		c()
		delete(s.plans, companion)
	}
	s.mu.Unlock()
	s.app.outbox.drop(func(i Item) bool { return i.Kind == "ahead" && i.Companion == companion })
}

func (s *Jobs) ahead(w http.ResponseWriter, r *http.Request) {
	a, ok := read[Ahead](w, r)
	if !ok {
		return
	}
	go s.write(a, "")
	reply(w, map[string]any{})
}

// write does all of them now: the phone keeps them and shows each at its time, also when this
// computer is off by then.
func (s *Jobs) write(a Ahead, last string) {
	if a.Companion == "" || len(a.Slots) == 0 || len(a.Slots) > 20 {
		return
	}
	s.takeBack(a.Companion)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Minute)
	defer cancel()
	s.mu.Lock()
	s.plans[a.Companion] = cancel
	s.mu.Unlock()
	talk := a.Talk
	if l, _ := stripPhoto(last); l != "" && a.Talk != "" && !a.Quiet {
		talk += "\n" + a.Name + ": " + l
	}
	said := a.Said
	for _, slot := range a.Slots {
		ask := ""
		if talk != "" {
			ask = "Your latest talk:\n" + talk + "\n\n"
		}
		if said != "" {
			ask += "You already wrote: " + said + ". Write something else.\n"
		}
		var t strings.Builder
		_, err := s.app.brain.stream(ctx, Ask{Messages: messages(a.System, ask+slot.Ask), MaxTokens: 160, Lively: true}, func(p string) { t.WriteString(p) })
		if ctx.Err() != nil {
			return
		}
		if err != nil {
			log.Print("ahead: ", err)
			return
		}
		text, _ := stripPhoto(t.String())
		if text == "" {
			continue
		}
		if said != "" {
			said += " / "
		}
		said += text
		s.app.outbox.add(Item{Kind: "ahead", Job: slot.ID, Companion: a.Companion, Text: text})
	}
	for _, slot := range a.Slots {
		if slot.Photo != nil && ctx.Err() == nil {
			s.draw(slot.ID, a.Companion, *slot.Photo, "")
		}
	}
}

func stripPhoto(t string) (string, bool) {
	var kept []string
	found := false
	for _, l := range strings.Split(t, "\n") {
		if photoLine.MatchString(l) {
			found = true
			continue
		}
		if l = strings.TrimSpace(l); l != "" {
			kept = append(kept, l)
		}
	}
	return strings.Join(kept, "\n"), found
}

func messages(system, user string) []json.RawMessage {
	a, _ := json.Marshal(map[string]string{"role": "system", "content": system})
	b, _ := json.Marshal(map[string]string{"role": "user", "content": user})
	return []json.RawMessage{a, b}
}

// MARK: photos

func (s *Jobs) photo(w http.ResponseWriter, r *http.Request) {
	q, ok := read[struct {
		ID        string `json:"id"`
		Companion string `json:"companion"`
		Photo     Photo  `json:"photo"`
	}](w, r)
	if !ok {
		return
	}
	if !idPattern.MatchString(q.ID) || !mayDraw(q.Photo.words("")) {
		http.Error(w, "Photos are of adults, and dressed.", http.StatusBadRequest)
		return
	}
	go s.draw(q.ID, q.Companion, q.Photo, "")
	reply(w, map[string]any{"id": q.ID})
}

// words is the whole prompt. A scene that asks for what isn't drawn is left for the usual one.
func (p Photo) words(scene string) string {
	if scene = strings.Trim(selfie.ReplaceAllString(scene, ""), " ,;:-–\n"); scene == "" || !mayDraw(scene) {
		scene = p.Fallback
	} else if p.Frame != "" {
		scene = p.third(scene)
		low := strings.ToLower(scene)
		r, n := utf8.DecodeRuneInString(scene)
		all := []string{p.Frame, strings.TrimSuffix(string(unicode.ToUpper(r))+scene[n:], ".") + "."}
		if !clothes.MatchString(low) {
			all = append(all, p.Outfit)
		}
		if !lights.MatchString(low) {
			all = append(all, p.Light)
		}
		scene = strings.Join(all, " ")
	}
	return strings.ReplaceAll(p.Prompt, "{scene}", scene)
}

// "I'm in my kitchen" is "she is in her kitchen" to the picture model (HubKit: Pronoun.third).
func (p Photo) third(t string) string {
	if p.They == "" {
		return t
	}
	plural := p.Are == "are"
	pick := func(one, many string) string {
		if plural {
			return many
		}
		return one
	}
	self := "herself"
	if plural {
		self = "themselves"
	} else if p.Them == "him" {
		self = "himself"
	}
	t = strings.ReplaceAll(t, "’", "'")
	for _, r := range []struct{ of, to string }{
		{`\b[Ii]('m| am)\b`, p.They + " " + p.Are},
		{`\b[Ii]('ve got|'ve| have)\b`, p.They + " " + pick("has", "have")},
		{`\bI (wear|hold|sit|stand|lean|look|smile|walk|drink|read|cook|eat|wait|work|take|make|sip|laugh|rest|point|wave)\b`, p.They + " ${1}" + pick("s", "")},
		{`\b[Mm]yself\b`, self}, {`\b[Mm]y\b`, p.Their}, {`\b[Mm]e\b`, p.Them}, {`\bI\b`, p.They},
	} {
		t = regexp.MustCompile(r.of).ReplaceAllString(t, r.to)
	}
	return sentenceStart.ReplaceAllStringFunc(t, strings.ToUpper)
}

var sentenceStart = regexp.MustCompile(`(^|[.!?])\s*\p{Ll}`)

// The same as on the phone (HubKit: PhotoAsk.parts): how it was taken is in Frame already.
var (
	selfie  = regexp.MustCompile(`(?i)\b(a |an |another |quick |cute )*(mirror |bathroom )?selfies?\b( of (me|myself))?\s*[,:–-]?\s*`)
	clothes = regexp.MustCompile(`\b(wear|jumper|sweater|shirt|t-shirt|tee|dress|jacket|coat|hoodie|cardigan|jeans|suit|blazer|apron|blouse|scarf|trousers|skirt|knit)`)
	lights  = regexp.MustCompile(`\b(light|sun|evening|night|dusk|dawn|morning|lamp|golden|flash|dark|candle|overcast|rain|snow)`)
)

func (s *Jobs) draw(id, companion string, p Photo, scene string) {
	words := p.words(scene)
	if !mayDraw(words) {
		return
	}
	s.art.Lock()
	defer s.art.Unlock()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
	defer cancel()
	jpg, err := s.app.comfy.draw(ctx, words, p)
	if err != nil {
		log.Print("photo: ", err)
		s.app.outbox.add(Item{Kind: "failed", Job: id, Companion: companion, Text: err.Error()})
		return
	}
	said := scene
	if said == "" || !mayDraw(said) {
		said = p.Fallback
	}
	s.app.outbox.add(Item{Kind: "photo", Job: id, Companion: companion, Text: said, Picture: jpg})
}
