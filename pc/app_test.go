package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

type fakes struct {
	app   *App
	at    string
	mu    sync.Mutex
	flows []map[string]any
	asked []map[string]any
}

// start runs the app with a stand-in for Ollama, which says `says`, and one for ComfyUI.
func start(t *testing.T, says func(map[string]any) string) *fakes {
	t.Helper()
	f := &fakes{}
	model := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/chat/completions" {
			_, _ = io.WriteString(w, `{"data":[{"id":"small"}]}`)
			return
		}
		var q map[string]any
		_ = json.NewDecoder(r.Body).Decode(&q)
		f.mu.Lock()
		f.asked = append(f.asked, q)
		f.mu.Unlock()
		text := says(q)
		if name, ok := strings.CutPrefix(text, "CALL "); ok {
			fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":%q,\"arguments\":\"{}\"}}]}}]}\n\ndata: [DONE]\n\n", name)
			return
		}
		for _, p := range strings.SplitAfter(text, " ") {
			b, _ := json.Marshal(p)
			fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"content\":%s}}]}\n\n", b)
			w.(http.Flusher).Flush()
			time.Sleep(2 * time.Millisecond)
		}
		_, _ = io.WriteString(w, "data: [DONE]\n\n")
	}))
	lists := map[string]string{
		"UNETLoader":          `{"unet_name":[["x.safetensors","moss_image_sft_bf16.safetensors"],{}]}`,
		"CLIPLoader":          `{"clip_name":[["qwen3.5_9b_w4a8_gptq.safetensors"]],"type":[["sd3","moss_image"]]}`,
		"VAELoader":           `{"vae_name":["COMBO",{"options":["flux2-vae.safetensors"]}]}`,
		"LoraLoaderModelOnly": `{"lora_name":[["a\\moss_image_edit_lora_rank_64_bf16.safetensors","moss_image_sft_4step_v2.0.safetensors"]]}`,
	}
	comfy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/system_stats":
			_, _ = io.WriteString(w, `{"system":{"comfyui_version":"1"},"devices":[{"vram_free":1000}]}`)
		case strings.HasPrefix(r.URL.Path, "/object_info/"):
			n := filepath.Base(r.URL.Path)
			fmt.Fprintf(w, `{"%s":{"input":{"required":%s}}}`, n, lists[n])
		case r.URL.Path == "/upload/image":
			_ = r.ParseMultipartForm(1 << 20)
			_, h, _ := r.FormFile("image")
			fmt.Fprintf(w, `{"name":%q,"subfolder":"","type":%q}`, h.Filename, r.FormValue("type"))
		case r.URL.Path == "/prompt":
			var q struct{ Prompt map[string]any }
			_ = json.NewDecoder(r.Body).Decode(&q)
			f.mu.Lock()
			f.flows = append(f.flows, q.Prompt)
			f.mu.Unlock()
			_, _ = io.WriteString(w, `{"prompt_id":"p1"}`)
		case r.URL.Path == "/history/p1":
			_, _ = io.WriteString(w, `{"p1":{"status":{"status_str":"success"},"outputs":{"10":{"images":[{"filename":"a.png","subfolder":"","type":"temp"}]}}}}`)
		case r.URL.Path == "/view":
			_ = png.Encode(w, image.NewRGBA(image.Rect(0, 0, 8, 8)))
		}
	}))
	ollama, lmStudio, strata, comfyPlaces = model.URL+"/v1", "http://127.0.0.1:1/v1", "http://127.0.0.1:1/v1", []string{comfy.URL}
	a, err := newApp(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	a.change(func(s *Settings) { s.Model = "ollama:small" })
	web := httptest.NewServer(a.handler())
	f.app, f.at = a, web.URL
	t.Cleanup(func() { web.CloseClientConnections(); web.Close(); model.Close(); comfy.Close() })
	return f
}

func (f *fakes) ask(t *testing.T, method, path string, body any) (int, []byte) {
	t.Helper()
	b, _ := json.Marshal(body)
	r, _ := http.NewRequest(method, f.at+path, bytes.NewReader(b))
	r.Header.Set("Authorization", "Bearer "+f.app.settings().Key)
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	out, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, out
}

func (f *fakes) box(t *testing.T, after int64, count int) []Item {
	t.Helper()
	_, b := f.ask(t, "GET", fmt.Sprintf("/pc/outbox?after=%d&count=%d&wait=20", after, count), nil)
	var got struct{ Items []Item }
	if err := json.Unmarshal(b, &got); err != nil {
		t.Fatal(err, string(b))
	}
	return got.Items
}

func TestOnlyThePairedPhoneAndThisComputer(t *testing.T) {
	f := start(t, func(map[string]any) string { return "hi" })
	for _, p := range []string{"/pc/hello", "/pc/outbox", "/v1/models"} {
		r, err := http.Get(f.at + p)
		if err != nil || r.StatusCode != 401 {
			t.Error(p, r, err)
		}
	}
	try := func(set func(*http.Request)) int {
		r := httptest.NewRequest("GET", "/state", nil)
		r.RemoteAddr, r.Host = "127.0.0.1:5000", "127.0.0.1:8799"
		set(r)
		w := httptest.NewRecorder()
		f.app.handler().ServeHTTP(w, r)
		return w.Code
	}
	if c := try(func(*http.Request) {}); c != 200 {
		t.Error("own browser", c)
	}
	for n, s := range map[string]func(*http.Request){
		"from the network": func(r *http.Request) { r.RemoteAddr = "100.100.1.2:5000" },
		"another name":     func(r *http.Request) { r.Host = "evil.example:8799" },
		"another site":     func(r *http.Request) { r.Header.Set("Origin", "https://evil.example") },
		"a post by a form": func(r *http.Request) { r.Method, r.URL.Path = "POST", "/do/quit" },
	} {
		if c := try(s); c != 404 {
			t.Error(n, c)
		}
	}
}

func TestReplyAndPhotoKeepUntilFetched(t *testing.T) {
	f := start(t, func(map[string]any) string {
		return "<think>hmm </think>On my way!\n[photo: waving at a tram stop in a green coat]"
	})
	q := Request{ID: "job-0001", Chat: "c", Companion: "mara", Lively: true, Messages: messages("s", "u"),
		Photo: &Photo{Prompt: "Mara, 30, photo: {scene}.", Fallback: "at a cafe", Face: []byte("png"), Width: 768, Height: 960}}
	if c, b := f.ask(t, "POST", "/pc/jobs", q); c != 200 {
		t.Fatal(c, string(b))
	}
	_, live := f.ask(t, "GET", "/pc/jobs/job-0001?from=0", nil)
	if s := string(live); !strings.Contains(s, "On ") || strings.Contains(s, "hmm") || !strings.Contains(s, `"end":true`) {
		t.Error(s)
	}
	got := f.box(t, 0, 2)
	if len(got) != 2 || got[0].Kind != "reply" || got[1].Kind != "photo" || !bytes.HasPrefix(got[1].Picture, []byte{0xff, 0xd8}) {
		t.Fatal(got)
	}
	words := f.flows[0]["4"].(map[string]any)["inputs"].(map[string]any)["text"]
	if words != "Mara, 30, photo: waving at a tram stop in a green coat." {
		t.Error(words)
	}
	if f.flows[0]["13"].(map[string]any)["inputs"].(map[string]any)["image"] == "" || f.asked[0]["repeat_penalty"] != 1.05 {
		t.Error("face or word picking")
	}
	if left := f.box(t, got[0].Seq, 1); len(left) != 1 || left[0].Kind != "photo" {
		t.Error("the reply was kept", left)
	}
}

func TestWritesAheadAndTakesItBack(t *testing.T) {
	n := 0
	f := start(t, func(map[string]any) string { n++; return fmt.Sprintf("Message %d", n) })
	a := Ahead{Companion: "mara", Name: "Mara", System: "s", Talk: "User: hi", Slots: []Slot{{ID: "slot-1", Ask: "Write one."}, {ID: "slot-2", Ask: "Write another."}}}
	f.ask(t, "POST", "/pc/ahead", a)
	if got := f.box(t, 0, 2); len(got) != 2 || got[0].Job != "slot-1" || got[1].Text != "Message 2" {
		t.Fatal(got)
	}
	second := f.asked[1]["messages"].([]any)[1].(map[string]any)["content"].(string)
	if !strings.Contains(second, "Message 1") {
		t.Error(second)
	}
	f.ask(t, "POST", "/pc/jobs", Request{ID: "job-0002", Companion: "mara", Messages: messages("s", "u")})
	if got := f.box(t, 0, 1); len(got) != 1 || got[0].Kind != "reply" {
		t.Error("old messages were kept", got)
	}
}

func TestToolsWakeThePhone(t *testing.T) {
	f := start(t, func(map[string]any) string { return "CALL web_search" })
	f.ask(t, "POST", "/pc/jobs", Request{ID: "job-0003", Chat: "c", Messages: messages("s", "u")})
	if got := f.box(t, 0, 1); len(got) != 1 || got[0].Kind != "calls" || got[0].Job != "job-0003" {
		t.Fatal(got)
	}
	// opened again, it gets the call from the beginning
	if _, b := f.ask(t, "GET", "/pc/jobs/job-0003?from=0", nil); !strings.Contains(string(b), "web_search") {
		t.Error(string(b))
	}
}

func TestSideQuestionsAreAnsweredWithoutThinking(t *testing.T) {
	f := start(t, func(map[string]any) string { return "Hi" })
	for _, q := range []map[string]any{{}, {"chat_template_kwargs": map[string]any{"enable_thinking": false}}} {
		q["messages"], q["stream"] = messages("s", "u"), true
		if c, b := f.ask(t, "POST", "/v1/chat/completions", q); c != 200 || !strings.Contains(string(b), "Hi") {
			t.Fatal(c, string(b))
		}
		got := f.asked[len(f.asked)-1]
		if k, _ := got["chat_template_kwargs"].(map[string]any); k["enable_thinking"] != false || got["reasoning_effort"] != "none" {
			t.Error(got)
		}
	}
	f.ask(t, "POST", "/v1/chat/completions", map[string]any{"messages": messages("s", "u"), "stream": true, "reasoning_effort": "high"})
	if got := f.asked[len(f.asked)-1]; got["chat_template_kwargs"] != nil {
		t.Error("thinking was wanted", got)
	}
}

func TestPhotosAreDressedAdults(t *testing.T) {
	for _, bad := range []string{"in lingerie", "a nude", "a sexy pose", "topless at the beach", "a 16 year old", "a schoolgirl", "a teenager at home"} {
		if mayDraw(bad) {
			t.Error(bad)
		}
	}
	for _, ok := range []string{"at the gym, red jacket", "a 30-year-old at a cafe", "evening dress, dinner table", "cooking pasta"} {
		if !mayDraw(ok) {
			t.Error(ok)
		}
	}
	p := Photo{Prompt: "Mara: {scene}", Fallback: "at a cafe"}
	full := Photo{Prompt: "Mara. {scene} End.", Fallback: "at a cafe", Frame: "A friend took it.", Outfit: "She is wearing a coat.", Light: "It is evening.", They: "she", Them: "her", Their: "her", Are: "is"}
	for said, want := range map[string]string{
		"selfie on the balcony, grey jumper": "Mara. A friend took it. On the balcony, grey jumper. It is evening. End.",
		"élan in the morning sun.":           "Mara. A friend took it. Élan in the morning sun. She is wearing a coat. End.",
		"a selfie":                           "Mara. at a cafe End.",
		"naked":                              "Mara. at a cafe End.",
		"I'm in my kitchen, I hold a mug. the lamp is behind me": "Mara. A friend took it. She is in her kitchen, she holds a mug. The lamp is behind her. She is wearing a coat. End.",
	} {
		if got := full.words(said); got != want {
			t.Errorf("%q: %q", said, got)
		}
	}
	if p.words("naked in bed") != "Mara: at a cafe" {
		t.Error(p.words("naked in bed"))
	}
}

func TestDownloadGoesOnAndIsChecked(t *testing.T) {
	data := bytes.Repeat([]byte("model"), 100_000)
	sum := sha256.Sum256(data)
	broke := false
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !broke { // the first time it stops halfway
			broke = true
			w.Header().Set("Content-Length", fmt.Sprint(len(data)))
			_, _ = w.Write(data[:len(data)/2])
			panic(http.ErrAbortHandler)
		}
		http.ServeContent(w, r, "m", time.Time{}, bytes.NewReader(data))
	}))
	defer s.Close()
	to := filepath.Join(t.TempDir(), "m.gguf")
	if err := newGetter().fetch(context.Background(), "m", s.URL, to, hex.EncodeToString(sum[:])); err != nil {
		t.Fatal(err)
	}
	if b, _ := os.ReadFile(to); !bytes.Equal(b, data) {
		t.Error("not the same file")
	}
	g := newGetter()
	if g.fetch(context.Background(), "m", s.URL, to+"2", strings.Repeat("0", 64)) == nil || g.list()[0].Problem == "" {
		t.Error("a damaged file was taken")
	}
}

func TestStrataIsFoundUsedAndMakesRoom(t *testing.T) {
	f := start(t, func(map[string]any) string { return "from Ollama" })
	var mu sync.Mutex
	is, unloaded := "something else", ""
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		switch r.URL.Path {
		case "/health":
			fmt.Fprintf(w, `{"status":"ok","loaded":true,"service":%q}`, is)
		case "/v1/models":
			_, _ = io.WriteString(w, `{"data":[{"id":"qwen4","architecture":{"output_modalities":["text"]}},{"id":"other-name","alias_of":"qwen4"},{"id":"pictures","architecture":{"output_modalities":["image"]}}]}`)
		case "/unload":
			unloaded = r.Method + " " + r.Header.Get("Content-Type")
			_, _ = io.WriteString(w, `{"status":"unloaded"}`)
		case "/v1/chat/completions":
			_, _ = io.WriteString(w, "data: {\"choices\":[{\"delta\":{\"content\":\"from Strata\"}}]}\n\ndata: [DONE]\n\n")
		}
	}))
	defer srv.Close()
	strata = srv.URL + "/v1"
	b, ctx := f.app.brain, context.Background()
	names := func() (out []string) {
		for _, c := range b.look(ctx) {
			out = append(out, c.ID)
		}
		return
	}
	if got := names(); !slices.Equal(got, []string{"ollama:small"}) {
		t.Fatal("another program on Strata's port was taken for it: ", got)
	}
	mu.Lock()
	is = "strata"
	mu.Unlock()
	if got := names(); !slices.Equal(got, []string{"ollama:small", "strata:qwen4"}) {
		t.Fatal(got)
	}
	b.use("strata:qwen4")
	if !b.ready(ctx) {
		t.Fatal("not ready")
	}
	said := ""
	if _, err := b.stream(ctx, Ask{Messages: []json.RawMessage{json.RawMessage(`{"role":"user","content":"hi"}`)}}, func(s string) { said += s }); err != nil || said != "from Strata" {
		t.Fatal(said, err)
	}
	b.makeRoom(ctx)()
	mu.Lock()
	defer mu.Unlock()
	if unloaded != "POST application/json" {
		t.Fatal("the graphics card wasn't freed: ", unloaded)
	}
}
