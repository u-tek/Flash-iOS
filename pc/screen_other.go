//go:build !windows

package main

import (
	"context"
	"errors"
)

// Only Windows' screen can be seen and steered.
type noDesk struct{}

func theDesk() Desk { return noDesk{} }

func (noDesk) Able() bool                        { return false }
func (noDesk) Open(func(string)) (string, error) { return "", errors.New("Only on Windows.") }
func (noDesk) Close()                            {}
func (noDesk) Watch(bool)                        {}
func (noDesk) Displays() []Display               { return []Display{} }
func (noDesk) Look(int, *Shot) error             { return errors.New("Only on Windows.") }
func (noDesk) At(int, float64, float64) Spot     { return Spot{} }
func (noDesk) Focus() Spot                       { return Spot{} }
func (noDesk) Do(context.Context, Act) error     { return errors.New("Only on Windows.") }
