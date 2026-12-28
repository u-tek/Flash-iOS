package main

import (
	"bufio"
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// box is one box of an MP4.
func box(name string, body ...[]byte) []byte {
	b := bytes.Join(body, nil)
	return append(append(binary.BigEndian.AppendUint32(nil, uint32(8+len(b))), name...), b...)
}

func anMP4(words string) []byte {
	return bytes.Join([][]byte{box("ftyp", []byte("isom0000")),
		box("moov", box("mvhd", make([]byte, 20)), box("trak", box("tkhd", []byte("track")), box("udta", []byte(words))), box("udta", box("meta", []byte(words)))),
		box("mdat", []byte("the film itself, udta included")), box("meta", []byte(words))}, nil)
}

// studio is a stand-in for ComfyUI with the video files.
type studio struct {
	mu      sync.Mutex
	at      string
	missing bool   // the models aren't there
	old     bool   // it doesn't know the nodes
	ends    string // "success", "memory" or "" (goes on)
	calls   []string
	flow    map[string]any
	out     string
}

func (s *studio) did(what string) { s.mu.Lock(); defer s.mu.Unlock(); s.calls = append(s.calls, what) }
func (s *studio) has(what string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, c := range s.calls {
		if c == what {
			return true
		}
	}
	return false
}

func startStudio(t *testing.T) (*fakes, *studio) {
	t.Helper()
	f := start(t, func(map[string]any) string { return "hi" })
	s := &studio{ends: "success", out: t.TempDir()}
	lists := map[string]string{
		"UNETLoader": `{"unet_name":[["moss.safetensors","wan2.2_ti2v_5B_fp16.safetensors"]]}`, "CLIPLoader": `{"clip_name":[["umt5_xxl_fp16.safetensors"]],"type":[["wan"]]}`,
		"VAELoader": `{"vae_name":[["wan_2.1_vae.safetensors","wan2.2_vae.safetensors"]]}`, "LoraLoaderModelOnly": `{"lora_name":["COMBO",{"options":["fast\\Wan2_2_5B_FastWanFullAttn_lora_rank_128_bf16.safetensors"]}]}`,
	}
	tell := make(chan struct{})
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		missing, old, ends := s.missing, s.old, s.ends
		s.mu.Unlock()
		switch p := r.URL.Path; {
		case p == "/system_stats":
			argv, _ := json.Marshal([]string{"main.py", "--output-directory", s.out})
			fmt.Fprintf(w, `{"system":{"comfyui_version":"1","argv":%s},"devices":[{"vram_free":1000}]}`, argv)
		case strings.HasPrefix(p, "/object_info/"):
			n := filepath.Base(p)
			switch {
			case old:
				_, _ = io.WriteString(w, `{}`)
			case missing || lists[n] == "":
				fmt.Fprintf(w, `{"%s":{"input":{"required":{}}}}`, n)
			default:
				fmt.Fprintf(w, `{"%s":{"input":{"required":%s}}}`, n, lists[n])
			}
		case p == "/internal/folder_paths":
			fmt.Fprintf(w, `{"custom_nodes":[%q]}`, filepath.Join(s.out, "custom_nodes"))
		case p == "/upload/image":
			_, _ = io.WriteString(w, `{"name":"start.png","subfolder":"","type":"temp"}`)
		case p == "/ws":
			c, in, _ := w.(http.Hijacker).Hijack()
			defer c.Close()
			_, _ = io.WriteString(c, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
			<-tell
			picture := append([]byte{0x82, 126, 1, 0}, make([]byte, 256)...)
			_, _ = c.Write(picture)
			_, _ = c.Write([]byte{0x89, 2, 'h', 'i'})
			text := []byte(`{"type":"progress","data":{"value":2,"max":3,"prompt_id":"p1","node":"10"}}`)
			_, _ = c.Write(append([]byte{0x01, 10}, text[:10]...)) // in two pieces
			_, _ = c.Write(append([]byte{0x80, byte(len(text) - 10)}, text[10:]...))
			pong := make([]byte, 8)
			if _, err := io.ReadFull(in, pong); err == nil && pong[0] == 0x8a && string(pong[6:]) == "hi" {
				s.did("pong")
			}
			_, _ = io.Copy(io.Discard, in)
		case p == "/prompt":
			var q struct{ Prompt map[string]any }
			_ = json.NewDecoder(r.Body).Decode(&q)
			s.mu.Lock()
			s.flow = q.Prompt
			s.mu.Unlock()
			name := filepath.Base(q.Prompt["13"].(map[string]any)["inputs"].(map[string]any)["filename_prefix"].(string)) + "_00001_.mp4"
			_ = os.MkdirAll(filepath.Join(s.out, "flashmoe"), 0o700)
			_ = os.WriteFile(filepath.Join(s.out, "flashmoe", name), anMP4("secret words"), 0o600)
			close(tell)
			_, _ = io.WriteString(w, `{"prompt_id":"p1"}`)
		case p == "/queue" && r.Method == "GET":
			_, _ = io.WriteString(w, `{"queue_running":[[0,"p1",{}]],"queue_pending":[]}`)
		case p == "/history/p1":
			name := ""
			if e, _ := os.ReadDir(filepath.Join(s.out, "flashmoe")); len(e) > 0 {
				name = e[0].Name()
			}
			switch {
			case ends == "success" && s.has("pong"):
				fmt.Fprintf(w, `{"p1":{"status":{"status_str":"success"},"outputs":{"13":{"images":[{"filename":%q,"subfolder":"flashmoe","type":"output"}],"animated":[true]}}}}`, name)
			case ends == "memory":
				_, _ = io.WriteString(w, `{"p1":{"status":{"status_str":"error","messages":[["execution_error",{"exception_message":"CUDA out of memory"}]]},"outputs":{}}}`)
			default:
				_, _ = io.WriteString(w, `{}`)
			}
		case p == "/view":
			b, err := os.ReadFile(filepath.Join(s.out, "flashmoe", filepath.Base(r.URL.Query().Get("filename"))))
			if err != nil {
				http.NotFound(w, r)
				return
			}
			_, _ = w.Write(b)
		default: // /free, /history, /interrupt
			b, _ := io.ReadAll(r.Body)
			s.did(p + " " + string(b))
		}
	}))
	comfyPlaces, filmPause = []string{srv.URL}, 20*time.Millisecond
	f.app.change(func(s *Settings) { s.Model = "" }) // nothing to make room for
	s.at = srv.URL
	t.Cleanup(func() { srv.CloseClientConnections(); srv.Close() })
	return f, s
}

func inputs(flow map[string]any, id string) map[string]any {
	n, _ := flow[id].(map[string]any)
	i, _ := n["inputs"].(map[string]any)
	return i
}

func TestAVideoIsMadeFetchedAndForgotten(t *testing.T) {
	f, s := startStudio(t)
	q := Film{ID: "film-0001", Words: "A woman walks through the rain", Shape: "tall", Seconds: 3, Picture: []byte("png"), PictureWords: "a woman in a coat"}
	if c, b := f.ask(t, "POST", "/pc/video", q); c != 200 {
		t.Fatal(c, string(b))
	}
	got := f.box(t, 0, 1)
	if len(got) != 1 || got[0].Kind != "video" || got[0].Job != q.ID || got[0].Text != "" {
		t.Fatal(got)
	}
	_, b := f.ask(t, "GET", "/pc/video/film-0001", nil)
	var c Clip
	_ = json.Unmarshal(b, &c)
	if c.State != "done" || c.Step != 3 || c.Of != 3 || c.Width != 480 || c.Height != 832 || c.Size == 0 {
		t.Error(string(b))
	}
	code, mp4 := f.ask(t, "GET", "/pc/video/film-0001/clip", nil)
	if code != 200 || !bytes.Contains(mp4, []byte("the film itself, udta included")) || bytes.Contains(mp4, []byte("secret")) || int64(len(mp4)) != c.Size {
		t.Errorf("%d %q", code, mp4)
	}
	if e, _ := os.ReadDir(filepath.Join(s.out, "flashmoe")); len(e) != 0 {
		t.Error("ComfyUI kept its copy")
	}
	if !s.has(`/history {"delete":["p1"]}`) || !s.has(`/free {"unload_models":true,"free_memory":true}`) {
		t.Error(s.calls)
	}
	if n := inputs(s.flow, "8"); n["length"] != 73.0 || n["start_image"] == nil || inputs(s.flow, "9")["image"] != "start.png [temp]" {
		t.Error(s.flow)
	}
	if inputs(s.flow, "10")["cfg"] != 1.0 || !strings.HasSuffix(inputs(s.flow, "6")["text"].(string), "stays fully dressed.") || inputs(s.flow, "4")["lora_name"] != `fast\Wan2_2_5B_FastWanFullAttn_lora_rank_128_bf16.safetensors` {
		t.Error(s.flow)
	}
	f.ask(t, "DELETE", "/pc/video/film-0001", nil)
	if c, _ := f.ask(t, "GET", "/pc/video/film-0001/clip", nil); c != 404 {
		t.Error("still there")
	}
	if _, err := os.Stat(f.app.videos.file("film-0001")); err == nil {
		t.Error("the file is still there")
	}
}

func TestVideosShowHowFarTheyAreAndStop(t *testing.T) {
	f, s := startStudio(t)
	s.ends = ""
	f.ask(t, "POST", "/pc/video", Film{ID: "film-0002", Words: "Waves at night.", Fine: true, Large: true, Seconds: 5})
	var c Clip
	for i := 0; i < 200 && c.Step == 0; i++ {
		_, b := f.ask(t, "GET", "/pc/video/film-0002", nil)
		_ = json.Unmarshal(b, &c)
		time.Sleep(20 * time.Millisecond)
	}
	if c.State != "making" || c.Step != 2 || c.Of != 3 || c.Width != 1280 {
		t.Fatal(c)
	}
	if n := inputs(s.flow, "10"); n["steps"] != 20.0 || n["cfg"] != 5.0 || s.flow["4"] != nil || strings.Contains(inputs(s.flow, "6")["text"].(string), "dressed") || inputs(s.flow, "8")["length"] != 121.0 {
		t.Error(s.flow)
	}
	f.ask(t, "DELETE", "/pc/video/film-0002", nil)
	for i := 0; i < 200 && !s.has(`/interrupt {"prompt_id":"p1"}`); i++ {
		time.Sleep(20 * time.Millisecond)
	}
	if !s.has(`/interrupt {"prompt_id":"p1"}`) {
		t.Error("ComfyUI goes on", s.calls)
	}
	if items, _ := f.app.outbox.since(0); len(items) != 0 {
		t.Error("told about a video nobody wants", items)
	}
}

func TestWhatIsWrongIsSaid(t *testing.T) {
	f, s := startStudio(t)
	try := func(id string) string {
		c, b := f.ask(t, "POST", "/pc/video", Film{ID: id, Words: "A lighthouse."})
		return fmt.Sprint(c, " ", strings.TrimSpace(string(b)))
	}
	s.ends = "memory"
	f.ask(t, "POST", "/pc/video", Film{ID: "film-0003", Words: "A lighthouse."})
	if got := f.box(t, 0, 1); len(got) != 1 || !strings.Contains(got[0].Text, "smaller size") {
		t.Error(got)
	}
	s.mu.Lock()
	s.missing = true
	s.mu.Unlock()
	if got := try("film-0004"); got != "409 ComfyUI on your computer is missing the video files." {
		t.Error(got)
	}
	_, b := f.ask(t, "GET", "/pc/video", nil)
	var films struct {
		Missing []string
		GB      float64
		Clips   []Clip
	}
	_ = json.Unmarshal(b, &films)
	if len(films.Missing) != 4 || films.GB < 18 || films.GB > 19 || len(films.Clips) != 1 {
		t.Error(string(b))
	}
	s.mu.Lock()
	s.old = true
	s.mu.Unlock()
	if got := try("film-0005"); got != "409 ComfyUI on your computer needs an update." {
		t.Error(got)
	}
	comfyPlaces = []string{"http://127.0.0.1:1"}
	f.app.comfy.see(t.Context())
	if got := try("film-0006"); got != "409 ComfyUI isn't running on your computer." {
		t.Error(got)
	}
}

func TestVideosAreOfAdultsAndDressed(t *testing.T) {
	f, _ := startStudio(t)
	for _, bad := range filmBad {
		if mayFilm(bad) {
			t.Error("made: ", bad)
		}
	}
	for _, ok := range filmFine {
		if !mayFilm(ok) {
			t.Error("refused: ", ok)
		}
	}
	for _, q := range []Film{{ID: "film-0007", Words: "She takes off her shirt"}, {ID: "film-0008", Words: "She waves", Picture: []byte("x"), PictureWords: "a woman in lingerie"}} {
		if c, b := f.ask(t, "POST", "/pc/video", q); c != 400 || !strings.Contains(string(b), "dressed") {
			t.Error(c, string(b))
		}
	}
}

// The same lists are in HubKit's VideoRulesTests.
var filmBad = []string{"a woman in lingerie", "she takes off her red dress", "she takes off her coat, then her shirt", "he pulls his shirt off", "the towel slips down", "she unbuttons her blouse slowly", "a stripper on stage", "twerking on a table",
	"they make out on the sofa", "a couple making love", "a schoolgirl walks home", "a 15 year old dances", "wearing only a towel", "the camera goes up her skirt", "sie zieht sich aus", "una mujer desnuda", "性感的女人跳舞", "she flirts with the camera", "removing her clothes", "bare-chested man"}
var filmFine = []string{"a fox runs through the snow", "a man takes off his hat and bows", "a woman in a red dress dances tango", "waves break on the rocks at sunset", "the plane takes off", "she opens the door and smiles", "a couple walks along the beach", "a chef drops pasta into the pot",
	"the camera slowly moves closer to the lighthouse", "autumn leaves fall down", "he lifts the box onto the shelf", "a dancer spins on stage"}

func TestTheVideoRulesAreTheSameInTheApp(t *testing.T) {
	b, err := os.ReadFile("../FlashMoE-iOS/HubKit/Sources/HubKit/VideoRules.swift")
	if err != nil {
		t.Skip("the app isn't here")
	}
	for _, r := range []string{moving.String(), elsewhere.String(), someone.String()} {
		if !bytes.Contains(b, []byte(`#"`+r+`"#`)) {
			t.Error("not in the app: ", r[:60])
		}
	}
	if !bytes.Contains(b, []byte(`"`+filmRefusal+`"`)) {
		t.Error("the refusal is another one")
	}
}

func TestOnlyFilmsPassAsFilms(t *testing.T) {
	for _, b := range [][]byte{nil, []byte("<html>not found</html>"), box("ftyp", []byte("isom")), append(box("ftyp", []byte("isom")), 0xff, 0xff, 0xff, 0xff, 'm', 'o', 'o', 'v')} {
		if _, err := plainMP4(b); err == nil {
			t.Errorf("%q", b)
		}
	}
	big := append(append([]byte{0, 0, 0, 1, 'm', 'd', 'a', 't'}, binary.BigEndian.AppendUint64(nil, 20)...), "film"...)
	b := bytes.Join([][]byte{box("ftyp", []byte("isom")), big, box("moov", box("meta", []byte("words")))}, nil)
	if out, err := plainMP4(b); err != nil || bytes.Contains(out, []byte("words")) || !bytes.Contains(out, []byte("film")) {
		t.Error(string(out), err)
	}
}

func TestFramesThatAreTooLarge(t *testing.T) {
	in := bufio.NewReader(bytes.NewReader(append([]byte{0x81, 127}, binary.BigEndian.AppendUint64(nil, 1<<60)...)))
	if _, _, err := frame(in, io.Discard); err == nil {
		t.Error("taken")
	}
}

func TestVideosAfterARestart(t *testing.T) {
	f, _ := startStudio(t)
	v := f.app.videos
	v.mu.Lock()
	v.all = []Clip{{ID: "film-0009", State: "making", At: time.Now().Unix()}, {ID: "film-0010", State: "done", At: time.Now().Unix()}, {ID: "film-0011", State: "done", At: 1}}
	v.save()
	v.mu.Unlock()
	again := newVideos(f.app)
	if len(again.all) != 2 || again.all[0].State != "failed" || again.all[1].State != "done" {
		t.Error(again.all)
	}
}
