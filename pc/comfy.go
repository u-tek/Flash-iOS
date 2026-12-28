package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"image/jpeg"
	"image/png"
	"io"
	"log"
	"math/rand/v2"
	"mime/multipart"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
)

// Part is a file ComfyUI needs for companions' photos: MOSS-Image, drawn in four steps, with
// the add-on that keeps a face the same.
type Part struct {
	name   string // how files that will do begin
	folder string
	node   string
	input  string
	repo   string
	remote string
	gb     float64
}

var parts = []Part{
	{"moss_image_sft_", "diffusion_models", "UNETLoader", "unet_name", "Comfy-Org/MOSS-Image", "diffusion_models/moss_image_sft_int8_convrot.safetensors", 5.4},
	{"qwen3.5_9b", "text_encoders", "CLIPLoader", "clip_name", "Comfy-Org/MOSS-Image", "text_encoders/qwen3.5_9b_w4a8_gptq.safetensors", 7.3},
	{"flux2-vae", "vae", "VAELoader", "vae_name", "Comfy-Org/MOSS-Image", "vae/flux2-vae.safetensors", 0.3},
	{"moss_image_edit_lora", "loras", "LoraLoaderModelOnly", "lora_name", "Comfy-Org/MOSS-Image", "loras/moss_image_edit_lora_rank_64_bf16.safetensors", 0.3},
	{"moss_image_sft_4step", "loras", "LoraLoaderModelOnly", "lora_name", "akhaliq/MOSS-Image-SFT-4-steps", "moss_image_sft_4step_v2.0.safetensors", 1.2},
}

type Comfy struct {
	app *App
	get *Getter
	web *http.Client

	mu      sync.Mutex
	last    ComfyState
	lastAt  time.Time
	looking bool
}

type ComfyState struct {
	At      string   `json:"at"`  // "" when it isn't running
	Old     bool     `json:"old"` // too old for MOSS-Image
	Missing []string `json:"missing"`
	GB      float64  `json:"gb"`
	files   []string // what to load, in the order of `parts`
}

func newComfy(a *App) *Comfy { return &Comfy{app: a, get: newGetter(), web: &http.Client{}} }

var comfyPlaces = []string{"http://127.0.0.1:8188", "http://127.0.0.1:8000"}

func (c *Comfy) state(ctx context.Context) ComfyState {
	c.mu.Lock()
	known, old := !c.lastAt.IsZero(), time.Since(c.lastAt) > 5*time.Second && !c.looking
	if old {
		c.looking = true
	}
	last := c.last
	c.mu.Unlock()
	switch {
	case !old && known:
		return last
	case old && known:
		go c.see(context.WithoutCancel(ctx))
		return last
	default:
		return c.see(ctx)
	}
}

func (c *Comfy) see(ctx context.Context) ComfyState {
	s := c.look(ctx)
	c.mu.Lock()
	c.last, c.lastAt, c.looking = s, time.Now(), false
	c.mu.Unlock()
	return s
}

func (c *Comfy) look(ctx context.Context) ComfyState {
	places := comfyPlaces
	if p := c.app.settings().Comfy; p != "" {
		places = []string{p}
	}
	for _, at := range places {
		t, cancel := context.WithTimeout(ctx, 2*time.Second)
		var stats struct {
			System struct {
				Version string `json:"comfyui_version"`
			} `json:"system"`
		}
		err := getJSON(t, c.web, at+"/system_stats", &stats)
		cancel()
		if err != nil || stats.System.Version == "" {
			continue
		}
		s := ComfyState{At: at, Missing: []string{}}
		s.Old = !slices.Contains(c.options(ctx, at, "CLIPLoader", "type"), "moss_image")
		s.files, s.Missing, s.GB = c.find(ctx, at, parts)
		return s
	}
	return ComfyState{Missing: []string{}}
}

// find says how ComfyUI calls each of these files ("" when it isn't there), and what's missing.
func (c *Comfy) find(ctx context.Context, at string, parts []Part) (files, missing []string, gb float64) {
	missing = []string{}
	for _, p := range parts {
		have := c.options(ctx, at, p.node, p.input)
		want := filepath.Base(p.remote)
		i := slices.IndexFunc(have, func(f string) bool { return base(f) == want })
		if i < 0 {
			i = slices.IndexFunc(have, func(f string) bool { return strings.HasPrefix(base(f), p.name) })
		}
		if i < 0 {
			missing = append(missing, want)
			gb += p.gb
			files = append(files, "")
			continue
		}
		files = append(files, have[i])
	}
	return files, missing, gb
}

func base(f string) string { return f[strings.LastIndexAny(f, `/\`)+1:] }

// options are the choices a node of ComfyUI offers, in its old and its new way of listing them.
func (c *Comfy) options(ctx context.Context, at, node, input string) []string {
	t, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	var info map[string]struct {
		Input struct {
			Required map[string][]json.RawMessage `json:"required"`
		} `json:"input"`
	}
	if getJSON(t, c.web, at+"/object_info/"+node, &info) != nil {
		return nil
	}
	spec := info[node].Input.Required[input]
	var list []string
	if len(spec) > 0 && json.Unmarshal(spec[0], &list) == nil {
		return list
	}
	var more struct {
		Options []string `json:"options"`
	}
	if len(spec) > 1 {
		_ = json.Unmarshal(spec[1], &more)
	}
	return more.Options
}

func (c *Comfy) canDraw(ctx context.Context) bool {
	s := c.state(ctx)
	return s.At != "" && !s.Old && len(s.Missing) == 0
}

// fetch puts the missing files in ComfyUI's own folders.
func (c *Comfy) fetch(ctx context.Context) error {
	s := c.look(ctx)
	if s.At == "" {
		return errors.New("Start ComfyUI first.")
	}
	if s.Old {
		return errors.New("Update ComfyUI first.")
	}
	return c.place(ctx, s.At, parts, s.files)
}

// place downloads those of these files that ComfyUI doesn't have into its own folders.
func (c *Comfy) place(ctx context.Context, at string, parts []Part, files []string) error {
	var folders map[string][]string
	if err := getJSON(ctx, c.web, at+"/internal/folder_paths", &folders); err != nil {
		return errors.New("ComfyUI didn't say where its models are.")
	}
	for i, p := range parts {
		if files[i] != "" {
			continue
		}
		dirs := folders[p.folder]
		if len(dirs) == 0 {
			return errors.New("ComfyUI didn't say where its models are.")
		}
		if err := os.MkdirAll(dirs[0], 0o755); err != nil {
			return errors.New("Couldn't write to ComfyUI's models folder.")
		}
		name := filepath.Base(p.remote)
		go func() { _ = c.get.hugging(context.Background(), name, p.repo, p.remote, filepath.Join(dirs[0], name)) }()
	}
	return nil
}

type node = map[string]any

func use(class string, inputs node) node { return node{"class_type": class, "inputs": inputs} }
func from(id string) []any               { return []any{id, 0} }

// flow is the same workflow as the phone's (ComfyPacks.workflow), with ComfyUI's own files.
func flow(files []string, words, face string, w, h int, seed int64) node {
	f := node{
		"1":   use("UNETLoader", node{"unet_name": files[0], "weight_dtype": "default"}),
		"100": use("LoraLoaderModelOnly", node{"model": from("1"), "lora_name": files[4], "strength_model": 1.0}),
		"2":   use("ModelSamplingAuraFlow", node{"model": from("100"), "shift": 5.0}),
		"3":   use("CLIPLoader", node{"clip_name": files[1], "type": "moss_image", "device": "default"}),
		"4":   use("CLIPTextEncode", node{"clip": from("3"), "text": words}),
		"5":   use("ConditioningZeroOut", node{"conditioning": from("4")}),
		"6":   use("EmptyFlux2LatentImage", node{"width": w, "height": h, "batch_size": 1}),
		"8":   use("VAELoader", node{"vae_name": files[2]}),
		"9":   use("VAEDecode", node{"samples": from("7"), "vae": from("8")}),
		"10":  use("PreviewImage", node{"images": from("9")}), // kept in ComfyUI's temporary folder only
	}
	positive, negative := "4", "5"
	if face != "" {
		f["101"] = use("LoraLoaderModelOnly", node{"model": from("100"), "lora_name": files[3], "strength_model": 1.0})
		f["2"] = use("ModelSamplingAuraFlow", node{"model": from("101"), "shift": 5.0})
		f["13"] = use("LoadImage", node{"image": face})
		f["14"] = use("VAEEncode", node{"pixels": from("13"), "vae": from("8")})
		for _, x := range [][3]string{{"4", "15", "16"}, {"5", "17", "18"}} {
			f[x[1]] = use("ReferenceLatent", node{"conditioning": from(x[0]), "latent": from("14")})
			f[x[2]] = use("FluxKontextMultiReferenceLatentMethod", node{"conditioning": from(x[1]), "reference_latents_method": "index_timestep_zero_text_start"})
		}
		positive, negative = "16", "18"
	}
	f["7"] = use("KSampler", node{"model": from("2"), "seed": seed, "steps": 4, "cfg": 1.0, "sampler_name": "euler", "scheduler": "simple",
		"positive": from(positive), "negative": from(negative), "latent_image": from("6"), "denoise": 1.0})
	return f
}

func side(n, usual int) int {
	if n < 256 || n > 1280 {
		n = usual
	}
	return n / 16 * 16
}

// draw makes one photo and returns it as a JPEG.
func (c *Comfy) draw(ctx context.Context, words string, p Photo) ([]byte, error) {
	if !mayDraw(words) {
		return nil, errors.New("Photos are of adults, and dressed.")
	}
	s := c.look(ctx)
	switch {
	case s.At == "":
		return nil, errors.New("ComfyUI isn't running on your computer.")
	case s.Old:
		return nil, errors.New("ComfyUI on your computer needs an update.")
	case len(s.Missing) > 0:
		return nil, errors.New("ComfyUI on your computer is missing the photo files.")
	}
	face := ""
	if len(p.Face) > 0 {
		var err error
		if face, err = c.upload(ctx, s.At, p.Face); err != nil {
			return nil, err
		}
	}
	if c.tight(ctx, s.At) { // the language model and the picture model won't both fit on the card
		back := c.app.brain.makeRoom(ctx)
		defer func() {
			c.free(s.At)
			back()
		}()
	}
	seed := p.Seed
	if seed <= 0 {
		seed = rand.Int64N(1_000_000_000)
	}
	body, _ := json.Marshal(node{"prompt": flow(s.files, words, face, side(p.Width, 768), side(p.Height, 960), seed)})
	resp, err := c.post(ctx, s.At+"/prompt", "application/json", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	var queued struct {
		ID string `json:"prompt_id"`
	}
	err = json.NewDecoder(resp.Body).Decode(&queued)
	resp.Body.Close()
	if err != nil || queued.ID == "" {
		return nil, errors.New("ComfyUI didn't take the photo.")
	}
	for {
		select {
		case <-ctx.Done():
			return nil, errors.New("The photo took too long.")
		case <-time.After(500 * time.Millisecond):
		}
		var history map[string]struct {
			Status struct {
				Text string `json:"status_str"`
			} `json:"status"`
			Outputs map[string]struct {
				Images []struct{ Filename, Subfolder, Type string } `json:"images"`
			} `json:"outputs"`
		}
		if getJSON(ctx, c.web, s.At+"/history/"+url.PathEscape(queued.ID), &history) != nil {
			continue
		}
		h, ok := history[queued.ID]
		if !ok {
			continue
		}
		images := h.Outputs["10"].Images
		if h.Status.Text != "success" || len(images) == 0 {
			return nil, errors.New("ComfyUI couldn't make the photo.")
		}
		q := url.Values{"filename": {images[0].Filename}, "subfolder": {images[0].Subfolder}, "type": {images[0].Type}}
		return c.fetchJPEG(ctx, s.At+"/view?"+q.Encode())
	}
}

func (c *Comfy) fetchJPEG(ctx context.Context, from string) ([]byte, error) {
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, from, nil)
	if err != nil {
		return nil, err
	}
	resp, err := c.web.Do(r)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	img, err := png.Decode(io.LimitReader(resp.Body, 64<<20))
	if err != nil {
		return nil, errors.New("ComfyUI's photo couldn't be read.")
	}
	var out bytes.Buffer
	err = jpeg.Encode(&out, img, &jpeg.Options{Quality: 90})
	return out.Bytes(), err
}

// upload puts the face in ComfyUI's temporary folder and returns its name for LoadImage.
func (c *Comfy) upload(ctx context.Context, at string, face []byte) (string, error) {
	sum := sha256.Sum256(face)
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	f, _ := form.CreateFormFile("image", "flashmoe-"+hex.EncodeToString(sum[:8])+".png")
	_, _ = f.Write(face)
	_ = form.WriteField("type", "temp")
	_ = form.WriteField("overwrite", "true")
	_ = form.Close()
	resp, err := c.post(ctx, at+"/upload/image", form.FormDataContentType(), &body)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	var got struct{ Name, Subfolder string }
	if err := json.NewDecoder(resp.Body).Decode(&got); err != nil || got.Name == "" {
		return "", errors.New("ComfyUI didn't take the portrait.")
	}
	return got.Name + " [temp]", nil
}

func (c *Comfy) tight(ctx context.Context, at string) bool {
	var stats struct {
		Devices []struct {
			Free int64 `json:"vram_free"`
		} `json:"devices"`
	}
	if getJSON(ctx, c.web, at+"/system_stats", &stats) != nil || len(stats.Devices) == 0 {
		return true
	}
	return stats.Devices[0].Free < 10<<30
}

func (c *Comfy) free(at string) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if resp, err := c.post(ctx, at+"/free", "application/json", strings.NewReader(`{"unload_models":true,"free_memory":true}`)); err == nil {
		resp.Body.Close()
	}
	time.Sleep(2 * time.Second) // it does so on its own time
}

func (c *Comfy) post(ctx context.Context, to, kind string, body io.Reader) (*http.Response, error) {
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, to, body)
	if err != nil {
		return nil, err
	}
	r.Header.Set("Content-Type", kind)
	resp, err := c.web.Do(r)
	if err != nil {
		return nil, errors.New("ComfyUI isn't answering on your computer.")
	}
	if resp.StatusCode != http.StatusOK {
		t, _ := io.ReadAll(io.LimitReader(resp.Body, 3000))
		resp.Body.Close()
		log.Print("ComfyUI: ", resp.Status, " ", string(t))
		return nil, fmt.Errorf("ComfyUI answered with error %d.", resp.StatusCode)
	}
	return resp, nil
}
