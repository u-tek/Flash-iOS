package main

import (
	"context"
	"errors"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/sys/windows"
)

// Windows' screen, mouse and keyboard, for screen.go. Pictures come from GDI; what's under the
// mouse comes from UI Automation, the thing screen readers use.

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
	ole32    = windows.NewLazySystemDLL("ole32.dll")
	oleaut32 = windows.NewLazySystemDLL("oleaut32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	pSetDpi              = user32.NewProc("SetProcessDpiAwarenessContext")
	pEnumDisplayMonitors = user32.NewProc("EnumDisplayMonitors")
	pGetSystemMetrics    = user32.NewProc("GetSystemMetrics")
	pOpenInputDesktop    = user32.NewProc("OpenInputDesktop")
	pCloseDesktop        = user32.NewProc("CloseDesktop")
	pGetDC               = user32.NewProc("GetDC")
	pReleaseDC           = user32.NewProc("ReleaseDC")
	pGetCursorInfo       = user32.NewProc("GetCursorInfo")
	pGetIconInfo         = user32.NewProc("GetIconInfo")
	pDrawIconEx          = user32.NewProc("DrawIconEx")
	pSendInput           = user32.NewProc("SendInput")
	pWindowFromPoint     = user32.NewProc("WindowFromPoint")
	pGetAncestor         = user32.NewProc("GetAncestor")
	pGetForegroundWindow = user32.NewProc("GetForegroundWindow")
	pGetWindowText       = user32.NewProc("GetWindowTextW")
	pGetWindowThread     = user32.NewProc("GetWindowThreadProcessId")
	pGetGUIThreadInfo    = user32.NewProc("GetGUIThreadInfo")
	pGetWindowLong       = user32.NewProc("GetWindowLongW")
	pGetClassName        = user32.NewProc("GetClassNameW")

	pRegisterClass    = user32.NewProc("RegisterClassExW")
	pCreateWindow     = user32.NewProc("CreateWindowExW")
	pDestroyWindow    = user32.NewProc("DestroyWindow")
	pShowWindow       = user32.NewProc("ShowWindow")
	pSetWindowPos     = user32.NewProc("SetWindowPos")
	pSetLayered       = user32.NewProc("SetLayeredWindowAttributes")
	pSetAffinity      = user32.NewProc("SetWindowDisplayAffinity")
	pSetWindowRgn     = user32.NewProc("SetWindowRgn")
	pInvalidateRect   = user32.NewProc("InvalidateRect")
	pBeginPaint       = user32.NewProc("BeginPaint")
	pEndPaint         = user32.NewProc("EndPaint")
	pFillRect         = user32.NewProc("FillRect")
	pDrawText         = user32.NewProc("DrawTextW")
	pDefWindowProc    = user32.NewProc("DefWindowProcW")
	pGetMessage       = user32.NewProc("GetMessageW")
	pPeekMessage      = user32.NewProc("PeekMessageW")
	pTranslateMessage = user32.NewProc("TranslateMessage")
	pDispatchMessage  = user32.NewProc("DispatchMessageW")
	pPostThread       = user32.NewProc("PostThreadMessageW")
	pSetTimer         = user32.NewProc("SetTimer")
	pRegisterHotKey   = user32.NewProc("RegisterHotKey")
	pUnregisterHotKey = user32.NewProc("UnregisterHotKey")
	pSetHook          = user32.NewProc("SetWindowsHookExW")
	pUnhook           = user32.NewProc("UnhookWindowsHookEx")
	pCallNext         = user32.NewProc("CallNextHookEx")

	pCreateCompatibleDC = gdi32.NewProc("CreateCompatibleDC")
	pDeleteDC           = gdi32.NewProc("DeleteDC")
	pCreateDIBSection   = gdi32.NewProc("CreateDIBSection")
	pSelectObject       = gdi32.NewProc("SelectObject")
	pDeleteObject       = gdi32.NewProc("DeleteObject")
	pBitBlt             = gdi32.NewProc("BitBlt")
	pGdiFlush           = gdi32.NewProc("GdiFlush")
	pCreateFont         = gdi32.NewProc("CreateFontW")
	pCreateSolidBrush   = gdi32.NewProc("CreateSolidBrush")
	pCreateRoundRectRgn = gdi32.NewProc("CreateRoundRectRgn")
	pSetTextColor       = gdi32.NewProc("SetTextColor")
	pSetBkMode          = gdi32.NewProc("SetBkMode")
	pGetTextExtent      = gdi32.NewProc("GetTextExtentPoint32W")

	pGetModuleHandle  = kernel32.NewProc("GetModuleHandleW")
	pCoCreateInstance = ole32.NewProc("CoCreateInstance")
	pSysFreeString    = oleaut32.NewProc("SysFreeString")
	pSysStringLen     = oleaut32.NewProc("SysStringLen")
)

type (
	point   struct{ x, y int32 }
	rect    struct{ left, top, right, bottom int32 }
	message struct {
		hwnd           uintptr
		message        uint32
		wParam, lParam uintptr
		time           uint32
		pt             point
	}
)

type winDesk struct {
	mu      sync.Mutex
	thread  uint32 // of the sign, while it's open
	gone    chan struct{}
	watched atomic.Bool
	keys    string
	stopped func(string)
	moved   int // by hand, in the last moments
	movedAt time.Time
	lastPt  point
	looking sync.Mutex
	asks    chan func(*seer)
}

var windowsDesk = &winDesk{}

func theDesk() Desk { return windowsDesk }

func (d *winDesk) Able() bool { return true }

var dpiOnce = sync.OnceFunc(func() {
	if pSetDpi.Find() == nil {
		_, _, _ = pSetDpi.Call(^uintptr(3)) // per monitor, version 2 (-4): places are real dots
	}
})

// MARK: the sign, the keys and the mouse's owner

const (
	wmDestroy, wmPaint, wmQuit, wmTimer, wmHotKey = 0x0002, 0x000f, 0x0012, 0x0113, 0x0312

	wmWatch = 0x8000 + 1 // our own: the phone started or stopped looking
)

// what ends everything; the second when another program has the first
var stopKeys = []struct {
	name string
	mods uintptr
}{{"Ctrl+Alt+Esc", 0x1 | 0x2}, {"Ctrl+Alt+Shift+Esc", 0x1 | 0x2 | 0x4}}

func (d *winDesk) Open(stopped func(string)) (string, error) {
	dpiOnce()
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.thread != 0 {
		return d.keys, nil
	}
	d.stopped, d.gone = stopped, make(chan struct{})
	ready := make(chan error, 1)
	go d.sign(ready, d.gone)
	if err := <-ready; err != nil {
		return "", err
	}
	return d.keys, nil
}

func (d *winDesk) Close() {
	d.mu.Lock()
	t, gone := d.thread, d.gone
	d.thread = 0
	d.mu.Unlock()
	if t != 0 {
		_, _, _ = pPostThread.Call(uintptr(t), wmQuit, 0, 0)
		select {
		case <-gone:
		case <-time.After(3 * time.Second):
		}
	}
}

func (d *winDesk) Watch(on bool) {
	if d.watched.Swap(on) != on {
		d.mu.Lock()
		t := d.thread
		d.mu.Unlock()
		if t != 0 {
			_, _, _ = pPostThread.Call(uintptr(t), wmWatch, 0, 0)
		}
	}
}

// Windows calls these; they can be made only so many times, so once.
var signProc = sync.OnceValue(func() uintptr { return windows.NewCallback(windowsDesk.signMessage) })
var mouseProc = sync.OnceValue(func() uintptr { return windows.NewCallback(windowsDesk.mouseMessage) })

type windowClass struct {
	size, style                        uint32
	proc                               uintptr
	extra, windowExtra                 int32
	instance, icon, cursor, background uintptr
	menu, name                         *uint16
	small                              uintptr
}

// sign is a thread of its own: a strip at the top of the screen, the keys that stop everything,
// and an eye on whether someone here takes the mouse.
func (d *winDesk) sign(ready chan<- error, gone chan<- struct{}) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	defer close(gone)
	var m message
	_, _, _ = pPeekMessage.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0, 0) // from here on it can be sent messages

	d.keys = ""
	for _, k := range stopKeys {
		if ok, _, _ := pRegisterHotKey.Call(0, 1, k.mods|0x4000, 0x1b); ok != 0 {
			d.keys = k.name
			break
		}
	}
	if d.keys == "" {
		ready <- errors.New("Another program uses the keys that stop this, Ctrl+Alt+Esc.")
		return
	}
	defer func() { _, _, _ = pUnregisterHotKey.Call(0, 1) }()

	instance, _, _ := pGetModuleHandle.Call(0)
	name := windows.StringToUTF16Ptr("FlashMoESign")
	c := windowClass{proc: signProc(), instance: instance, name: name}
	c.size = uint32(unsafe.Sizeof(c))
	_, _, _ = pRegisterClass.Call(uintptr(unsafe.Pointer(&c))) // it may be there from last time
	// always on top, seen through by the mouse, never in front of what one types into
	hwnd, _, err := pCreateWindow.Call(0x8|0x20|0x80|0x80000|0x08000000, uintptr(unsafe.Pointer(name)), uintptr(unsafe.Pointer(windows.StringToUTF16Ptr("Flash-MoE"))),
		0x80000000, 0, 0, 10, 10, 0, 0, instance, 0)
	if hwnd == 0 {
		ready <- errors.New("Windows didn't show the sign: " + err.Error())
		return
	}
	defer func() { _, _, _ = pDestroyWindow.Call(hwnd) }()
	_, _, _ = pSetLayered.Call(hwnd, 0, 235, 2)
	_, _, _ = pSetAffinity.Call(hwnd, 0x11) // it's for who sits here: not in the pictures

	hook, _, err := pSetHook.Call(14, mouseProc(), instance, 0)
	if hook == 0 {
		ready <- errors.New("Windows didn't let the mouse be watched: " + err.Error())
		return
	}
	defer func() { _, _, _ = pUnhook.Call(hook) }()

	d.show(hwnd)
	_, _, _ = pSetTimer.Call(hwnd, 1, 2000, 0)
	d.thread = windows.GetCurrentThreadId() // Open holds the lock
	ready <- nil
	for {
		r, _, _ := pGetMessage.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(r) <= 0 {
			return
		}
		switch {
		case m.hwnd == 0 && m.message == wmHotKey:
			go d.stopped("keys")
		case m.hwnd == 0 && m.message == wmWatch:
			d.show(hwnd)
		default:
			_, _, _ = pTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
			_, _, _ = pDispatchMessage.Call(uintptr(unsafe.Pointer(&m)))
		}
	}
}

func (d *winDesk) signText() []uint16 {
	s := "The iPhone may see this screen"
	if d.watched.Load() {
		s = "The iPhone sees this screen"
	}
	return utf16.Encode([]rune(s + "   ·   " + d.keys + " stops it"))
}

func dpi() int {
	dc, _, _ := pGetDC.Call(0)
	defer func() { _, _, _ = pReleaseDC.Call(0, dc) }()
	n, _, _ := gdi32.NewProc("GetDeviceCaps").Call(dc, 88)
	return max(int(n), 96)
}

func signFont() uintptr {
	f, _, _ := pCreateFont.Call(uintptr(-int32(13*dpi()/96)), 0, 0, 0, 600, 0, 0, 0, 1, 0, 0, 5, 0, uintptr(unsafe.Pointer(windows.StringToUTF16Ptr("Segoe UI"))))
	return f
}

// show puts the sign in the middle of the top edge, as wide as what it says.
func (d *winDesk) show(hwnd uintptr) {
	t, size := d.signText(), point{}
	dc, _, _ := pGetDC.Call(hwnd)
	font := signFont()
	old, _, _ := pSelectObject.Call(dc, font)
	_, _, _ = pGetTextExtent.Call(dc, uintptr(unsafe.Pointer(&t[0])), uintptr(len(t)), uintptr(unsafe.Pointer(&size)))
	_, _, _ = pSelectObject.Call(dc, old)
	_, _, _ = pDeleteObject.Call(font)
	_, _, _ = pReleaseDC.Call(hwnd, dc)
	n := dpi()
	w, h := uintptr(int(size.x)+36*n/96), uintptr(int(size.y)+12*n/96)
	all, _, _ := pGetSystemMetrics.Call(0)
	x := (int32(all) - int32(w)) / 2
	region, _, _ := pCreateRoundRectRgn.Call(0, 0, w+1, h+1, h, h)
	_, _, _ = pSetWindowRgn.Call(hwnd, region, 1)
	_, _, _ = pSetWindowPos.Call(hwnd, ^uintptr(0), uintptr(x), uintptr(4*n/96), w, h, 0x10|0x40) // on top, without taking the keyboard
	_, _, _ = pInvalidateRect.Call(hwnd, 0, 1)
}

func (d *winDesk) signMessage(hwnd, msg, w, l uintptr) uintptr {
	switch msg {
	case wmPaint:
		var ps struct {
			dc       uintptr
			erase    int32
			at       rect
			rest     [2]int32
			reserved [32]byte
		}
		dc, _, _ := pBeginPaint.Call(hwnd, uintptr(unsafe.Pointer(&ps)))
		all := rect{0, 0, 4000, 400}
		back := uintptr(0x14_12_11) // the app's own near-black, and the red of "this is live"
		if d.watched.Load() {
			back = 0x32_3a_c9
		}
		brush, _, _ := pCreateSolidBrush.Call(back)
		_, _, _ = pFillRect.Call(dc, uintptr(unsafe.Pointer(&all)), brush)
		_, _, _ = pDeleteObject.Call(brush)
		font := signFont()
		old, _, _ := pSelectObject.Call(dc, font)
		_, _, _ = pSetTextColor.Call(dc, 0xffffff)
		_, _, _ = pSetBkMode.Call(dc, 1)
		n := int32(dpi())
		at := rect{18 * n / 96, 6 * n / 96, 4000, 400}
		t := d.signText()
		_, _, _ = pDrawText.Call(dc, uintptr(unsafe.Pointer(&t[0])), uintptr(len(t)), uintptr(unsafe.Pointer(&at)), 0x20)
		_, _, _ = pSelectObject.Call(dc, old)
		_, _, _ = pDeleteObject.Call(font)
		_, _, _ = pEndPaint.Call(hwnd, uintptr(unsafe.Pointer(&ps)))
		return 0
	case wmTimer: // other windows want to be on top too
		_, _, _ = pSetWindowPos.Call(hwnd, ^uintptr(0), 0, 0, 0, 0, 0x1|0x2|0x10|0x40)
		return 0
	}
	r, _, _ := pDefWindowProc.Call(hwnd, msg, w, l)
	return r
}

type mouseEvent struct {
	pt                point
	data, flags, time uint32
	extra             uintptr
}

// mouseMessage hears every movement of the mouse. What this app does with it is marked as injected;
// anything else is a hand, and a hand on the mouse stops the phone. A table that shakes isn't one.
func (d *winDesk) mouseMessage(code, w uintptr, e *mouseEvent) uintptr {
	if int32(code) >= 0 && e.flags&1 == 0 && d.watched.Load() {
		now := time.Now()
		if now.Sub(d.movedAt) > time.Second {
			d.moved, d.lastPt = 0, e.pt
		}
		d.movedAt = now
		d.moved += int(max(e.pt.x-d.lastPt.x, d.lastPt.x-e.pt.x) + max(e.pt.y-d.lastPt.y, d.lastPt.y-e.pt.y))
		d.lastPt = e.pt
		if w != 0x0200 || d.moved > 24 { // a button or the wheel, or it really moves
			d.moved = 0
			go d.stopped("mouse")
		}
	}
	r, _, _ := pCallNext.Call(0, code, w, uintptr(unsafe.Pointer(e)))
	return r
}

// MARK: seeing

var monitors struct {
	sync.Mutex
	found []rect
	each  uintptr
}

// displays are the screens, the main one first.
func displays() []rect {
	monitors.Lock()
	defer monitors.Unlock()
	if monitors.each == 0 {
		monitors.each = windows.NewCallback(func(_, _ uintptr, r *rect, _ uintptr) uintptr {
			monitors.found = append(monitors.found, *r)
			return 1
		})
	}
	monitors.found = nil
	_, _, _ = pEnumDisplayMonitors.Call(0, 0, monitors.each, 0)
	out := slices.Clone(monitors.found)
	slices.SortStableFunc(out, func(a, b rect) int {
		main := func(r rect) bool { return r.left == 0 && r.top == 0 }
		switch {
		case main(a) == main(b):
			return int(a.left - b.left)
		case main(a):
			return -1
		}
		return 1
	})
	return out
}

func display(n int) (rect, bool) {
	all := displays()
	if n < 0 || n >= len(all) {
		return rect{}, false
	}
	return all[n], true
}

func (d *winDesk) Displays() []Display {
	out := []Display{}
	for _, r := range displays() {
		out = append(out, Display{W: int(r.right - r.left), H: int(r.bottom - r.top)})
	}
	return out
}

// locked: Windows shows its own screen (the lock, or a question about an administrator), which no
// program may see or answer.
func locked() bool {
	h, _, _ := pOpenInputDesktop.Call(0, 0, 1)
	if h == 0 {
		return true
	}
	_, _, _ = pCloseDesktop.Call(h)
	return false
}

func (d *winDesk) Look(n int, into *Shot) error {
	d.looking.Lock()
	defer d.looking.Unlock()
	if locked() {
		return errors.New("The PC is locked, or Windows asks something there itself.")
	}
	r, ok := display(n)
	if !ok {
		return errors.New("That screen is gone.")
	}
	w, h := int(r.right-r.left), int(r.bottom-r.top)
	screen, _, _ := pGetDC.Call(0)
	if screen == 0 {
		return errors.New("Windows gave no picture.")
	}
	defer func() { _, _, _ = pReleaseDC.Call(0, screen) }()
	mem, _, _ := pCreateCompatibleDC.Call(screen)
	defer func() { _, _, _ = pDeleteDC.Call(mem) }()
	info := struct {
		size                   uint32
		w, h                   int32
		planes, bits           uint16
		compression, imageSize uint32
		rest                   [4]uint32
		colours                [4]byte
	}{size: 40, w: int32(w), h: -int32(h), planes: 1, bits: 32}
	var bits unsafe.Pointer
	bmp, _, _ := pCreateDIBSection.Call(screen, uintptr(unsafe.Pointer(&info)), 0, uintptr(unsafe.Pointer(&bits)), 0, 0)
	if bmp == 0 || bits == nil {
		return errors.New("Windows gave no picture.")
	}
	defer func() { _, _, _ = pDeleteObject.Call(bmp) }()
	old, _, _ := pSelectObject.Call(mem, bmp)
	defer func() { _, _, _ = pSelectObject.Call(mem, old) }()
	if ok, _, _ := pBitBlt.Call(mem, 0, 0, uintptr(w), uintptr(h), screen, uintptr(r.left), uintptr(r.top), 0x00CC0020|0x40000000); ok == 0 {
		return errors.New("Windows gave no picture.")
	}
	pointer(mem, r)
	_, _, _ = pGdiFlush.Call()
	if cap(into.Pix) < w*h*4 {
		into.Pix = make([]byte, w*h*4)
	}
	into.W, into.H, into.Pix = w, h, into.Pix[:w*h*4]
	copy(into.Pix, unsafe.Slice((*byte)(bits), w*h*4))
	return nil
}

// pointer draws the mouse into the picture: Windows leaves it out.
func pointer(dc uintptr, r rect) {
	c := struct {
		size, flags uint32
		cursor      uintptr
		at          point
	}{}
	c.size = uint32(unsafe.Sizeof(c))
	if ok, _, _ := pGetCursorInfo.Call(uintptr(unsafe.Pointer(&c))); ok == 0 || c.flags != 1 || c.cursor == 0 {
		return
	}
	var i struct {
		icon        int32
		hotX, hotY  uint32
		mask, color uintptr
	}
	if ok, _, _ := pGetIconInfo.Call(c.cursor, uintptr(unsafe.Pointer(&i))); ok != 0 {
		for _, b := range []uintptr{i.mask, i.color} {
			if b != 0 {
				_, _, _ = pDeleteObject.Call(b)
			}
		}
	}
	_, _, _ = pDrawIconEx.Call(dc, uintptr(c.at.x-r.left-int32(i.hotX)), uintptr(c.at.y-r.top-int32(i.hotY)), c.cursor, 0, 0, 0, 0, 3)
}

// MARK: what's there

func on(n int, x, y float64) (point, bool) {
	r, ok := display(n)
	if !ok {
		return point{}, false
	}
	w, h := float64(r.right-r.left), float64(r.bottom-r.top)
	return point{r.left + int32(min(x*w, w-1)), r.top + int32(min(y*h, h-1))}, true
}

func (d *winDesk) At(n int, x, y float64) Spot {
	p, ok := on(n, x, y)
	if !ok {
		return Spot{}
	}
	under, _, _ := pWindowFromPoint.Call(uintptr(uint32(p.x)) | uintptr(uint32(p.y))<<32)
	return d.spot(under, func(s *seer) uintptr { return s.at(p) })
}

func (d *winDesk) Focus() Spot {
	front, _, _ := pGetForegroundWindow.Call()
	at := front
	// the field itself, for its style, where a program doesn't answer
	var g struct {
		size, flags                                 uint32
		active, focus, capture, menu, moving, caret uintptr
		at                                          rect
	}
	g.size = uint32(unsafe.Sizeof(g))
	thread, _, _ := pGetWindowThread.Call(front, 0)
	if ok, _, _ := pGetGUIThreadInfo.Call(thread, uintptr(unsafe.Pointer(&g))); ok != 0 && g.focus != 0 {
		at = g.focus
	}
	return d.spot(at, func(s *seer) uintptr { return s.focus() })
}

func (d *winDesk) spot(hwnd uintptr, find func(*seer) uintptr) Spot {
	var s Spot
	if hwnd == 0 {
		return s
	}
	top, _, _ := pGetAncestor.Call(hwnd, 2)
	if top == 0 {
		top = hwnd
	}
	s.hwnd, s.Title = top, plainLine(windowText(top), 200)
	var pid uint32
	_, _, _ = pGetWindowThread.Call(top, uintptr(unsafe.Pointer(&pid)))
	s.App = program(pid)
	if e, ok := d.see(find); ok {
		s.Name, s.ID, s.Kind, s.Password, s.Known = plainLine(e.name, 200), plainLine(e.id, 80), e.kind, e.password, true
		if s.App == "applicationframehost" || s.App == "" { // a frame around an app from the store
			if p := program(e.pid); p != "" {
				s.App = p
			}
		}
	}
	class := windowClassName(hwnd)
	if style, _, _ := pGetWindowLong.Call(hwnd, ^uintptr(15)); strings.EqualFold(class, "Edit") || strings.Contains(strings.ToLower(class), ".edit.") {
		s.Password = s.Password || style&0x20 != 0
	}
	return s
}

func windowText(h uintptr) string {
	b := make([]uint16, 300)
	n, _, _ := pGetWindowText.Call(h, uintptr(unsafe.Pointer(&b[0])), uintptr(len(b)))
	return windows.UTF16ToString(b[:n])
}

func windowClassName(h uintptr) string {
	b := make([]uint16, 100)
	n, _, _ := pGetClassName.Call(h, uintptr(unsafe.Pointer(&b[0])), uintptr(len(b)))
	return windows.UTF16ToString(b[:n])
}

func program(pid uint32) string {
	if pid == 0 {
		return ""
	}
	h, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if err != nil {
		return ""
	}
	defer windows.CloseHandle(h)
	b := make([]uint16, 1024)
	n := uint32(len(b))
	if windows.QueryFullProcessImageName(h, 0, &b[0], &n) != nil {
		return ""
	}
	name := strings.ToLower(filepath.Base(windows.UTF16ToString(b[:n])))
	return strings.TrimSuffix(name, ".exe")
}

// MARK: UI Automation

// seer asks UI Automation, on a thread of its own. The numbers are the places of its functions in
// UIAutomationClient.h.
type seer struct{ uia, walker uintptr }

type element struct {
	name, id, kind string
	password       bool
	pid            uint32
}

func method(o uintptr, n int, args ...uintptr) (uintptr, bool) {
	table := *(**[80]uintptr)(at(o))
	r, _, _ := syscall.SyscallN(table[n], append([]uintptr{o}, args...)...)
	return r, int32(r) >= 0
}

// at is a pointer Windows gave us: it isn't Go's memory, so nothing moves it.
func at(p uintptr) unsafe.Pointer { return *(*unsafe.Pointer)(unsafe.Pointer(&p)) }

func release(o uintptr) {
	if o != 0 {
		_, _ = method(o, 2)
	}
}

func newSeer() *seer {
	_ = windows.CoInitializeEx(0, windows.COINIT_MULTITHREADED)
	class := windows.GUID{Data1: 0xff48dba4, Data2: 0x60ef, Data3: 0x4201, Data4: [8]byte{0xaa, 0x87, 0x54, 0x10, 0x3e, 0xef, 0x59, 0x4e}}
	face := windows.GUID{Data1: 0x30cbe57d, Data2: 0xd9d0, Data3: 0x452a, Data4: [8]byte{0xab, 0x13, 0x7a, 0xc5, 0xac, 0x48, 0x25, 0xee}}
	s := &seer{}
	r, _, _ := pCoCreateInstance.Call(uintptr(unsafe.Pointer(&class)), 0, 1, uintptr(unsafe.Pointer(&face)), uintptr(unsafe.Pointer(&s.uia)))
	if int32(r) < 0 || s.uia == 0 {
		return &seer{}
	}
	if _, ok := method(s.uia, 14, uintptr(unsafe.Pointer(&s.walker))); !ok {
		s.walker = 0
	}
	return s
}

func (s *seer) at(p point) uintptr {
	var e uintptr
	if _, ok := method(s.uia, 7, uintptr(uint32(p.x))|uintptr(uint32(p.y))<<32, uintptr(unsafe.Pointer(&e))); !ok {
		return 0
	}
	return e
}

func (s *seer) focus() uintptr {
	var e uintptr
	if _, ok := method(s.uia, 8, uintptr(unsafe.Pointer(&e))); !ok {
		return 0
	}
	return e
}

func text(o uintptr, n int) string {
	var b uintptr
	if _, ok := method(o, n, uintptr(unsafe.Pointer(&b))); !ok || b == 0 {
		return ""
	}
	defer func() { _, _, _ = pSysFreeString.Call(b) }()
	l, _, _ := pSysStringLen.Call(b)
	return windows.UTF16ToString(unsafe.Slice((*uint16)(at(b)), min(int(l), 2000)))
}

var kinds = map[int32]string{50000: "button", 50002: "check", 50003: "combo", 50004: "edit", 50005: "link", 50006: "image", 50007: "item", 50009: "menu",
	50010: "menu", 50011: "menuitem", 50013: "radio", 50014: "scroll", 50015: "slider", 50016: "spinner", 50019: "tab", 50020: "text", 50024: "tree",
	50026: "group", 50027: "scroll", 50029: "item", 50030: "document", 50031: "split", 50032: "window", 50033: "pane", 50035: "item"}

// read says what something is, and lets go of it. A picture or a word on a button is the button.
func (s *seer) read(e uintptr) element {
	out := element{}
	for step := 0; e != 0; step++ {
		var kind, secret, pid int32
		_, _ = method(e, 21, uintptr(unsafe.Pointer(&kind)))
		_, _ = method(e, 35, uintptr(unsafe.Pointer(&secret)))
		k := kinds[kind]
		if k == "" {
			k = "other"
		} else if k == "document" && webPlace(text(e, 40), text(e, 30)) {
			k = "pane"
		}
		presses := k == "button" || k == "split" || k == "link" || k == "menuitem" || k == "check" || k == "radio" || k == "tab"
		if step == 0 || presses {
			said := out.name
			out.kind, out.name, out.id = k, text(e, 23), text(e, 29)
			if step > 0 && said != "" && !strings.Contains(out.name, said) {
				out.name = strings.TrimSpace(out.name + " " + said) // what's written on it counts too
			}
			_, _ = method(e, 20, uintptr(unsafe.Pointer(&pid)))
			out.pid = uint32(pid)
		}
		out.password = out.password || secret != 0
		inside := k == "text" || k == "image" || k == "group" || k == "other"
		if presses || !inside || step == 3 || s.walker == 0 {
			break
		}
		var up uintptr
		if _, ok := method(s.walker, 3, e, uintptr(unsafe.Pointer(&up))); !ok {
			up = 0
		}
		release(e)
		e = up
	}
	release(e)
	return out
}

// see asks and waits a moment: a program that hangs doesn't answer.
func (d *winDesk) see(find func(*seer) uintptr) (element, bool) {
	d.mu.Lock()
	if d.asks == nil {
		d.asks = make(chan func(*seer))
		go func(asks <-chan func(*seer)) {
			runtime.LockOSThread()
			s := newSeer()
			for f := range asks {
				f(s)
			}
		}(d.asks)
	}
	asks := d.asks
	d.mu.Unlock()
	type found struct {
		e  element
		ok bool
	}
	back := make(chan found, 1)
	late := time.NewTimer(2 * time.Second)
	defer late.Stop()
	select {
	case asks <- func(s *seer) {
		if s.uia == 0 {
			back <- found{}
			return
		}
		e := find(s)
		if e == 0 {
			back <- found{}
			return
		}
		back <- found{s.read(e), true}
	}:
	case <-late.C:
		return element{}, false
	}
	select {
	case f := <-back:
		return f.e, f.ok
	case <-late.C:
		return element{}, false
	}
}

// MARK: doing

type mouseInput struct {
	kind              uint32
	_                 uint32
	dx, dy            int32
	data, flags, time uint32
	_                 uint32
	extra             uintptr
}

type keyInput struct {
	kind        uint32
	_           uint32
	key, scan   uint16
	flags, time uint32
	_           uint32
	extra       uintptr
	_           [8]byte
}

var errBlocked = errors.New("Windows didn't let that through.")

func send[T mouseInput | keyInput](in ...T) error {
	if len(in) == 0 {
		return nil
	}
	n, _, _ := pSendInput.Call(uintptr(len(in)), uintptr(unsafe.Pointer(&in[0])), unsafe.Sizeof(in[0]))
	if int(n) != len(in) {
		return errBlocked
	}
	return nil
}

// move says where the mouse goes, in parts of all screens together.
func move(p point, flags, data uint32) mouseInput {
	metric := func(n uintptr) int64 { v, _, _ := pGetSystemMetrics.Call(n); return int64(int32(v)) }
	left, top, w, h := metric(76), metric(77), max(metric(78), 2), max(metric(79), 2)
	place := func(v, from, size int64) int32 { return int32(((v-from)*65536 + size/2) / size) }
	return mouseInput{dx: place(int64(p.x), left, w), dy: place(int64(p.y), top, h), data: data, flags: flags | 0x0001 | 0x8000 | 0x4000}
}

func (d *winDesk) Do(ctx context.Context, a Act) error {
	if locked() {
		return errors.New("The PC is locked, or Windows asks something there itself.")
	}
	p, ok := on(a.Screen, a.X, a.Y)
	if !ok {
		return errors.New("That screen is gone.")
	}
	const leftDown, leftUp, rightDown, rightUp, wheel = 0x2, 0x4, 0x8, 0x10, 0x800
	press := func(down, up uint32) error {
		if err := send(move(p, 0, 0)); err != nil {
			return err
		}
		if !sleep(ctx, ctx, 40*time.Millisecond) {
			return ctx.Err()
		}
		return send(move(p, down, 0), move(p, up, 0))
	}
	switch a.Do {
	case "click":
		return press(leftDown, leftUp)
	case "right":
		return press(rightDown, rightUp)
	case "double":
		if err := press(leftDown, leftUp); err != nil {
			return err
		}
		return send(move(p, leftDown, 0), move(p, leftUp, 0))
	case "drag":
		to, ok := on(a.Screen, a.X2, a.Y2)
		if !ok {
			return errors.New("That screen is gone.")
		}
		if err := send(move(p, 0, 0), move(p, leftDown, 0)); err != nil {
			return err
		}
		defer func() { _ = send(mouseInput{flags: leftUp}) }() // whatever happens, it's let go
		const steps = 16
		for i := int32(1); i <= steps; i++ {
			if !sleep(ctx, ctx, 12*time.Millisecond) {
				return ctx.Err()
			}
			if err := send(move(point{p.x + (to.x-p.x)*i/steps, p.y + (to.y-p.y)*i/steps}, 0, 0)); err != nil {
				return err
			}
		}
		sleep(ctx, ctx, 60*time.Millisecond)
		return nil
	case "scroll":
		return send(move(p, 0, 0), move(p, wheel, uint32(int32(-a.By*120))))
	case "key":
		keys := codes(a.Keys)
		var in []keyInput
		for _, k := range keys {
			in = append(in, keyInput{kind: 1, key: k, flags: extended(k)})
		}
		for _, k := range slices.Backward(keys) {
			in = append(in, keyInput{kind: 1, key: k, flags: extended(k) | 2})
		}
		return send(in...)
	case "type":
		front, _, _ := pGetForegroundWindow.Call()
		for _, r := range strings.ReplaceAll(a.Text, "\r\n", "\n") {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			// the yes was for that window: Enter isn't pressed in one that came up meanwhile
			if now, _, _ := pGetForegroundWindow.Call(); now != front && (r == '\n' || r == '\r' || r == '\t') {
				return errors.New("Another window came to the front, so only part of it was typed.")
			}
			var in []keyInput
			switch r {
			case '\n', '\r':
				in = []keyInput{{kind: 1, key: 0x0d}, {kind: 1, key: 0x0d, flags: 2}}
			case '\t':
				in = []keyInput{{kind: 1, key: 0x09}, {kind: 1, key: 0x09, flags: 2}}
			default:
				for _, u := range utf16.Encode([]rune{r}) {
					in = append(in, keyInput{kind: 1, scan: u, flags: 4}, keyInput{kind: 1, scan: u, flags: 4 | 2})
				}
			}
			if err := send(in...); err != nil {
				return err
			}
			time.Sleep(3 * time.Millisecond) // some programs lose letters that come faster
		}
		return nil
	}
	return errors.New("There's no such step.")
}

// the arrows and their neighbours, not those on the number pad
func extended(k uint16) uint32 {
	if k >= 0x21 && k <= 0x28 || k == 0x2d || k == 0x2e || k == 0x5b {
		return 1
	}
	return 0
}
