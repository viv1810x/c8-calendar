// C8 Calendar for Windows and Linux (also builds on macOS): a native desktop app.
//
// It opens its own window (WebView2 on Windows, WebKitGTK on Linux, WebKit on macOS) showing the C8 Calendar
// screens packed inside the app, and connects straight to your calendar server over CalDAV — C8 Calendar Server,
// Nextcloud, iCloud or any other CalDAV server — so it shares one calendar with your iPhone, iPad, Mac and Watch.
package main

import (
	"flag"
	"fmt"
	"log"
	"net/http"
	"os"
	"runtime"
	"time"
)

var version = "1.0.0"

// configDir overrides where settings are kept (-config); empty means the normal per-user folder.
var configDir string

func platformName() string {
	switch runtime.GOOS {
	case "windows":
		return "Windows"
	case "darwin":
		return "macOS"
	default:
		return "Linux"
	}
}

func main() {
	headless := flag.Bool("headless", false, "run only the local service (for testing), no window")
	port := flag.String("port", "0", "local port (default: random)")
	showVersion := flag.Bool("version", false, "print the version")
	flag.StringVar(&configDir, "config", "", "settings folder (default: the per-user config folder)")
	flag.Parse()
	if *showVersion {
		fmt.Println(version)
		return
	}

	b := newBridge()
	ln, err := b.listen(*port)
	if err != nil {
		log.Fatal(err)
	}
	srv := &http.Server{Handler: b, ReadHeaderTimeout: 10 * time.Second}
	go srv.Serve(ln)
	appURL := "http://" + b.addr + "/"

	if *headless || !hasWindow {
		fmt.Println("C8 Calendar running at", appURL)
		if !hasWindow && !*headless {
			fmt.Println("(this build has no window support; open the address above)")
		}
		select {}
	}
	openWindow(appURL)
	srv.Close()
	os.Exit(0)
}
