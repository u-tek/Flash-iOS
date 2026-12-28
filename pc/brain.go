package main

import (
	"archive/zip"
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"maps"
	"math"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"
)

// Model is a language model this app can fetch and run by itself.
type Model struct {
	File  string  `json:"file"`
	Name  string  `json:"name"`
	Repo  string  `json:"-"`
	GB    float64 `json:"gb"`
	Needs string  `json:"needs"`
}

var catalogue = []Model{
	{"Qwen3.5-4B-Q4_K_M.gguf", "Qwen3.5 4B", "unsloth/Qwen3.5-4B-GGUF", 2.7, "4 GB graphics card"},
	{"Qwen3.5-9B-Q4_K_M.gguf", "Qwen3.5 9B", "unsloth/Qwen3.5-9B-GGUF", 5.7, "8 GB graphics card"},
	{"Qwen3.5-35B-A3B-UD-IQ4_XS.gguf", "Qwen3.5 35B", "unsloth/Qwen3.5-35B-A3B-GGUF", 17.5, "32 GB memory"},
}

// The engine: llama.cpp's own Windows build, for any graphics card.
const (
	engineBuild = "b13361"
	engineURL   = "https://github.com/ggml-org/llama.cpp/releases/download/b13361/llama-b13361-bin-win-vulkan-x64.zip"
	engineSum   = "987b5fc2058fdbefac6cd17eeafb3cc64304ecb3a9a829ea9f1f3b88ed7467e4"
)

type Brain struct {
	app  *App
	get  *Getter
	http *http.Client

	mu      sync.Mutex
	cmd     *exec.Cmd
	running string // the file it runs
	base    string // where it answers
	problem string
	kick    chan struct{}
	away    bool         // out of the graphics card's memory while a photo is made
	busy    sync.RWMutex // held for reading by every reply, for writing by a photo

	found   []Choice
	foundAt time.Time
	looking bool
}

// Choice is a model that can answer.
type Choice struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Via  string `json:"via"`
}

func newBrain(a *App) *Brain {
	return &Brain{app: a, get: newGetter(), http: &http.Client{}, kick: make(chan struct{}, 1)}
}

func (b *Brain) folder() string { return filepath.Join(b.app.dir, "models") }

// others are the models of Ollama, LM Studio and Strata, when they run here.
func (b *Brain) others(ctx context.Context) []Choice {
	b.mu.Lock()
	known, old := !b.foundAt.IsZero(), time.Since(b.foundAt) > 5*time.Second && !b.looking
	if old {
		b.looking = true
	}
	found := b.found
	b.mu.Unlock()
	switch {
	case !old && known:
		return found
	case old && known:
		go b.look(context.WithoutCancel(ctx))
		return found
	default:
		return b.look(ctx)
	}
}

func (b *Brain) look(ctx context.Context) []Choice {
	out := []Choice{}
	for _, s := range []struct{ id, name, base string }{{"ollama", "Ollama", ollama}, {"lmstudio", "LM Studio", lmStudio}, {"strata", "Strata", strata}} {
		if s.id == "strata" && !b.isStrata(ctx) {
			continue
		}
		c, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
		var list struct {
			Data []struct {
				ID    string `json:"id"`
				Alias string `json:"alias_of"` // Strata lists a model again under each of its other names
				Made  struct {
					Kinds []string `json:"output_modalities"`
				} `json:"architecture"`
			} `json:"data"`
		}
		err := getJSON(c, b.http, s.base+"/models", &list)
		cancel()
		if err != nil {
			continue
		}
		for _, m := range list.Data {
			id := strings.ToLower(m.ID)
			if m.Alias != "" || len(m.Made.Kinds) > 0 && !slices.Contains(m.Made.Kinds, "text") {
				continue
			}
			// Ollama also lists models that run on its own servers: those aren't on this computer
			if !strings.Contains(id, "embed") && !strings.HasSuffix(id, "-cloud") && !strings.HasSuffix(id, ":cloud") {
				out = append(out, Choice{s.id + ":" + m.ID, m.ID, s.name})
			}
		}
	}
	b.mu.Lock()
	b.found, b.foundAt, b.looking = out, time.Now(), false
	b.mu.Unlock()
	return out
}

var ollama, lmStudio, strata = "http://127.0.0.1:11434/v1", "http://127.0.0.1:1234/v1", "http://127.0.0.1:8080/v1"

// isStrata: many programs use Strata's port, so the one that's there has to say it's Strata.
func (b *Brain) isStrata(ctx context.Context) bool {
	c, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
	defer cancel()
	var is struct {
		Service string `json:"service"`
	}
	return getJSON(c, b.http, strings.TrimSuffix(strata, "/v1")+"/health", &is) == nil && is.Service == "strata"
}

// own are the model files that are here.
func (b *Brain) own() []string {
	var out []string
	all, _ := os.ReadDir(b.folder())
	for _, f := range all {
		if strings.HasSuffix(f.Name(), ".gguf") {
			out = append(out, f.Name())
		}
	}
	return out
}

func title(file string) string {
	for _, m := range catalogue {
		if m.File == file {
			return m.Name
		}
	}
	return strings.TrimSuffix(file, ".gguf")
}

func (b *Brain) name() string {
	kind, name, _ := strings.Cut(b.app.settings().Model, ":")
	if kind == "own" {
		return title(name)
	}
	return name
}

// where says which server answers, and what the model is called there.
func (b *Brain) where(ctx context.Context) (base, model string, err error) {
	kind, name, _ := strings.Cut(b.app.settings().Model, ":")
	switch kind {
	case "ollama":
		return ollama, name, nil
	case "lmstudio":
		return lmStudio, name, nil
	case "strata":
		return strata, name, nil
	case "own":
		for i := 0; ; i++ {
			b.mu.Lock()
			ok, base, problem := b.running == name && b.base != "", b.base, b.problem
			b.mu.Unlock()
			if ok {
				return base, name, nil
			}
			if problem != "" {
				return "", "", errors.New(problem)
			}
			if i > 600 {
				return "", "", errors.New("The model on your computer didn't start.")
			}
			select {
			case <-ctx.Done():
				return "", "", ctx.Err()
			case <-time.After(500 * time.Millisecond):
			}
		}
	}
	return "", "", errors.New("Pick a model on your computer first.")
}

func (b *Brain) ready(ctx context.Context) bool {
	kind, name, _ := strings.Cut(b.app.settings().Model, ":")
	if kind == "own" {
		b.mu.Lock()
		defer b.mu.Unlock()
		return b.running == name && b.base != "" || b.away // a photo is being made: it's back right after
	}
	return slices.ContainsFunc(b.others(ctx), func(c Choice) bool { return c.ID == kind+":"+name })
}

func (b *Brain) use(id string) {
	b.app.change(func(s *Settings) { s.Model = id })
	b.mu.Lock()
	b.problem = ""
	b.mu.Unlock()
	select {
	case b.kick <- struct{}{}:
	default:
	}
}

// MARK: running one here

// keep has the picked model running, and starts it again if it stops.
func (b *Brain) keep(ctx context.Context) {
	fails := 0
	for {
		kind, file, _ := strings.Cut(b.app.settings().Model, ":")
		b.mu.Lock()
		stale := b.cmd != nil && (kind != "own" || b.running != file)
		idle, broken := b.cmd == nil, b.problem != "" || b.away
		b.mu.Unlock()
		if stale {
			b.halt()
			idle, fails = true, 0
		}
		if kind == "own" && idle && !broken && slices.Contains(b.own(), file) {
			if err := b.launch(ctx, file); err != nil {
				log.Print("model: ", err)
				if fails++; fails >= 3 {
					b.mu.Lock()
					b.problem = err.Error()
					b.mu.Unlock()
					fails = 0
				}
			} else {
				fails = 0
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-b.kick:
		case <-time.After(3 * time.Second):
		}
	}
}

func (b *Brain) launch(ctx context.Context, file string) error {
	exe, err := b.engine(ctx)
	if err != nil {
		return err
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	at := l.Addr().String()
	_ = l.Close()
	_, port, _ := net.SplitHostPort(at)
	// how much of the model goes on the graphics card is worked out by the engine
	// words that were in the chat before are guessed ahead of the model, which checks them all at once
	cmd := exec.Command(exe, "-m", filepath.Join(b.folder(), file), "--host", "127.0.0.1", "--port", port, "-c", "16384", "-np", "1", "--jinja", "--no-webui",
		"--spec-type", "ngram-map-k")
	cmd.Dir = filepath.Dir(exe)
	hideWindow(cmd)
	if f, err := os.Create(filepath.Join(b.app.dir, "engine.txt")); err == nil {
		cmd.Stdout, cmd.Stderr = f, f
		defer f.Close()
	}
	if err := cmd.Start(); err != nil {
		return err
	}
	tieToUs(cmd)
	ended := make(chan struct{})
	b.mu.Lock()
	b.cmd, b.running, b.base = cmd, file, ""
	b.mu.Unlock()
	go func() {
		_ = cmd.Wait()
		close(ended)
		b.mu.Lock()
		if b.cmd == cmd {
			b.cmd, b.running, b.base = nil, "", ""
		}
		b.mu.Unlock()
	}()
	for i := 0; i < 1200; i++ {
		select {
		case <-ended:
			return errors.New("The model on your computer stopped while it was starting.")
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(250 * time.Millisecond):
		}
		c, cancel := context.WithTimeout(ctx, time.Second)
		err := getJSON(c, b.http, "http://"+at+"/health", nil)
		cancel()
		if err == nil {
			b.mu.Lock()
			b.base = "http://" + at + "/v1"
			b.mu.Unlock()
			go b.measure(ctx, "own:"+file, "http://"+at)
			return nil
		}
	}
	_ = cmd.Process.Kill()
	return errors.New("The model on your computer took too long to start.")
}

func (b *Brain) halt() {
	b.mu.Lock()
	cmd := b.cmd
	b.cmd, b.running, b.base = nil, "", ""
	b.mu.Unlock()
	if cmd != nil && cmd.Process != nil {
		_ = cmd.Process.Kill()
	}
}

func (b *Brain) shutdown() { b.halt() }

// makeRoom waits for replies to finish and takes the model off the graphics card; what it
// returns lets it come back.
func (b *Brain) makeRoom(ctx context.Context) func() {
	kind, name, _ := strings.Cut(b.app.settings().Model, ":")
	b.busy.Lock()
	switch kind {
	case "own":
		b.mu.Lock()
		b.away = true
		b.mu.Unlock()
		b.halt()
	case "ollama":
		body, _ := json.Marshal(map[string]any{"model": name, "keep_alive": 0})
		if r, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimSuffix(ollama, "/v1")+"/api/generate", bytes.NewReader(body)); err == nil {
			if resp, err := b.http.Do(r); err == nil {
				resp.Body.Close()
			}
		}
	case "strata": // it loads the model again by itself with the next reply
		c, cancel := context.WithTimeout(ctx, time.Minute)
		defer cancel()
		if r, err := http.NewRequestWithContext(c, http.MethodPost, strings.TrimSuffix(strata, "/v1")+"/unload?wait=50", strings.NewReader("{}")); err == nil {
			r.Header.Set("Content-Type", "application/json")
			if resp, err := b.http.Do(r); err == nil {
				resp.Body.Close()
			}
		}
	}
	return func() {
		b.mu.Lock()
		b.away = false
		b.mu.Unlock()
		b.busy.Unlock()
		select {
		case b.kick <- struct{}{}:
		default:
		}
	}
}

// engine fetches llama.cpp once and returns its server.
func (b *Brain) engine(ctx context.Context) (string, error) {
	if e := os.Getenv("FLASHMOE_LLAMA"); e != "" {
		return e, nil
	}
	if runtime.GOOS != "windows" {
		return "", errors.New("Set FLASHMOE_LLAMA to llama.cpp's llama-server.")
	}
	dir := filepath.Join(b.app.dir, "engine-"+engineBuild)
	exe := filepath.Join(dir, "llama-server.exe")
	if _, err := os.Stat(exe); err == nil {
		return exe, nil
	}
	file := filepath.Join(b.app.dir, "engine.zip")
	if err := b.get.fetch(ctx, "Engine", engineURL, file, engineSum); err != nil {
		return "", err
	}
	defer os.Remove(file)
	if err := unpack(file, dir+".new"); err != nil {
		return "", err
	}
	_ = os.RemoveAll(dir)
	return exe, os.Rename(dir+".new", dir)
}

// unpack puts the files of a zip side by side in one folder.
func unpack(file, dir string) error {
	z, err := zip.OpenReader(file)
	if err != nil {
		return err
	}
	defer z.Close()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	for _, f := range z.File {
		name := path.Base(strings.ReplaceAll(f.Name, `\`, "/"))
		if f.FileInfo().IsDir() || name == "." || name == ".." {
			continue
		}
		in, err := f.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(filepath.Join(dir, name), os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o700)
		if err == nil {
			_, err = io.Copy(out, in)
			err = errors.Join(err, out.Close())
		}
		_ = in.Close()
		if err != nil {
			return err
		}
	}
	return nil
}

var hfFile = regexp.MustCompile(`^(?:https://huggingface\.co/)?([\w.-]+/[\w.-]+)/(?:(?:resolve|blob)/main/)?([\w.-]+\.gguf)(?:\?.*)?$`)

// add fetches a model from the list, or any GGUF file on Hugging Face, and uses it.
func (b *Brain) add(what string) error {
	repo, file := "", ""
	for _, m := range catalogue {
		if m.File == what {
			repo, file = m.Repo, m.File
		}
	}
	if repo == "" {
		m := hfFile.FindStringSubmatch(strings.TrimSpace(what))
		if m == nil {
			return errors.New("Paste the link of a .gguf file on Hugging Face.")
		}
		repo, file = m[1], m[2]
	}
	if err := os.MkdirAll(b.folder(), 0o700); err != nil {
		return err
	}
	go func() {
		if err := b.get.hugging(context.Background(), title(file), repo, file, filepath.Join(b.folder(), file)); err == nil {
			b.use("own:" + file)
		}
	}()
	return nil
}

// MARK: how fast it is

// timed keeps a model's speed. The newest reply counts for two fifths, as on the phone.
func (b *Brain) timed(id string, speed float64) {
	if speed < 0.2 || speed > 10000 {
		return
	}
	b.app.change(func(s *Settings) {
		all := maps.Clone(s.Speeds) // others may be reading the old one
		if all == nil {
			all = map[string]float64{}
		}
		if was := all[id]; was > 0 {
			speed = was*0.6 + speed*0.4
		}
		all[id] = math.Round(speed*10) / 10
		s.Speeds = all
	})
}

// measure has a model that's new here write a few words, so its speed is known before the first reply.
func (b *Brain) measure(ctx context.Context, id, at string) {
	if b.app.settings().Speeds[id] > 0 {
		return
	}
	b.busy.RLock()
	defer b.busy.RUnlock()
	c, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	r, err := http.NewRequestWithContext(c, http.MethodPost, at+"/completion", strings.NewReader(`{"prompt":"The lighthouse keeper looked out over the sea and","n_predict":48,"ignore_eos":true,"cache_prompt":false}`))
	if err != nil {
		return
	}
	r.Header.Set("Content-Type", "application/json")
	resp, err := b.http.Do(r)
	if err != nil {
		return
	}
	defer resp.Body.Close()
	var got struct{ Timings timings }
	if json.NewDecoder(resp.Body).Decode(&got) == nil {
		b.timed(id, got.Timings.PerSecond)
	}
}

type timings struct {
	PerSecond float64 `json:"predicted_per_second"`
	Tokens    int     `json:"predicted_n"`
}

// MARK: asking

type Ask struct {
	Messages  []json.RawMessage
	Tools     json.RawMessage
	MaxTokens int
	Lively    bool
	Speed     *float64 // how fast it's going, kept up to date while the reply is written
}

// stream gives the reply piece by piece, without the model's thinking, and returns its tool calls.
func (b *Brain) stream(ctx context.Context, q Ask, emit func(string)) ([]map[string]string, error) {
	b.busy.RLock()
	defer b.busy.RUnlock()
	base, model, err := b.where(ctx)
	if err != nil {
		return nil, err
	}
	body := map[string]any{"model": model, "messages": q.Messages, "stream": true, "chat_template_kwargs": map[string]any{"enable_thinking": false}, "reasoning_effort": "none"}
	if q.MaxTokens > 0 {
		body["max_tokens"] = q.MaxTokens
	}
	if len(q.Tools) > 2 {
		body["tools"] = q.Tools
	}
	if q.Lively { // as on the phone: freer words, and those just used are held back
		for k, v := range map[string]any{"temperature": 0.8, "top_p": 0.92, "top_k": 40, "min_p": 0.05, "repeat_penalty": 1.05, "repeat_last_n": 256} {
			body[k] = v
		}
	}
	resp, err := b.post(ctx, base, body)
	if resp != nil && resp.StatusCode == http.StatusBadRequest { // a server that doesn't know the extras
		resp.Body.Close()
		delete(body, "reasoning_effort")
		delete(body, "chat_template_kwargs")
		resp, err = b.post(ctx, base, body)
	}
	if err != nil {
		return nil, errors.New("The model on your computer isn't answering.")
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t, _ := io.ReadAll(io.LimitReader(resp.Body, 2000))
		log.Print("model answered ", resp.StatusCode, ": ", string(t))
		return nil, fmt.Errorf("The model on your computer answered with error %d.", resp.StatusCode)
	}
	type call struct {
		ID       string `json:"id"`
		Index    int    `json:"index"`
		Function struct{ Name, Arguments string }
	}
	calls := map[int]*call{}
	var order []int
	quiet := &thinking{emit: emit}
	id, pieces, first, speed := b.app.settings().Model, 0, time.Time{}, 0.0
	lines := bufio.NewScanner(resp.Body)
	lines.Buffer(nil, 8<<20)
	for lines.Scan() {
		data, ok := strings.CutPrefix(lines.Text(), "data:")
		if !ok {
			continue
		}
		var ev struct {
			Choices []struct {
				Delta struct {
					Content string `json:"content"`
					Thought string `json:"reasoning_content"` // llama.cpp and LM Studio
					Think   string `json:"reasoning"`         // Ollama
					Calls   []call `json:"tool_calls"`
				} `json:"delta"`
			} `json:"choices"`
			Error   json.RawMessage `json:"error"`
			Timings timings         `json:"timings"`
		}
		if json.Unmarshal([]byte(strings.TrimSpace(data)), &ev) != nil {
			continue
		}
		if len(ev.Error) > 2 {
			log.Print("model: ", string(ev.Error))
			return nil, errors.New("The model on your computer couldn't answer.")
		}
		if ev.Timings.Tokens >= 8 { // llama.cpp says it itself, with the last piece
			speed, pieces = ev.Timings.PerSecond, max(pieces, ev.Timings.Tokens)
		}
		for _, c := range ev.Choices {
			if c.Delta.Content+c.Delta.Thought+c.Delta.Think != "" || len(c.Delta.Calls) > 0 { // one token each
				if pieces++; pieces == 1 {
					first = time.Now()
				} else if pieces >= 8 && ev.Timings.Tokens == 0 {
					speed = float64(pieces-1) / max(0.001, time.Since(first).Seconds())
				}
			}
			if q.Speed != nil {
				*q.Speed = math.Round(speed*10) / 10
			}
			quiet.add(c.Delta.Content)
			for _, t := range c.Delta.Calls {
				have := calls[t.Index]
				if have == nil {
					have = &call{}
					calls[t.Index] = have
					order = append(order, t.Index)
				}
				have.ID += t.ID
				have.Function.Name += t.Function.Name
				have.Function.Arguments += t.Function.Arguments
			}
		}
	}
	quiet.end()
	if q.Speed != nil {
		*q.Speed = math.Round(speed*10) / 10
	}
	if pieces >= 16 && ctx.Err() == nil {
		b.timed(id, speed)
	}
	if err := lines.Err(); err != nil {
		return nil, errors.New("The model on your computer stopped answering.")
	}
	var out []map[string]string
	for _, i := range order {
		c := calls[i]
		out = append(out, map[string]string{"id": c.ID, "name": c.Function.Name, "arguments": c.Function.Arguments})
	}
	return out, nil
}

func (b *Brain) post(ctx context.Context, base string, body any) (*http.Response, error) {
	j, err := json.Marshal(body)
	if err != nil {
		return nil, err
	}
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/chat/completions", bytes.NewReader(j))
	if err != nil {
		return nil, err
	}
	r.Header.Set("Content-Type", "application/json")
	return b.http.Do(r)
}

// thinking leaves out what's between <think> and </think>, also when a tag comes in pieces.
type thinking struct {
	emit   func(string)
	held   string
	inside bool
	spoke  bool
}

func (t *thinking) add(s string) {
	t.held += s
	for t.held != "" {
		tag := "<think>"
		if t.inside {
			tag = "</think>"
		}
		if i := strings.Index(t.held, tag); i >= 0 {
			t.say(t.held[:i])
			t.held = t.held[i+len(tag):]
			t.inside = !t.inside
			continue
		}
		keep := 0
		for n := min(len(tag)-1, len(t.held)); n > 0; n-- {
			if strings.HasSuffix(t.held, tag[:n]) {
				keep = n
				break
			}
		}
		t.say(t.held[:len(t.held)-keep])
		t.held = t.held[len(t.held)-keep:]
		return
	}
}

func (t *thinking) say(s string) {
	if !t.spoke {
		s = strings.TrimLeft(s, " \n")
	}
	if s != "" && !t.inside {
		t.spoke = true
		t.emit(s)
	}
}

func (t *thinking) end() { t.say(t.held); t.held = "" }

// MARK: for the phone's other chats: the usual API

func (b *Brain) models(w http.ResponseWriter, r *http.Request) {
	list := []map[string]string{}
	if n := b.name(); n != "" {
		list = append(list, map[string]string{"id": n, "object": "model"})
	}
	reply(w, map[string]any{"object": "list", "data": list})
}

func (b *Brain) chat(w http.ResponseWriter, r *http.Request) {
	body, ok := read[map[string]any](w, r)
	if !ok {
		return
	}
	b.busy.RLock()
	defer b.busy.RUnlock()
	base, model, err := b.where(r.Context())
	if err != nil {
		http.Error(w, err.Error(), http.StatusServiceUnavailable)
		return
	}
	body["model"] = model
	// A question on the side: thinking could take all the room there is for the answer.
	if _, set := body["reasoning_effort"]; !set {
		if body["chat_template_kwargs"] == nil {
			body["chat_template_kwargs"] = map[string]any{"enable_thinking": false}
		}
		if k, ok := body["chat_template_kwargs"].(map[string]any); ok && k["enable_thinking"] == false {
			body["reasoning_effort"] = "none"
		}
	}
	resp, err := b.post(r.Context(), base, body)
	if resp != nil && resp.StatusCode == http.StatusBadRequest { // a server that doesn't know the extras
		resp.Body.Close()
		delete(body, "reasoning_effort")
		delete(body, "chat_template_kwargs")
		resp, err = b.post(r.Context(), base, body)
	}
	if err != nil {
		http.Error(w, "The model on your computer isn't answering.", http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()
	w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
	w.WriteHeader(resp.StatusCode)
	buf := make([]byte, 16<<10)
	for {
		n, err := resp.Body.Read(buf)
		if n > 0 {
			if _, e := w.Write(buf[:n]); e != nil {
				return
			}
			if f, ok := w.(http.Flusher); ok {
				f.Flush()
			}
		}
		if err != nil {
			return
		}
	}
}

func getJSON(ctx context.Context, c *http.Client, url string, v any) error {
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	resp, err := c.Do(r)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%s: %s", url, resp.Status)
	}
	if v == nil {
		return nil
	}
	return json.NewDecoder(io.LimitReader(resp.Body, 64<<20)).Decode(v)
}
