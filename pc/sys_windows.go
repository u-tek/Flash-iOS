package main

import (
	"os"
	"os/exec"
	"runtime"
	"sync"
	"syscall"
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
