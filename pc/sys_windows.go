package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"runtime"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

func openPage(url string) {
	_ = exec.Command("rundll32", "url.dll,FileProtocolHandler", url).Start()
}

func hideWindow(c *exec.Cmd) {
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
}

// job ends the model's server with this app, also when this app is ended from the Task Manager.
var job = sync.OnceValue(func() windows.Handle {
	h, err := windows.CreateJobObject(nil, nil)
	if err != nil {
		return 0
	}
	var info windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION
	info.BasicLimitInformation.LimitFlags = windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	_, _ = windows.SetInformationJobObject(h, windows.JobObjectExtendedLimitInformation, uintptr(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info)))
	return h
})

func tieToUs(c *exec.Cmd) {
	p, err := windows.OpenProcess(windows.PROCESS_SET_QUOTA|windows.PROCESS_TERMINATE, false, uint32(c.Process.Pid))
	if err != nil {
		return
	}
	defer windows.CloseHandle(p)
	if h := job(); h != 0 {
		_ = windows.AssignProcessToJobObject(h, p)
	}
}

var awake = sync.OnceValue(func() chan bool {
	c := make(chan bool, 4)
	go func() {
		runtime.LockOSThread() // Windows remembers this per thread
		set := windows.NewLazySystemDLL("kernel32.dll").NewProc("SetThreadExecutionState")
		for on := range c {
			if on {
				_, _, _ = set.Call(0x80000001) // the computer stays on; the screen may go off
			} else {
				_, _, _ = set.Call(0x80000000)
			}
		}
	}()
	return c
})

func stayAwake(on bool) { awake() <- on }

// The rule lets this computer's own Tailscale network in, on this app's port, and nobody else.
const ruleName = "FlashMoE PC"

var firewall struct {
	sync.Mutex
	open bool
	at   time.Time
}

// firewallOpen says whether the rule is there.
func firewallOpen() *bool {
	firewall.Lock()
	defer firewall.Unlock()
	if !firewall.open && time.Since(firewall.at) > 3*time.Second {
		c := exec.Command("netsh", "advfirewall", "firewall", "show", "rule", "name="+ruleName)
		hideWindow(c)
		firewall.open, firewall.at = c.Run() == nil, time.Now()
	}
	open := firewall.open
	return &open
}

// openFirewall adds it. Windows asks the user first. Saying no to Windows' own question left rules
// that shut this app out: those go.
func openFirewall(port int) error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	netsh := "netsh advfirewall firewall "
	line := fmt.Sprintf(`/s /c "%sdelete rule name=all dir=in program="%s" & %sadd rule name="%s" dir=in action=allow protocol=TCP localport=%d remoteip=100.64.0.0/10,fd7a:115c:a1e0::/48 profile=any"`, netsh, exe, netsh, ruleName, port)
	verb, _ := windows.UTF16PtrFromString("runas")
	file, _ := windows.UTF16PtrFromString("cmd.exe")
	args, err := windows.UTF16PtrFromString(line)
	if err != nil {
		return err
	}
	if err := windows.ShellExecute(0, verb, file, args, nil, windows.SW_HIDE); err != nil {
		return errors.New("Windows didn't allow it.")
	}
	return nil
}

const runKey, runName = `Software\Microsoft\Windows\CurrentVersion\Run`, "FlashMoE-PC"

func startsWithComputer() bool {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	_, _, err = k.GetStringValue(runName)
	return err == nil
}

func startWithComputer(on bool) error {
	k, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()
	if !on {
		return k.DeleteValue(runName)
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	return k.SetStringValue(runName, `"`+exe+`" --quiet`)
}
