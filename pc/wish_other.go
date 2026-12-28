//go:build !windows

package main

import (
	"os/exec"
	"syscall"
)

// aloneWithChildren stops what's started with everything it started.
func aloneWithChildren(c *exec.Cmd) {
	c.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	c.Cancel = func() error { return syscall.Kill(-c.Process.Pid, syscall.SIGKILL) }
}
