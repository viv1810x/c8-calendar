package main

import (
	"crypto/rand"
	"crypto/sha1"
	"embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// The calendar screens are the same ones C8 Calendar Server serves (copied from Server/web at build time by build.sh),
// packed into the app so it works without a browser and without being online.
//
//go:embed web
var webFiles embed.FS

// bridge serves the screens to the app window and turns their requests into CalDAV calls to the user's server.
type bridge struct {
	token   string
	addr    string
	cfgPath string

	up      *updater
	mu      sync.Mutex
	cfg     desktopConfig
	calURLs map[string]string // calendar id -> remote URL
}

type desktopConfig struct {
	Server          string `json:"server"`
	Home            string `json:"home"`
	User            string `json:"user"`
	AllowSelfSigned bool   `json:"allowSelfSigned"`
}

func newBridge() *bridge {
	b := make([]byte, 24)
	rand.Read(b)
	dir := configDir
	if dir == "" {
		base, err := os.UserConfigDir()
		if err != nil {
			base = "."
		}
		dir = filepath.Join(base, "C8 Calendar")
	}
	os.MkdirAll(dir, 0o700)
	br := &bridge{token: hex.EncodeToString(b), cfgPath: filepath.Join(dir, "desktop.json"), calURLs: map[string]string{}, up: newUpdater()}
	if data, err := os.ReadFile(br.cfgPath); err == nil {
		json.Unmarshal(data, &br.cfg)
	}
	return br
}

func (b *bridge) saveConfig() {
	data, _ := json.MarshalIndent(b.cfg, "", "  ")
	os.WriteFile(b.cfgPath, data, 0o600)
}

// listen starts the local service on a random loopback port.
func (b *bridge) listen(port string) (net.Listener, error) {
	// Right after an update the previous copy may still hold a fixed port for a moment, so retry briefly.
	var ln net.Listener
	var err error
	for i := 0; i < 25; i++ {
		if ln, err = net.Listen("tcp", "127.0.0.1:"+port); err == nil || port == "0" {
			break
		}
		time.Sleep(200 * time.Millisecond)
	}
	if err != nil {
		return nil, err
	}
	b.addr = ln.Addr().String()
	return ln, nil
}

func (b *bridge) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// Only this app's own window may talk to the bridge (blocks DNS-rebinding tricks from websites).
	if r.Host != b.addr && r.Host != strings.Replace(b.addr, "127.0.0.1", "localhost", 1) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	p := r.URL.Path
	if !strings.HasPrefix(p, "/api/") && !strings.HasPrefix(p, "/dav/") && !strings.HasPrefix(p, "/__desktop/") {
		b.serveScreens(w, r)
		return
	}
	if r.Header.Get("X-C8-Token") != b.token {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	// Updates don't need a calendar account.
	switch {
	case p == "/__desktop/update" && r.Method == http.MethodGet:
		jsonOut(w, 200, b.up.status(r.URL.Query().Get("force") == "1"))
		return
	case p == "/__desktop/update/install" && r.Method == http.MethodPost:
		restart, err := b.up.install()
		if err != nil {
			jsonOut(w, 500, map[string]string{"error": err.Error()})
			return
		}
		jsonOut(w, 200, map[string]bool{"ok": true, "restart": restart})
		go func() {
			if restart {
				b.up.restart()
			}
			// The Windows installer replaces the app itself; step out of its way.
			time.Sleep(time.Second)
			os.Exit(0)
		}()
		return
	}
	user, pass, ok := r.BasicAuth()
	if !ok {
		jsonOut(w, 401, map[string]string{"error": "sign in"})
		return
	}
	switch {
	case p == "/__desktop/connect" && r.Method == http.MethodPost:
		b.connect(w, r, user, pass)
	case p == "/__desktop/disconnect" && r.Method == http.MethodPost:
		b.mu.Lock()
		b.cfg = desktopConfig{}
		b.calURLs = map[string]string{}
		b.saveConfig()
		b.mu.Unlock()
		jsonOut(w, 200, map[string]bool{"ok": true})
	default:
		b.mu.Lock()
		cfg := b.cfg
		b.mu.Unlock()
		if cfg.Home == "" {
			jsonOut(w, 409, map[string]string{"error": "not connected"})
			return
		}
		c := newDAVClient(user, pass, cfg.AllowSelfSigned)
		b.api(w, r, c, cfg)
	}
}

func (b *bridge) serveScreens(w http.ResponseWriter, r *http.Request) {
	sub, _ := fs.Sub(webFiles, "web")
	if r.URL.Path == "/" || r.URL.Path == "/index.html" {
		page, err := fs.ReadFile(sub, "index.html")
		if err != nil {
			http.Error(w, "missing screens (run build.sh)", 500)
			return
		}
		b.mu.Lock()
		boot, _ := json.Marshal(map[string]any{"token": b.token, "server": b.cfg.Server, "user": b.cfg.User, "platform": platformName(), "version": version, "updates": b.up.repo != ""})
		b.mu.Unlock()
		inject := `<script>window.__C8_DESKTOP=` + string(boot) + `;</script>`
		html := strings.Replace(string(page), "<script src=\"ics.js\">", inject+"<script src=\"ics.js\">", 1)
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		io.WriteString(w, html)
		return
	}
	http.FileServer(http.FS(sub)).ServeHTTP(w, r)
}

func (b *bridge) connect(w http.ResponseWriter, r *http.Request, user, pass string) {
	var body struct {
		URL             string `json:"url"`
		AllowSelfSigned bool   `json:"allowSelfSigned"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body) != nil || body.URL == "" {
		jsonOut(w, 400, map[string]string{"error": "Enter the server address."})
		return
	}
	if u, err := url.Parse(body.URL); err != nil || u.Host == "" {
		jsonOut(w, 400, map[string]string{"error": "That server address doesn't look right."})
		return
	}
	c := newDAVClient(user, pass, body.AllowSelfSigned)
	home, err := c.homeSet(body.URL)
	if err == nil {
		_, err = c.calendars(home)
	}
	if err != nil {
		code := 502
		if errors.Is(err, errUnauthorized) {
			code = 401
		} else if errors.Is(err, errRateLimited) {
			code = 429
		}
		jsonOut(w, code, map[string]string{"error": friendly(err)})
		return
	}
	b.mu.Lock()
	b.cfg = desktopConfig{Server: body.URL, Home: home, User: user, AllowSelfSigned: body.AllowSelfSigned}
	b.calURLs = map[string]string{}
	b.saveConfig()
	b.mu.Unlock()
	jsonOut(w, 200, map[string]any{"ok": true, "home": home})
}

func calID(u string) string {
	h := sha1.Sum([]byte(u))
	return base64.RawURLEncoding.EncodeToString(h[:9])
}

// calURL maps an id back to the remote calendar, listing calendars again if needed (e.g. right after a restart).
func (b *bridge) calURL(c *davClient, cfg desktopConfig, id string) (string, error) {
	b.mu.Lock()
	u, ok := b.calURLs[id]
	b.mu.Unlock()
	if ok {
		return u, nil
	}
	cals, err := c.calendars(cfg.Home)
	if err != nil {
		return "", err
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	for _, cal := range cals {
		b.calURLs[calID(cal.URL)] = cal.URL
	}
	if u, ok := b.calURLs[id]; ok {
		return u, nil
	}
	return "", &davError{404, id}
}

// api implements the same small JSON API as C8 Calendar Server, on top of any CalDAV server.
func (b *bridge) api(w http.ResponseWriter, r *http.Request, c *davClient, cfg desktopConfig) {
	parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
	fail := func(err error) {
		code := 502
		var de *davError
		if errors.Is(err, errUnauthorized) {
			code = 401
		} else if errors.Is(err, errRateLimited) {
			code = 429
		} else if errors.As(err, &de) && de.Code == 404 {
			code = 404
		}
		jsonOut(w, code, map[string]string{"error": friendly(err)})
	}
	switch {
	case r.URL.Path == "/api/me":
		if _, _, err := c.propfind(cfg.Home, "0", "<d:resourcetype/>"); err != nil {
			fail(err)
			return
		}
		jsonOut(w, 200, map[string]string{"user": cfg.User, "server": cfg.Server, "version": version})

	case r.URL.Path == "/api/calendars" && r.Method == http.MethodGet:
		cals, err := c.calendars(cfg.Home)
		if err != nil {
			fail(err)
			return
		}
		out := []map[string]any{}
		b.mu.Lock()
		for _, cal := range cals {
			id := calID(cal.URL)
			b.calURLs[id] = cal.URL
			color := cal.Color
			if color == "" {
				color = "#2F6FED"
			}
			change := cal.Tag
			if change == "" {
				change = "untracked" // server has no change tag: the app refetches on every sync
			}
			out = append(out, map[string]any{"id": id, "name": cal.Name, "color": color, "change": change,
				"components": cal.Components, "readOnly": cal.ReadOnly, "href": "/dav/" + id + "/"})
		}
		b.mu.Unlock()
		jsonOut(w, 200, out)

	case r.URL.Path == "/api/calendars" && r.Method == http.MethodPost:
		var body struct{ Name, Color string }
		if json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body) != nil || strings.TrimSpace(body.Name) == "" {
			jsonOut(w, 400, map[string]string{"error": "name required"})
			return
		}
		u, err := c.makeCalendar(cfg.Home, strings.TrimSpace(body.Name), body.Color)
		if err != nil {
			fail(err)
			return
		}
		id := calID(u)
		b.mu.Lock()
		b.calURLs[id] = u
		b.mu.Unlock()
		jsonOut(w, 201, map[string]string{"id": id, "href": "/dav/" + id + "/"})

	case len(parts) == 3 && parts[1] == "calendars" && r.Method == http.MethodPatch:
		var body struct{ Name, Color *string }
		json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body)
		u, err := b.calURL(c, cfg, parts[2])
		if err == nil {
			err = c.patchCalendar(u, body.Name, body.Color)
		}
		if err != nil {
			fail(err)
			return
		}
		jsonOut(w, 200, map[string]bool{"ok": true})

	case len(parts) == 4 && parts[1] == "calendars" && parts[3] == "objects" && r.Method == http.MethodGet:
		u, err := b.calURL(c, cfg, parts[2])
		if err != nil {
			fail(err)
			return
		}
		objs, err := c.objects(u)
		if err != nil {
			fail(err)
			return
		}
		out := make([]map[string]string, 0, len(objs))
		for _, o := range objs {
			out = append(out, map[string]string{"name": o.Name, "etag": o.ETag, "ics": o.ICS, "href": "/dav/" + parts[2] + "/" + url.PathEscape(o.Name)})
		}
		jsonOut(w, 200, out)

	case len(parts) == 3 && parts[0] == "dav" && (r.Method == http.MethodPut || r.Method == http.MethodDelete):
		cal, err := b.calURL(c, cfg, parts[1])
		if err != nil {
			fail(err)
			return
		}
		name, _ := url.PathUnescape(parts[2])
		target := strings.TrimSuffix(cal, "/") + "/" + url.PathEscape(name)
		hdr := map[string]string{}
		for _, h := range []string{"If-Match", "If-None-Match"} {
			if v := r.Header.Get(h); v != "" {
				hdr[h] = v
			}
		}
		var body []byte
		if r.Method == http.MethodPut {
			body, _ = io.ReadAll(io.LimitReader(r.Body, 10<<20))
			hdr["Content-Type"] = "text/calendar; charset=utf-8"
		}
		res, _, err := c.do(r.Method, target, body, hdr)
		if err != nil {
			fail(err)
			return
		}
		if et := res.Header.Get("ETag"); et != "" {
			w.Header().Set("ETag", et)
		}
		w.WriteHeader(res.StatusCode)

	default:
		http.NotFound(w, r)
	}
}

// Shown when something answered but it isn't a calendar server (a website, a dashboard, a wrong port…).
const noServerHint = "No calendar server answered at this address. C8 Calendar needs a calendar server to sync with: " +
	"C8 Calendar Server (free, install it on any computer) or Nextcloud with its Calendar app (or iCloud / another CalDAV server). " +
	"Check the address and port — C8 Calendar Server uses port 5232. Setup: github.com/viv1810x/c8-calendar"

const rateLimitedMsg = "Too many wrong sign-ins from this device, so the server is pausing it. Wait 10 minutes, check the password, and try again."

func friendly(err error) string {
	var de *davError
	switch {
	case errors.Is(err, errRateLimited):
		return rateLimitedMsg
	case errors.Is(err, errUnauthorized):
		return "The username or password was rejected. Nextcloud with two-step login needs an app password (Settings → Security), and iCloud needs an app-specific password from account.apple.com."
	case errors.As(err, &de) && (de.Code == 400 || de.Code == 404 || de.Code == 405 || de.Code == 501):
		return noServerHint
	case errors.As(err, &de):
		return "The server answered " + http.StatusText(de.Code) + ". Check the address."
	case strings.Contains(err.Error(), "no CalDAV calendars"):
		return noServerHint
	default:
		var ne net.Error
		if errors.As(err, &ne) {
			return "Nothing answered at that address. Make sure your calendar server (C8 Calendar Server or Nextcloud) is running there, and check the address and port (C8 Calendar Server uses 5232)."
		}
		return err.Error()
	}
}

func jsonOut(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

func logf(format string, a ...any) { log.Printf(format, a...) }
