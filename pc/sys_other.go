//go:build !windows

package main

import (
	"errors"
	"log"
	"os/exec"
)

func openPage(url string)             { log.Print("open ", url) }
func hideWindow(*exec.Cmd)            {}
func tieToUs(*exec.Cmd)               {}
func stayAwake(bool)                  {}
func startsWithComputer() bool        { return false }
func startWithComputer(on bool) error { return errors.New("Only on Windows.") }

// firewallOpen is nil where there's nothing to open.
func firewallOpen() *bool { return nil }

func openFirewall(int) error { return nil }
