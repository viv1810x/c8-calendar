//go:build cgo

package main

import webview "github.com/webview/webview_go"

const hasWindow = true

// openWindow shows the app in a native window and returns when it is closed.
func openWindow(url string) {
	w := webview.New(false)
	defer w.Destroy()
	w.SetTitle("C8 Calendar")
	w.SetSize(1280, 820, webview.HintNone)
	w.SetSize(720, 520, webview.HintMin)
	w.Navigate(url)
	w.Run()
}
