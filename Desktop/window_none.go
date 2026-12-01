//go:build !cgo

package main

// Builds without a C compiler (used for quick cross-platform checks) run the local service only.
const hasWindow = false

func openWindow(string) {}
