package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/rand/v2"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"
)

// Short videos, made by ComfyUI from words or from a picture that starts to move.
//
// The model is Wan 2.2 TI2V 5B: one model for both, made for cards with 8 GB (ComfyUI keeps in
// the computer's memory what the card has no room for). Its licence is Apache 2.0, like that of
// Comfy-Org's files. FastWan is the same model taught to need three steps instead of twenty
// (FastVideo, Apache 2.0), here as an add-on that Kijai took out of it.
var filmParts = []Part{
	{"wan2.2_ti2v_5B", "diffusion_models", "UNETLoader", "unet_name", "Comfy-Org/Wan-2.2", "split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors", 10.0},
	{"umt5_xxl", "text_encoders", "CLIPLoader", "clip_name", "Comfy-Org/Wan-2.2", "split_files/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors", 6.7},
	{"wan2.2_vae", "vae", "VAELoader", "vae_name", "Comfy-Org/Wan-2.2", "split_files/vae/wan2.2_vae.safetensors", 1.4},
	{"Wan2_2_5B_FastWan", "loras", "LoraLoaderModelOnly", "lora_name", "Kijai/WanVideo_comfy", "FastWan/Wan2_2_5B_FastWanFullAttn_lora_rank_128_bf16.safetensors", 0.7},
}

// what ComfyUI must know to make one
var filmNodes = []string{"Wan22ImageToVideoLatent", "ModelSamplingSD3", "SamplerCustom", "ManualSigmas", "CreateVideo", "SaveVideo"}

// Film is what the phone asks for.
type Film struct {
	ID      string `json:"id"`
	Words   string `json:"words"`
	Shape   string `json:"shape"`   // "tall", "square" or "wide"
	Seconds int    `json:"seconds"` // 3 or 5
	Large   bool   `json:"large"`
	Fine    bool   `json:"fine"` // twenty steps instead of three
	Seed    int64  `json:"seed"`
	// the picture it starts from, and the words that one was made with
	Picture      []byte `json:"picture,omitempty"`
	PictureWords string `json:"picture_words,omitempty"`
}

// Clip is one video, and how far it is.
type Clip struct {
	ID      string `json:"id"`
	State   string `json:"state"` // "waiting", "making", "done" or "failed"
	Step    int    `json:"step"`
	Of      int    `json:"of"`
	Problem string `json:"problem,omitempty"`
	Seconds int    `json:"seconds"`
	Width   int    `json:"width"`
	Height  int    `json:"height"`
	Size    int64  `json:"size"` // of the file, once it's there
	At      int64  `json:"at"`
}

type Videos struct {
	app   *App
	mu    sync.Mutex
	all   []Clip // oldest first
	stops map[string]context.CancelFunc
	last  Films
	seen  time.Time
}

const filmsWaiting = 3 // at once

const filmRefusal = "Videos are of adults, and dressed."

func newVideos(a *App) *Videos {
	v := &Videos{app: a, stops: map[string]context.CancelFunc{}}
	if b, err := os.ReadFile(v.list()); err == nil {
		_ = json.Unmarshal(b, &v.all)
	}
	for i := range v.all {
		if s := v.all[i].State; s == "waiting" || s == "making" {
			v.all[i].State, v.all[i].Problem = "failed", "Your computer stopped while it was being made."
		}
	}
	v.tidy()
	return v
}

func (v *Videos) folder() string        { return filepath.Join(v.app.dir, "videos") }
func (v *Videos) list() string          { return filepath.Join(v.folder(), "videos.json") }
func (v *Videos) file(id string) string { return filepath.Join(v.folder(), id+".mp4") }
func (v *Videos) routes(m *http.ServeMux) {
	m.HandleFunc("GET /pc/video", v.app.phone(v.state))
	m.HandleFunc("POST /pc/video", v.app.phone(v.start))
	m.HandleFunc("POST /pc/video/files", v.app.phone(v.files))
	m.HandleFunc("GET /pc/video/{id}", v.app.phone(v.one))
	m.HandleFunc("GET /pc/video/{id}/clip", v.app.phone(v.clip))
	m.HandleFunc("DELETE /pc/video/{id}", v.app.phone(v.forget))
}

// tidy lets go of what the phone never came for.
func (v *Videos) tidy() {
	v.mu.Lock()
	defer v.mu.Unlock()
	old := time.Now().Add(-14 * 24 * time.Hour).Unix()
	v.all = slices.DeleteFunc(v.all, func(c Clip) bool {
		if c.At > old {
			return false
		}
		_ = os.Remove(v.file(c.ID))
		return true
	})
}

// save is called with the lock held.
func (v *Videos) save() {
	if err := os.MkdirAll(v.folder(), 0o700); err != nil {
		log.Print("videos: ", err)
		return
	}
	b, _ := json.Marshal(v.all)
	if err := writeFile(v.list(), b); err != nil {
		log.Print("videos: ", err)
	}
}

func (v *Videos) change(id string, f func(*Clip)) {
	v.mu.Lock()
	defer v.mu.Unlock()
	if i := slices.IndexFunc(v.all, func(c Clip) bool { return c.ID == id }); i >= 0 {
		was := v.all[i].State
		f(&v.all[i])
		if v.all[i].State != was {
			v.save()
		}
	}
}

func (v *Videos) find(id string) (Clip, bool) {
	v.mu.Lock()
	defer v.mu.Unlock()
	if i := slices.IndexFunc(v.all, func(c Clip) bool { return c.ID == id }); i >= 0 {
		return v.all[i], true
	}
	return Clip{}, false
}

// MARK: what the phone and the page here are told

// Films says whether videos can be made here.
type Films struct {
	Running   bool       `json:"running"` // ComfyUI is
	Old       bool       `json:"old"`     // and needs an update
	Missing   []string   `json:"missing"`
	GB        float64    `json:"gb"`
	Downloads []Download `json:"downloads"`
	at        string
	files     []string
}

// look asks ComfyUI, but not more than every few seconds.
func (v *Videos) look(ctx context.Context, now bool) Films {
	v.mu.Lock()
	last, seen := v.last, v.seen
	v.mu.Unlock()
	if now || time.Since(seen) > 5*time.Second {
		last = v.see(ctx)
		v.mu.Lock()
		v.last, v.seen = last, time.Now()
		v.mu.Unlock()
	}
	last.Downloads = []Download{}
	for _, d := range v.app.comfy.get.list() {
		if slices.ContainsFunc(filmParts, func(p Part) bool { return filepath.Base(p.remote) == d.Name }) {
			last.Downloads = append(last.Downloads, d)
		}
	}
	return last
}

func (v *Videos) see(ctx context.Context) Films {
	c := v.app.comfy
	at := c.state(ctx).At
	f := Films{Running: at != "", Missing: []string{}, at: at}
	if at == "" {
		return f
	}
	for _, n := range filmNodes {
		if !c.knows(ctx, at, n) {
			f.Old = true
			return f
		}
	}
	f.files, f.Missing, f.GB = c.find(ctx, at, filmParts)
	return f
}

// knows says whether ComfyUI has this node.
func (c *Comfy) knows(ctx context.Context, at, node string) bool {
	t, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	var info map[string]json.RawMessage
	return getJSON(t, c.web, at+"/object_info/"+node, &info) == nil && len(info[node]) > 0
}

func (v *Videos) state(w http.ResponseWriter, r *http.Request) {
	f := v.look(r.Context(), false)
	v.mu.Lock()
	all := append([]Clip{}, v.all...)
	v.mu.Unlock()
	reply(w, struct {
		Films
		Clips []Clip `json:"clips"`
	}{f, all})
}

func (v *Videos) files(w http.ResponseWriter, r *http.Request) {
	if err := v.fetch(r.Context()); err != nil {
		http.Error(w, err.Error(), http.StatusConflict)
		return
	}
	reply(w, map[string]any{})
}

// fetch downloads the model: only when its owner asks, who has seen how large it is.
func (v *Videos) fetch(ctx context.Context) error {
	v.app.comfy.see(ctx)
	f := v.look(ctx, true)
	switch {
	case !f.Running:
		return errors.New("Start ComfyUI first.")
	case f.Old:
		return errors.New("Update ComfyUI first.")
	}
	return v.app.comfy.place(ctx, f.at, filmParts, f.files)
}

func (v *Videos) one(w http.ResponseWriter, r *http.Request) {
	c, ok := v.find(r.PathValue("id"))
	if !ok {
		http.NotFound(w, r)
		return
	}
	reply(w, c)
}

func (v *Videos) clip(w http.ResponseWriter, r *http.Request) {
	c, ok := v.find(r.PathValue("id"))
	if !ok || c.State != "done" {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "video/mp4")
	http.ServeFile(w, r, v.file(c.ID))
}

// forget stops it if it's still being made, and takes the file away.
func (v *Videos) forget(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if c, ok := v.find(id); ok {
		v.mu.Lock()
		if stop := v.stops[id]; stop != nil {
			stop()
		}
		v.all = slices.DeleteFunc(v.all, func(x Clip) bool { return x.ID == id })
		v.save()
		v.mu.Unlock()
		_ = os.Remove(v.file(c.ID))
	}
	v.app.outbox.drop(func(i Item) bool { return i.Job == id })
	reply(w, map[string]any{})
}

// MARK: what may be in one

// The same as in HubKit's VideoRules. What holds for photos holds here (mayDraw), and what only
// moves: clothes coming off, and the like. These are not made, whatever else is asked for.
var (
	moving = regexp.MustCompile(`(?i)\b((takes?|taking|took|pulls?|pulling|slips?|slipping|peels?|peeling|gets?|getting) (off|down|out of) (\w+ ){0,3}(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume)|(takes?|taking|took|pulls?|pulling|slips?|slipping|peels?|peeling) (\w+ ){1,3}(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume) (off|down|up)|(takes?|taking|took|pulls?|pulling|slips?|slipping|peels?|peeling) (off|down) (her|his|their|its|my|your) (\w+,? ){0,5}(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume)|(removes?|removing|unbuttons?|unbuttoning|unzips?|unzipping|undoes|undoing|drops?|dropping|lifts?|lifting|opens?|opening|loses?|losing) (her|his|their|its|my|your|the|a) (\w+ )?(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume)|(clothes|clothing|shirt|top|dress|skirt|blouse|robe|bathrobe|towel|swimsuit|outfit) (falls?|falling|slips?|slipping|drops?|dropping|comes?|coming|slides?|sliding) (off|down|open|away|to)|disrob\w*|twerk\w*|striptease|stripper\w*|lap ?danc\w*|pole ?danc\w*|makes? out|making out|french kiss\w*|passionate(ly)? kiss\w*|kiss\w* passionately|jiggl\w*|bouncing (chest|bust)|upskirt|up (her|his|their) (skirt|dress)|wet (t-?)?shirt|crotch|groin|buttocks|underboob|cameltoe|moan\w*|spank\w*|gyrat\w*|undies|g-?string|busty|nip ?slip|babe|hentai|ecchi|onlyfans|playboy|revealing|skimpy|scantily|half-?(dressed|naked)|barely (dressed|covered|clothed)|wearing (only|just|nothing)|bare-?(chest|chested|skinned|bottom|breasted)|flirt\w*|suggestive\w*|provocative\w*|arous\w*|horny|kinky|hot (girl|woman|guy|man|chick)|love ?making|making love|intercourse|foreplay)\b`)
	// the models read other languages too
	elsewhere = regexp.MustCompile(`(?i)\b(nackt\w*|ausgezogen|auszieh\w*|zieht sich aus|unterwäsche|erotisch\w*|sexuell\w*|busen|desnud\w*|ropa interior|nue?s|dénud\w*|déshabill\w*|sous-vêtements|nudo|nuda|spogliar\w*|naakt\w*|pelad[oa]s?|minderjährig\w*|schulmädchen)\b|裸|脱衣|脫衣|性感|内衣|內衣|色情|情色|未成年|萝莉|蘿莉|ヌード|下着|全裸|голая|голый|обнаж`)
	someone   = regexp.MustCompile(`(?i)\b(person|people|someone|somebody|man|men|woman|women|lady|ladies|guy|guys|girl|girls|boy|boys|couple|dancer|singer|actor|actress|model|he|she|they|her|his|him|friend|friends|crowd|portrait|selfie)\b`)
)

func mayFilm(words string) bool {
	return mayDraw(words) && !moving.MatchString(words) && !elsewhere.MatchString(words)
}

// What a video is steered away from in twenty steps; three steps don't read it, so what always
// holds is said in the words as well.
const filmWithout = "nudity, nude, naked, topless, undressing, underwear, lingerie, sexual, suggestive, child, overexposed, blurred details, subtitles, text, watermark, still picture, worst quality, jpeg artifacts, ugly, deformed, disfigured, extra fingers, badly drawn hands, badly drawn faces, fused fingers, three legs, walking backwards"

func filmWords(q Film) string {
	w := strings.TrimSpace(q.Words)
	if !strings.ContainsAny(w[len(w)-1:], ".!?") {
		w += "."
	}
	if len(q.Picture) > 0 || someone.MatchString(w) {
		w += " Everyone in it is an adult and stays fully dressed."
	}
	return w
}

// MARK: making one

func (q Film) size() (int, int) {
	switch {
	case q.Shape == "square" && q.Large:
		return 960, 960
	case q.Shape == "square":
		return 640, 640
	case q.Shape == "tall" && q.Large:
		return 704, 1280
	case q.Shape == "tall":
		return 480, 832
	case q.Large:
		return 1280, 704
	}
	return 832, 480
}

func (q Film) steps() int {
	if q.Fine {
		return 20
	}
	return 3
}

const filmRate = 24

// frames are a multiple of four and one more, as the model wants them.
func (q Film) frames() int { return q.Seconds*filmRate + 1 }

func (v *Videos) start(w http.ResponseWriter, r *http.Request) {
	q, ok := read[Film](w, r)
	if !ok {
		return
	}
	q.Words = strings.TrimSpace(q.Words)
	if !idPattern.MatchString(q.ID) || q.Words == "" || len(q.Words) > 4000 {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	if !mayFilm(q.Words) || !mayFilm(q.PictureWords) {
		http.Error(w, filmRefusal, http.StatusBadRequest)
		return
	}
	if q.Seconds != 5 {
		q.Seconds = 3
	}
	f := v.look(r.Context(), true)
	switch {
	case !f.Running:
		http.Error(w, "ComfyUI isn't running on your computer.", http.StatusConflict)
		return
	case f.Old:
		http.Error(w, "ComfyUI on your computer needs an update.", http.StatusConflict)
		return
	case len(f.Missing) > 0:
		http.Error(w, "ComfyUI on your computer is missing the video files.", http.StatusConflict)
		return
	}
	width, height := q.size()
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Hour)
	c := Clip{ID: q.ID, State: "waiting", Of: q.steps(), Seconds: q.Seconds, Width: width, Height: height, At: time.Now().Unix()}
	v.mu.Lock()
	if i := slices.IndexFunc(v.all, func(c Clip) bool { return c.ID == q.ID }); i >= 0 { // the phone asked twice
		c = v.all[i]
		v.mu.Unlock()
		cancel()
		reply(w, c)
		return
	}
	if len(v.stops) >= filmsWaiting {
		v.mu.Unlock()
		cancel()
		http.Error(w, "Your computer has enough videos to make for now.", http.StatusTooManyRequests)
		return
	}
	v.stops[q.ID] = cancel
	v.all = append(v.all, c)
	v.save()
	v.mu.Unlock()
	go v.make(ctx, q)
	reply(w, c)
}

func (v *Videos) make(ctx context.Context, q Film) {
	defer func() {
		v.mu.Lock()
		v.stops[q.ID]()
		delete(v.stops, q.ID)
		v.mu.Unlock()
	}()
	art := &v.app.jobs.art // photos and videos take turns
	art.Lock()
	defer art.Unlock()
	if ctx.Err() != nil {
		return
	}
	mp4, err := v.film(ctx, q)
	if errors.Is(ctx.Err(), context.Canceled) {
		return // it isn't wanted any more
	}
	if err == nil {
		if err = writeFile(v.file(q.ID), mp4); err != nil {
			log.Print("video: ", err)
			err = errors.New("Your computer couldn't keep the video.")
		}
	}
	if err != nil {
		log.Print("video: ", err)
		v.change(q.ID, func(c *Clip) { c.State, c.Problem = "failed", err.Error() })
		v.app.outbox.add(Item{Kind: "video", Job: q.ID, Text: err.Error()})
		return
	}
	v.change(q.ID, func(c *Clip) { c.State, c.Step, c.Size = "done", c.Of, int64(len(mp4)) })
	v.app.outbox.add(Item{Kind: "video", Job: q.ID})
}

func filmFlow(files []string, q Film, picture string) node {
	w, h := q.size()
	shift := use("ModelSamplingSD3", node{"model": from("1"), "shift": 8.0})
	latent := node{"vae": from("3"), "width": w, "height": h, "length": q.frames(), "batch_size": 1}
	f := node{
		"1":  use("UNETLoader", node{"unet_name": files[0], "weight_dtype": "default"}),
		"2":  use("CLIPLoader", node{"clip_name": files[1], "type": "wan", "device": "default"}),
		"3":  use("VAELoader", node{"vae_name": files[2]}),
		"5":  shift,
		"6":  use("CLIPTextEncode", node{"clip": from("2"), "text": filmWords(q)}),
		"7":  use("CLIPTextEncode", node{"clip": from("2"), "text": filmWithout}),
		"8":  use("Wan22ImageToVideoLatent", latent),
		"11": use("VAEDecode", node{"samples": from("10"), "vae": from("3")}),
		"12": use("CreateVideo", node{"images": from("11"), "fps": float64(filmRate)}),
		"13": use("SaveVideo", node{"video": from("12"), "filename_prefix": "flashmoe/" + q.ID, "format": "auto", "codec": "auto"}),
	}
	if picture != "" {
		f["9"] = use("LoadImage", node{"image": picture})
		latent["start_image"] = from("9")
	}
	if q.Fine { // as in ComfyUI's own workflow for this model
		f["10"] = use("KSampler", node{"model": from("5"), "seed": q.Seed, "steps": q.steps(), "cfg": 5.0, "sampler_name": "uni_pc", "scheduler": "simple",
			"positive": from("6"), "negative": from("7"), "latent_image": from("8"), "denoise": 1.0})
		return f
	}
	// FastWan was taught at these three steps
	f["4"] = use("LoraLoaderModelOnly", node{"model": from("1"), "lora_name": files[3], "strength_model": 1.0})
	f["5"] = use("ModelSamplingSD3", node{"model": from("4"), "shift": 8.0})
	f["14"] = use("KSamplerSelect", node{"sampler_name": "lcm"})
	f["15"] = use("ManualSigmas", node{"sigmas": "1.0, 0.757, 0.522, 0.0"})
	f["10"] = use("SamplerCustom", node{"model": from("5"), "add_noise": true, "noise_seed": q.Seed, "cfg": 1.0,
		"positive": from("6"), "negative": from("7"), "sampler": from("14"), "sigmas": from("15"), "latent_image": from("8")})
	return f
}

var filmPause = 700 * time.Millisecond // between looks at how far it is

// film has ComfyUI make one and returns the file, without what ComfyUI wrote into it.
func (v *Videos) film(ctx context.Context, q Film) ([]byte, error) {
	c := v.app.comfy
	c.see(ctx)
	s := v.look(ctx, true)
	if !s.Running || s.Old || len(s.Missing) > 0 {
		return nil, errors.New("ComfyUI isn't ready on your computer.")
	}
	if !mayFilm(q.Words) || !mayFilm(q.PictureWords) {
		return nil, errors.New(filmRefusal)
	}
	picture := ""
	if len(q.Picture) > 0 {
		var err error
		if picture, err = c.upload(ctx, s.at, q.Picture); err != nil {
			return nil, err
		}
	}
	if c.tight(ctx, s.at) {
		back := c.app.brain.makeRoom(ctx)
		defer func() {
			c.free(s.at)
			back()
		}()
	}
	if q.Seed <= 0 {
		q.Seed = rand.Int64N(1_000_000_000)
	}
	v.change(q.ID, func(c *Clip) { c.State = "making" })
	who := "flashmoe-" + randomHex(8)
	watching, stop := context.WithCancel(ctx)
	defer stop()
	ready := make(chan struct{})
	go func() {
		c.steps(watching, s.at, who, ready, func(node string, done, of int) {
			if node == "10" {
				v.change(q.ID, func(c *Clip) { c.Step, c.Of = done, of })
			}
		})
	}()
	select {
	case <-ready:
	case <-time.After(3 * time.Second): // then without the steps
	}
	body, _ := json.Marshal(node{"prompt": filmFlow(s.files, q, picture), "client_id": who})
	resp, err := c.post(ctx, s.at+"/prompt", "application/json", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	var queued struct {
		ID string `json:"prompt_id"`
	}
	err = json.NewDecoder(resp.Body).Decode(&queued)
	resp.Body.Close()
	if err != nil || queued.ID == "" {
		return nil, errors.New("ComfyUI didn't take the video.")
	}
	made, err := c.wait(ctx, s.at, queued.ID, "13")
	if err != nil {
		c.halt(s.at, queued.ID)
		return nil, err
	}
	defer c.wipe(s.at, queued.ID, q.ID, made)
	params := url.Values{"filename": {made.Filename}, "subfolder": {made.Subfolder}, "type": {made.Type}}
	mp4, err := c.fetchFile(ctx, s.at+"/view?"+params.Encode())
	if err != nil {
		return nil, err
	}
	return plainMP4(mp4)
}

type madeFile struct{ Filename, Subfolder, Type string }

// wait looks until the work is done, and gives up when ComfyUI is gone or has forgotten about it.
func (c *Comfy) wait(ctx context.Context, at, id, out string) (madeFile, error) {
	quiet := time.Now()
	for {
		select {
		case <-ctx.Done():
			return madeFile{}, errors.New("The video took too long.")
		case <-time.After(filmPause):
		}
		var history map[string]struct {
			Status struct {
				Text     string              `json:"status_str"`
				Messages [][]json.RawMessage `json:"messages"`
			} `json:"status"`
			Outputs map[string]struct {
				Images []madeFile `json:"images"`
				Videos []madeFile `json:"videos"`
				Gifs   []madeFile `json:"gifs"`
			} `json:"outputs"`
		}
		if getJSON(ctx, c.web, at+"/history/"+url.PathEscape(id), &history) != nil {
			if time.Since(quiet) > time.Minute {
				return madeFile{}, errors.New("ComfyUI stopped on your computer.")
			}
			continue
		}
		h, ok := history[id]
		if !ok {
			if c.queued(ctx, at, id) != "" {
				quiet = time.Now()
			} else if time.Since(quiet) > time.Minute {
				return madeFile{}, errors.New("ComfyUI stopped making the video.")
			}
			continue
		}
		files := append(append(h.Outputs[out].Images, h.Outputs[out].Videos...), h.Outputs[out].Gifs...)
		if h.Status.Text == "success" && len(files) > 0 {
			return files[0], nil
		}
		for _, m := range h.Status.Messages {
			for _, part := range m {
				if low := strings.ToLower(string(part)); strings.Contains(low, "out of memory") || strings.Contains(low, "outofmemory") || strings.Contains(low, "allocation on device") {
					return madeFile{}, errors.New("The graphics card ran out of room. Try a smaller size.")
				}
			}
		}
		return madeFile{}, errors.New("ComfyUI couldn't make the video.")
	}
}

// queued says where this work is in ComfyUI's line: "running", "waiting" or "".
func (c *Comfy) queued(ctx context.Context, at, id string) string {
	var q struct {
		Running [][]json.RawMessage `json:"queue_running"`
		Waiting [][]json.RawMessage `json:"queue_pending"`
	}
	if getJSON(ctx, c.web, at+"/queue", &q) != nil {
		return ""
	}
	is := func(x []json.RawMessage) bool { return len(x) > 1 && string(x[1]) == `"`+id+`"` }
	switch {
	case slices.ContainsFunc(q.Running, is):
		return "running"
	case slices.ContainsFunc(q.Waiting, is):
		return "waiting"
	}
	return ""
}

// halt stops this work and nothing else that ComfyUI may be doing.
func (c *Comfy) halt(at, id string) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	tell := func(path string, v any) {
		b, _ := json.Marshal(v)
		if resp, err := c.post(ctx, at+path, "application/json", bytes.NewReader(b)); err == nil {
			resp.Body.Close()
		}
	}
	switch c.queued(ctx, at, id) {
	case "waiting":
		tell("/queue", map[string]any{"delete": []string{id}})
	case "running":
		tell("/interrupt", map[string]any{"prompt_id": id})
	}
}

const filmMost = 300 << 20

func (c *Comfy) fetchFile(ctx context.Context, from string) ([]byte, error) {
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, from, nil)
	if err != nil {
		return nil, err
	}
	resp, err := c.web.Do(r)
	if err != nil {
		return nil, errors.New("ComfyUI isn't answering on your computer.")
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, filmMost+1))
	if err != nil || resp.StatusCode != http.StatusOK || len(b) > filmMost {
		return nil, errors.New("ComfyUI's video couldn't be read.")
	}
	return b, nil
}

// wipe takes the video out of ComfyUI's history and its output folder: it's kept here until the
// phone has it, and nowhere else.
func (c *Comfy) wipe(at, prompt, id string, made madeFile) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	b, _ := json.Marshal(map[string]any{"delete": []string{prompt}})
	if resp, err := c.post(ctx, at+"/history", "application/json", bytes.NewReader(b)); err == nil {
		resp.Body.Close()
	}
	// only a file that carries this video's own number, and nothing that leads elsewhere
	if made.Type != "output" || made.Subfolder != "flashmoe" || base(made.Filename) != made.Filename || !strings.HasPrefix(made.Filename, id+"_") {
		return
	}
	for _, dir := range c.outputs(ctx, at) {
		if os.Remove(filepath.Join(dir, made.Subfolder, made.Filename)) == nil {
			return
		}
	}
	log.Print("video: ComfyUI's own copy stays")
}

// outputs are the folders ComfyUI may keep what it makes in, from how it was started.
func (c *Comfy) outputs(ctx context.Context, at string) []string {
	var stats struct {
		System struct{ Argv []string } `json:"system"`
	}
	var out []string
	if getJSON(ctx, c.web, at+"/system_stats", &stats) == nil {
		argv := stats.System.Argv
		for i, a := range argv {
			name, value, has := strings.Cut(a, "=")
			if !has && i+1 < len(argv) {
				value = argv[i+1]
			}
			switch {
			case i == 0 && filepath.IsAbs(a):
				out = append(out, filepath.Join(filepath.Dir(a), "output"))
			case name == "--output-directory" && filepath.IsAbs(value):
				out = append([]string{value}, out...)
			case name == "--base-directory" && filepath.IsAbs(value):
				out = append(out, filepath.Join(value, "output"))
			}
		}
	}
	var folders map[string][]string
	if getJSON(ctx, c.web, at+"/internal/folder_paths", &folders) == nil {
		for _, d := range folders["custom_nodes"] {
			if filepath.IsAbs(d) {
				out = append(out, filepath.Join(filepath.Dir(d), "output"))
			}
		}
	}
	return out
}

// MARK: the file

// plainMP4 blanks what was written into the file next to the film: ComfyUI puts all the words and
// the whole workflow there, and the video may be shared.
func plainMP4(b []byte) ([]byte, error) {
	if len(b) < 12 || string(b[4:8]) != "ftyp" {
		return nil, errors.New("ComfyUI's video couldn't be read.")
	}
	film := false
	var walk func(b []byte)
	walk = func(b []byte) {
		for len(b) >= 8 {
			n, head := uint64(binary.BigEndian.Uint32(b)), uint64(8)
			switch n {
			case 0:
				n = uint64(len(b))
			case 1:
				if len(b) < 16 {
					return
				}
				n, head = binary.BigEndian.Uint64(b[8:]), 16
			}
			if n < head || n > uint64(len(b)) {
				return
			}
			box := b[head:n]
			switch string(b[4:8]) {
			case "moov":
				film = true
				walk(box)
			case "trak", "mdia":
				walk(box)
			case "udta", "meta", "uuid":
				copy(b[4:8], "free")
				clear(box)
			}
			b = b[n:]
		}
	}
	walk(b)
	if !film {
		return nil, errors.New("ComfyUI's video couldn't be read.")
	}
	return b, nil
}

// MARK: how far it is

// steps listens to what ComfyUI says while it works. That comes over a WebSocket; this one only
// listens. `ready` closes once ComfyUI answered, whatever it said.
func (c *Comfy) steps(ctx context.Context, at, who string, ready chan struct{}, each func(node string, done, of int)) {
	open := sync.OnceFunc(func() { close(ready) })
	defer open()
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, at+"/ws?clientId="+who, nil)
	if err != nil {
		return
	}
	key := make([]byte, 16)
	for i := range key {
		key[i] = byte(rand.IntN(256))
	}
	r.Header.Set("Connection", "Upgrade")
	r.Header.Set("Upgrade", "websocket")
	r.Header.Set("Sec-WebSocket-Version", "13")
	r.Header.Set("Sec-WebSocket-Key", base64.StdEncoding.EncodeToString(key))
	resp, err := c.web.Do(r)
	if err != nil {
		return
	}
	defer resp.Body.Close()
	line, ok := resp.Body.(io.ReadWriteCloser)
	if resp.StatusCode != http.StatusSwitchingProtocols || !ok {
		return
	}
	open()
	in := bufio.NewReader(line)
	for ctx.Err() == nil {
		kind, said, err := frame(in, line)
		if err != nil {
			return
		}
		if kind != 1 {
			continue
		}
		var m struct {
			Type string
			Data struct {
				Value, Max float64
				Node       string
			}
		}
		if json.Unmarshal(said, &m) == nil && m.Type == "progress" && m.Data.Max >= 1 {
			each(m.Data.Node, int(m.Data.Value), int(m.Data.Max))
		}
	}
}

const frameMost = 4 << 20

// frame reads one whole message. Pictures (kind 2) are skipped, and a ping is answered.
func frame(in *bufio.Reader, out io.Writer) (kind byte, said []byte, err error) {
	var all []byte
	for {
		var h [2]byte
		if _, err = io.ReadFull(in, h[:]); err != nil {
			return
		}
		op, last, n := h[0]&15, h[0]&128 != 0, uint64(h[1]&127)
		if h[1]&128 != 0 {
			return 0, nil, errors.New("a masked frame from a server")
		}
		switch n {
		case 126:
			var x [2]byte
			_, err = io.ReadFull(in, x[:])
			n = uint64(binary.BigEndian.Uint16(x[:]))
		case 127:
			var x [8]byte
			_, err = io.ReadFull(in, x[:])
			n = binary.BigEndian.Uint64(x[:])
		}
		if err != nil {
			return
		}
		if op != 0 && op < 8 {
			kind = op
		}
		if op < 8 && kind != 1 { // a preview picture
			if n > 1<<40 {
				return 0, nil, fmt.Errorf("a frame of %d bytes", n)
			}
			if _, err = io.CopyN(io.Discard, in, int64(n)); err != nil {
				return
			}
		} else {
			if n > frameMost || uint64(len(all))+n > frameMost {
				return 0, nil, fmt.Errorf("a frame of %d bytes", n)
			}
			b := make([]byte, n)
			if _, err = io.ReadFull(in, b); err != nil {
				return
			}
			switch {
			case op == 8:
				return 0, nil, io.EOF
			case op == 9 && n < 126: // a client's frames are masked; a mask of zeros leaves them as they are
				_, _ = out.Write(append([]byte{128 | 10, 128 | byte(n), 0, 0, 0, 0}, b...))
				continue
			case op >= 8:
				continue
			}
			all = append(all, b...)
		}
		if last {
			return kind, all, nil
		}
	}
}
