package main

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

// The real screen, mouse and keyboard. It moves things around, so it only runs when it's asked to:
// FLASHMOE_DESK_TEST=1, with Notepad open and in front.
func TestTheRealDesk(t *testing.T) {
	if os.Getenv("FLASHMOE_DESK_TEST") == "" {
		t.Skip("FLASHMOE_DESK_TEST isn't set")
	}
	d := windowsDesk
	why := make(chan string, 4)
	keys, err := d.Open(func(s string) { why <- s })
	if err != nil {
		t.Fatal(err)
	}
	t.Log("keys", keys)
	d.Watch(true)
	time.Sleep(300 * time.Millisecond)
	all := d.Displays()
	if len(all) == 0 || all[0].W < 100 {
		t.Fatal(all)
	}
	var s Shot
	if err := d.Look(0, &s); err != nil || s.W != all[0].W || len(s.Pix) != s.W*s.H*4 {
		t.Fatal(err, s.W, s.H)
	}
	before := smaller(&s, 1400)
	front := d.Focus()
	t.Logf("focus %+v", front)
	if front.App != "notepad" {
		t.Fatal("open Notepad first", front)
	}
	if err := d.Do(context.Background(), Act{Do: "type", Text: "Hello from the phone, ä€😀\n2"}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(500 * time.Millisecond)
	if err := d.Look(0, &s); err != nil {
		t.Fatal(err)
	}
	if n := different(before.Pix, smaller(&s, 1400).Pix, 1<<30); n < 60 {
		t.Error("typing changed only", n)
	}
	at := d.At(0, 0.5, 0.5)
	t.Logf("middle %+v", at)
	if err := d.Do(context.Background(), Act{Do: "click", X: 0.5, Y: 0.5}); err != nil {
		t.Fatal(err)
	}
	var c struct{ x, y int32 }
	_, _, _ = user32.NewProc("GetCursorPos").Call(uintptr(unsafe.Pointer(&c)))
	if int(c.x) != all[0].W/2 || int(c.y) != all[0].H/2 {
		t.Error("the mouse is at", c, "of", all[0])
	}
	if err := d.Do(context.Background(), Act{Do: "key", Keys: "ctrl+a"}); err != nil {
		t.Fatal(err)
	}
	if err := d.Do(context.Background(), Act{Do: "scroll", X: 0.5, Y: 0.5, By: 3}); err != nil {
		t.Fatal(err)
	}
	if err := d.Do(context.Background(), Act{Do: "drag", X: 0.4, Y: 0.4, X2: 0.6, Y2: 0.6}); err != nil {
		t.Fatal(err)
	}
	select {
	case s := <-why:
		t.Error("its own mouse stopped it:", s)
	case <-time.After(300 * time.Millisecond):
	}
	if err := d.Do(context.Background(), Act{Do: "key", Keys: "win"}); err != nil {
		t.Error(err)
	}
	// the keys that stop it, pressed as a person would
	in := []keyInput{}
	for _, k := range []uint16{0x11, 0x12, 0x1b} {
		in = append(in, keyInput{kind: 1, key: k})
	}
	for _, k := range []uint16{0x1b, 0x12, 0x11} {
		in = append(in, keyInput{kind: 1, key: k, flags: 2})
	}
	_ = send(in...)
	select {
	case s := <-why:
		if s != "keys" {
			t.Error(s)
		}
	case <-time.After(2 * time.Second):
		t.Error("the keys did nothing")
	}
	start := time.Now()
	d.Close()
	if time.Since(start) > time.Second {
		t.Error("closing took", time.Since(start))
	}
	if _, err := d.Open(func(string) {}); err != nil {
		t.Error("a second time", err)
	}
	d.Close()
	if s := windows.UTF16ToString(d.signText()); !strings.Contains(s, keys) {
		t.Error(s)
	}
}
