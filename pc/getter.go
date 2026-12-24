package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
)

// Download is one file on its way here.
type Download struct {
	Name    string `json:"name"`
	Done    int64  `json:"done"`
	Size    int64  `json:"size"`
	Problem string `json:"problem,omitempty"`
}

type Getter struct {
	mu  sync.Mutex
	now map[string]*Download
}

func newGetter() *Getter { return &Getter{now: map[string]*Download{}} }

func (g *Getter) list() []Download {
	g.mu.Lock()
	defer g.mu.Unlock()
	out := []Download{}
	for _, d := range g.now {
		out = append(out, *d)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

func (g *Getter) change(path string, f func(*Download)) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if d := g.now[path]; d != nil {
		f(d)
	}
}

// hugging fetches a file from Hugging Face and checks it against the checksum listed there.
func (g *Getter) hugging(ctx context.Context, name, repo, file, to string) error {
	url := "https://huggingface.co/" + repo + "/resolve/main/" + file
	c := &http.Client{Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	r, err := http.NewRequestWithContext(ctx, http.MethodHead, url, nil)
	if err != nil {
		return err
	}
	sum := ""
	resp, err := c.Do(r)
	if err == nil {
		resp.Body.Close()
		if resp.StatusCode >= 400 {
			err = fmt.Errorf("%s isn't on Hugging Face (%d).", file, resp.StatusCode)
		}
		if s := strings.Trim(resp.Header.Get("X-Linked-Etag"), `"`); len(s) == 64 {
			sum = s
		}
	}
	if err != nil {
		g.mu.Lock()
		g.now[to] = &Download{Name: name, Problem: "Couldn't reach Hugging Face."}
		g.mu.Unlock()
		log.Print("download: ", err)
		return err
	}
	return g.fetch(ctx, name, url, to, sum)
}

// fetch goes on where it left off, tries again after a lost connection, and only puts the file in
// place once it's whole.
func (g *Getter) fetch(ctx context.Context, name, url, to, sum string) error {
	g.mu.Lock()
	if d := g.now[to]; d != nil && d.Problem == "" {
		g.mu.Unlock()
		return errors.New("already downloading")
	}
	g.now[to] = &Download{Name: name}
	g.mu.Unlock()
	if _, err := os.Stat(to); err == nil {
		g.forget(to)
		return nil
	}
	var err error
	for try := 0; try < 30; try++ {
		var more bool
		if more, err = g.piece(ctx, url, to); err == nil {
			break
		}
		if !more || ctx.Err() != nil {
			break
		}
		select {
		case <-ctx.Done():
		case <-time.After(time.Duration(min(try+1, 10)) * 2 * time.Second):
		}
	}
	if err == nil && sum != "" {
		var got string
		if got, err = checksum(to + ".part"); err == nil && got != sum {
			_ = os.Remove(to + ".part")
			err = errors.New("The download was damaged. Try it again.")
		}
	}
	if err == nil {
		err = os.Rename(to+".part", to)
	}
	if err != nil {
		log.Print("download ", name, ": ", err)
		g.change(to, func(d *Download) { d.Problem = err.Error() })
		return err
	}
	g.forget(to)
	return nil
}

func (g *Getter) forget(path string) { g.mu.Lock(); defer g.mu.Unlock(); delete(g.now, path) }

// piece fetches what's missing. The first result says whether trying again may help.
func (g *Getter) piece(ctx context.Context, url, to string) (bool, error) {
	f, err := os.OpenFile(to+".part", os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return false, err
	}
	defer f.Close()
	have, err := f.Seek(0, io.SeekEnd)
	if err != nil {
		return false, err
	}
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return false, err
	}
	if have > 0 {
		r.Header.Set("Range", fmt.Sprintf("bytes=%d-", have))
	}
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		return true, errors.New("The connection was lost.")
	}
	defer resp.Body.Close()
	switch {
	case resp.StatusCode == http.StatusRequestedRangeNotSatisfiable:
		return false, nil // it was all here
	case resp.StatusCode == http.StatusOK && have > 0:
		if err := f.Truncate(0); err != nil {
			return false, err
		}
		have = 0
	case resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent:
		return resp.StatusCode >= 500, fmt.Errorf("The download answered with error %d.", resp.StatusCode)
	}
	g.change(to, func(d *Download) { d.Done, d.Size = have, have+resp.ContentLength })
	buf := make([]byte, 1<<20)
	for {
		n, e := resp.Body.Read(buf)
		if n > 0 {
			if _, err := f.Write(buf[:n]); err != nil {
				return false, err // the disk is full
			}
			have += int64(n)
			g.change(to, func(d *Download) { d.Done = have })
		}
		if e == io.EOF {
			return false, nil
		}
		if e != nil {
			return true, errors.New("The connection was lost.")
		}
	}
}

func checksum(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}
