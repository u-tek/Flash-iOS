// A Tailscale network of its own on one Windows machine: this computer with the real Tailscale
// client, and a second device that stands in for the phone. Run by .github/workflows/tailnet-test.yml.
package tailnet

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
)

const small = "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf"

func run(t *testing.T, name string, args ...string) string {
	t.Helper()
	out, err := exec.Command(name, args...).CombinedOutput()
	if err != nil {
		t.Logf("%s %v: %v\n%s", filepath.Base(name), args, err, out)
	}
	return strings.TrimSpace(string(out))
}

func ask(c *http.Client, method, url, key string, body any, wait time.Duration) (int, []byte, error) {
	var b io.Reader
	if body != nil {
		j, _ := json.Marshal(body)
		b = bytes.NewReader(j)
	}
	ctx, cancel := context.WithTimeout(context.Background(), wait)
	defer cancel()
	r, _ := http.NewRequestWithContext(ctx, method, url, b)
	if key != "" {
		r.Header.Set("Authorization", "Bearer "+key)
	}
	if strings.Contains(url, "/do/") {
		r.Header.Set("X-Page", "1")
	}
	resp, err := c.Do(r)
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()
	d, err := io.ReadAll(resp.Body)
	return resp.StatusCode, d, err
}

func TestThePhoneReachesThePC(t *testing.T) {
	ts := `C:\Program Files\Tailscale\tailscale.exe`
	derp := integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1")
	control := &testcontrol.Server{DERPMap: derp, Logf: logger.Discard, AllOnline: true}
	control.HTTPTestServer = httptest.NewUnstartedServer(control)
	control.HTTPTestServer.Start()
	defer control.HTTPTestServer.Close()
	at := control.HTTPTestServer.URL

	// the app is there before Tailscale is on, as after a restart
	dir := t.TempDir()
	app := exec.Command(os.Getenv("PC_APP"), "--quiet")
	app.Env = append(os.Environ(), "FLASHMOE_PC_DIR="+dir)
	if err := app.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = app.Process.Kill() }()
	here := &http.Client{}
	var state struct {
		Link  string `json:"link"`
		Ready bool   `json:"ready"`
		Open  *bool  `json:"firewall"`
	}
	look := func() bool {
		_, d, err := ask(here, "GET", "http://127.0.0.1:8799/state", "", nil, 20*time.Second)
		return err == nil && json.Unmarshal(d, &state) == nil
	}
	until := func(what string, most time.Duration, f func() bool) {
		t.Helper()
		began := time.Now()
		for !f() {
			if time.Since(began) > most {
				b, _ := os.ReadFile(filepath.Join(dir, "log.txt"))
				t.Fatalf("no %s after %v\n%s", what, most, b)
			}
			time.Sleep(time.Second)
		}
		t.Logf("%s after %.0fs", what, time.Since(began).Seconds())
	}
	until("page", time.Minute, look)
	if state.Link != "" {
		t.Fatal("a pairing link without Tailscale")
	}
	if c, _, err := ask(here, "POST", "http://127.0.0.1:8799/do/add", "", map[string]any{"value": small}, time.Minute); err != nil || c != 200 {
		t.Fatal(c, err)
	}

	run(t, ts, "up", "--login-server="+at, "--unattended", "--accept-dns=false", "--hostname=pc", "--timeout=90s")
	t.Log(run(t, ts, "status"))
	until("pairing link", time.Minute, func() bool { return look() && state.Link != "" })
	ip := strings.Fields(run(t, ts, "ip", "-4"))[0]
	if !strings.Contains(state.Link, ip) {
		t.Fatalf("the link isn't for %s", ip)
	}
	t.Log(run(t, "powershell", "-Command", "Get-NetConnectionProfile | Format-Table InterfaceAlias,NetworkCategory | Out-String"))
	var set struct{ Key string }
	b, _ := os.ReadFile(filepath.Join(dir, "settings.json"))
	_ = json.Unmarshal(b, &set)

	phone := &tsnet.Server{Dir: t.TempDir(), ControlURL: at, Hostname: "phone", Logf: logger.Discard, Ephemeral: true}
	defer phone.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	if _, err := phone.Up(ctx); err != nil {
		t.Fatal(err)
	}
	web := phone.HTTPClient()
	pc := "http://" + net.JoinHostPort(ip, "8799")
	ping := func(wait time.Duration) (int, string) {
		c, d, err := ask(web, "GET", pc+"/pc/hello", set.Key, nil, wait)
		if err != nil {
			return 0, err.Error()
		}
		return c, string(d)
	}
	if os.Getenv("FIREWALL") == "1" {
		c, why := ping(12 * time.Second)
		t.Logf("with the firewall as it comes: %d %s", c, why)
		if c, d, err := ask(here, "POST", "http://127.0.0.1:8799/do/firewall", "", map[string]any{}, time.Minute); err != nil || c != 200 {
			t.Fatal(c, string(d), err)
		}
		until("firewall rule", time.Minute, func() bool { return look() && state.Open != nil && *state.Open })
		t.Log(run(t, "netsh", "advfirewall", "firewall", "show", "rule", "name=FlashMoE PC", "verbose"))
	}
	until("the PC, from the phone", 40*time.Second, func() bool { c, _ := ping(8 * time.Second); return c == 200 })
	_, said := ping(8 * time.Second)
	t.Log(said)
	if c, _, _ := ask(web, "GET", pc+"/pc/hello", "wrong", nil, 10*time.Second); c != 401 {
		t.Fatalf("a wrong key got %d", c)
	}
	if c, _, _ := ask(web, "GET", pc+"/state", set.Key, nil, 10*time.Second); c != 404 {
		t.Fatalf("the page is open to the network: %d", c)
	}
	// nobody outside Tailscale gets an answer at all
	all, _ := net.InterfaceAddrs()
	for _, a := range all {
		n, ok := a.(*net.IPNet)
		if !ok || n.IP.IsLoopback() || n.IP.To4() == nil || n.IP.To4()[0] == 100 {
			continue
		}
		if c, err := net.DialTimeout("tcp", net.JoinHostPort(n.IP.String(), "8799"), 2*time.Second); err == nil {
			c.Close()
			t.Fatalf("it answers on %s", n.IP)
		}
	}

	until("model", 6*time.Minute, func() bool { return look() && state.Ready })
	chat := func(id string) {
		t.Helper()
		if c, d, err := ask(web, "POST", pc+"/pc/jobs", set.Key, map[string]any{"id": id, "max_tokens": 40, "lively": true, "messages": []map[string]string{{"role": "user", "content": "Say hello in one short line."}}}, 20*time.Second); err != nil || c != 200 {
			t.Fatal(c, string(d), err)
		}
	}
	// followed word by word, as when the app is open
	began := time.Now()
	chat("while-open-1")
	_, d, err := ask(web, "GET", pc+"/pc/jobs/while-open-1?from=0", set.Key, nil, 2*time.Minute)
	if err != nil || !bytes.Contains(d, []byte("data")) && len(d) < 20 {
		t.Fatal(string(d), err)
	}
	t.Logf("a reply in %.1fs, %d bytes", time.Since(began).Seconds(), len(d))
	// waiting in the outbox, as when the app is closed: asked for first, and held
	var box struct{ Items []struct{ Seq int64 } }
	_, d, err = ask(web, "GET", pc+"/pc/outbox?after=0&count=1&wait=5", set.Key, nil, 20*time.Second)
	if err != nil || json.Unmarshal(d, &box) != nil || len(box.Items) != 1 {
		t.Fatal(string(d), err)
	}
	got := make(chan string, 1)
	go func() {
		_, d, err := ask(web, "GET", fmt.Sprintf("%s/pc/outbox?after=%d&count=1&wait=240", pc, box.Items[0].Seq), set.Key, nil, 4*time.Minute)
		got <- fmt.Sprint(string(d), err)
	}()
	time.Sleep(50 * time.Second)
	chat("while-closed-1")
	select {
	case s := <-got:
		if !strings.Contains(s, "while-closed-1") {
			t.Fatal(s)
		}
		t.Log("outbox: ", s)
	case <-time.After(3 * time.Minute):
		t.Fatal("nothing arrived in the outbox")
	}
	// Tailscale off and on again
	run(t, ts, "down")
	if c, _ := ping(5 * time.Second); c == 200 {
		t.Fatal("it answers with Tailscale off")
	}
	run(t, ts, "up", "--login-server="+at, "--unattended", "--accept-dns=false", "--hostname=pc", "--timeout=90s")
	until("the PC again, after Tailscale was off", time.Minute, func() bool { c, _ := ping(8 * time.Second); return c == 200 })
}
