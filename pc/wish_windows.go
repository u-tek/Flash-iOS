package main

import (
	"os/exec"
	"strconv"
)

// aloneWithChildren keeps what's started out of sight, and stops it with everything it started.
func aloneWithChildren(c *exec.Cmd) {
	hideWindow(c)
	c.Cancel = func() error {
		k := exec.Command("taskkill", "/T", "/F", "/PID", strconv.Itoa(c.Process.Pid))
		hideWindow(k)
		if k.Run() == nil {
			return nil
		}
		return c.Process.Kill()
	}
}
