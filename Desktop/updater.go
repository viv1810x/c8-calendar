package main

import (
	"archive/tar"
	"archive/zip"
	"bufio"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Self-updater for the Windows and Linux apps. New versions are GitHub Releases tagged "apps-vX.Y.Z"
// in updateRepo (set at build time). Every download is checked against the release's SHA256SUMS.

var updateRepo = "" // e.g. "yourname/c8-calendar", set with -ldflags "-X main.updateRepo=..."

const githubAPI = "https://api.github.com"

type ghRelease struct {
	Tag        string    `json:"tag_name"`
	Name       string    `json:"name"`
	Body       string    `json:"body"`
	Draft      bool      `json:"draft"`
	Prerelease bool      `json:"prerelease"`
	Published  time.Time `json:"published_at"`
	HTMLURL    string    `json:"html_url"`
	Assets     []struct {
		Name string `json:"name"`
		URL  string `json:"browser_download_url"`
		Size int64  `json:"size"`
	} `json:"assets"`
}

type updateInfo struct {
	Current   string    `json:"current"`
	Latest    string    `json:"latest,omitempty"`
	Available bool      `json:"available"`
	Notes     string    `json:"notes,omitempty"`
	Page      string    `json:"page,omitempty"`
	Asset     string    `json:"asset,omitempty"`
	Kind      string    `json:"kind"` // how this copy was installed: windows-installer, windows-portable, linux-deb, linux-tar
	CanAuto   bool      `json:"canAuto"`
	Checked   time.Time `json:"checked"`
	Error     string    `json:"error,omitempty"`
	Enabled   bool      `json:"enabled"`
	assetURL  string
	sumsURL   string
}

type updater struct {
	api     string // GitHub API base (tests point this elsewhere)
	repo    string
	self    string // path of the running program
	client  *http.Client
	mu      sync.Mutex
	last    updateInfo
	running bool
}

func newUpdater() *updater {
	self, _ := os.Executable()
	if p, err := filepath.EvalSymlinks(self); err == nil {
		self = p
	}
	u := &updater{api: githubAPI, repo: updateRepo, self: self, client: &http.Client{Timeout: 10 * time.Minute}}
	if v := os.Getenv("C8CAL_UPDATE_REPO"); v != "" {
		u.repo = v
	}
	if v := os.Getenv("C8CAL_UPDATE_API"); v != "" {
		u.api = strings.TrimSuffix(v, "/")
	}
	u.cleanupOld()
	return u
}

// installKind works out how this copy was installed, which decides how it updates.
func (u *updater) installKind() string {
	switch runtime.GOOS {
	case "windows":
		if _, err := os.Stat(filepath.Join(filepath.Dir(u.self), "unins000.exe")); err == nil {
			return "windows-installer"
		}
		return "windows-portable"
	case "linux":
		if strings.HasPrefix(u.self, "/usr/") {
			return "linux-deb"
		}
		return "linux-tar"
	default:
		return "unix-tar" // macOS builds of this app are for testing; the real Mac app updates itself in Swift
	}
}

func (u *updater) assetName(v string) string {
	arch := runtime.GOARCH
	switch u.installKind() {
	case "windows-installer":
		return "C8-Calendar-" + v + "-windows-setup.exe"
	case "windows-portable":
		return "C8-Calendar-" + v + "-windows-portable.zip"
	case "linux-deb":
		a := arch
		if a == "arm" {
			a = "armhf"
		}
		return "c8-calendar_" + v + "_" + a + ".deb"
	default:
		return "C8-Calendar-" + v + "-" + runtime.GOOS + "-" + arch + ".tar.gz"
	}
}

// newer reports whether version a is newer than b ("1.10.0" > "1.9.2").
func newer(a, b string) bool {
	pa, pb := strings.Split(strings.TrimPrefix(a, "v"), "."), strings.Split(strings.TrimPrefix(b, "v"), ".")
	for i := 0; i < max(len(pa), len(pb)); i++ {
		var x, y int
		if i < len(pa) {
			x, _ = strconv.Atoi(strings.SplitN(pa[i], "-", 2)[0])
		}
		if i < len(pb) {
			y, _ = strconv.Atoi(strings.SplitN(pb[i], "-", 2)[0])
		}
		if x != y {
			return x > y
		}
	}
	return false
}

// check asks GitHub for the newest "apps-v*" release (the same repo may also hold server releases).
func (u *updater) check() updateInfo {
	info := updateInfo{Current: version, Kind: u.installKind(), Checked: time.Now(), Enabled: u.repo != ""}
	defer func() { u.mu.Lock(); u.last = info; u.mu.Unlock() }()
	if u.repo == "" {
		info.Error = "Updates aren't set up for this build."
		return info
	}
	req, _ := http.NewRequest("GET", u.api+"/repos/"+u.repo+"/releases?per_page=30", nil)
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "C8Calendar-Updater")
	res, err := u.client.Do(req)
	if err != nil {
		info.Error = "Can't reach GitHub to check for updates."
		return info
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		info.Error = fmt.Sprintf("GitHub answered %d.", res.StatusCode)
		return info
	}
	var rels []ghRelease
	if json.NewDecoder(res.Body).Decode(&rels) != nil {
		info.Error = "Unexpected answer from GitHub."
		return info
	}
	sort.Slice(rels, func(i, j int) bool {
		return newer(strings.TrimPrefix(rels[i].Tag, "apps-v"), strings.TrimPrefix(rels[j].Tag, "apps-v"))
	})
	for _, r := range rels {
		if r.Draft || r.Prerelease || !strings.HasPrefix(r.Tag, "apps-v") {
			continue
		}
		v := strings.TrimPrefix(r.Tag, "apps-v")
		info.Latest, info.Notes, info.Page = v, r.Body, r.HTMLURL
		if !newer(v, version) {
			return info
		}
		want := u.assetName(v)
		for _, a := range r.Assets {
			switch a.Name {
			case want:
				info.Asset, info.assetURL = a.Name, a.URL
			case "SHA256SUMS":
				info.sumsURL = a.URL
			}
		}
		info.Available = true
		info.CanAuto = info.assetURL != "" && info.sumsURL != "" && (info.Kind != "linux-deb" || hasCmd("pkexec"))
		return info
	}
	return info
}

func hasCmd(name string) bool { _, err := exec.LookPath(name); return err == nil }

func (u *updater) get(url string) ([]byte, error) {
	req, _ := http.NewRequest("GET", url, nil)
	req.Header.Set("User-Agent", "C8Calendar-Updater")
	res, err := u.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("download failed (%d)", res.StatusCode)
	}
	return io.ReadAll(io.LimitReader(res.Body, 500<<20))
}

// download fetches the asset and checks it against SHA256SUMS.
func (u *updater) download(info updateInfo) ([]byte, error) {
	sums, err := u.get(info.sumsURL)
	if err != nil {
		return nil, err
	}
	want := ""
	sc := bufio.NewScanner(bytes.NewReader(sums))
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) == 2 && strings.TrimPrefix(f[1], "*") == info.Asset {
			want = strings.ToLower(f[0])
		}
	}
	if want == "" {
		return nil, errors.New("the release has no checksum for " + info.Asset)
	}
	data, err := u.get(info.assetURL)
	if err != nil {
		return nil, err
	}
	got := sha256.Sum256(data)
	if hex.EncodeToString(got[:]) != want {
		return nil, errors.New("the download was damaged (checksum mismatch); nothing was changed")
	}
	return data, nil
}

// install downloads, verifies and applies the update. On success the caller restarts the app.
func (u *updater) install() (restart bool, err error) {
	u.mu.Lock()
	if u.running {
		u.mu.Unlock()
		return false, errors.New("an update is already being installed")
	}
	u.running = true
	u.mu.Unlock()
	defer func() { u.mu.Lock(); u.running = false; u.mu.Unlock() }()

	info := u.check()
	if !info.Available {
		return false, errors.New("you already have the newest version")
	}
	if !info.CanAuto {
		return false, errors.New("this copy can't update itself; download it from " + info.Page)
	}
	data, err := u.download(info)
	if err != nil {
		return false, err
	}
	switch info.Kind {
	case "windows-installer":
		setup := filepath.Join(os.TempDir(), info.Asset)
		if err := os.WriteFile(setup, data, 0o755); err != nil {
			return false, err
		}
		// The installer closes this app, upgrades it in place and starts the new version.
		return false, exec.Command(setup, "/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CLOSEAPPLICATIONS", "/RESTARTAPPLICATIONS").Start()
	case "windows-portable":
		bin, err := fromZip(data, ".exe")
		if err != nil {
			return false, err
		}
		return true, u.replaceSelf(bin)
	case "linux-deb":
		deb := filepath.Join(os.TempDir(), info.Asset)
		if err := os.WriteFile(deb, data, 0o644); err != nil {
			return false, err
		}
		// pkexec shows the system's password prompt.
		out, err := exec.Command("pkexec", "apt-get", "install", "-y", deb).CombinedOutput()
		if err != nil {
			return false, fmt.Errorf("install was cancelled or failed: %s", strings.TrimSpace(string(out)))
		}
		return true, nil
	default:
		bin, err := fromTarGz(data, "c8-calendar")
		if err != nil {
			return false, err
		}
		return true, u.replaceSelf(bin)
	}
}

// replaceSelf swaps the running program for the new one. Both Windows and Unix allow renaming a running file.
func (u *updater) replaceSelf(bin []byte) error {
	dir := filepath.Dir(u.self)
	tmp, err := os.CreateTemp(dir, ".c8-update-*")
	if err != nil {
		return fmt.Errorf("can't write next to the app (%v); download the update from GitHub instead", err)
	}
	if _, err := tmp.Write(bin); err != nil {
		tmp.Close()
		os.Remove(tmp.Name())
		return err
	}
	tmp.Close()
	os.Chmod(tmp.Name(), 0o755)
	old := u.self + ".old"
	os.Remove(old)
	if err := os.Rename(u.self, old); err != nil {
		os.Remove(tmp.Name())
		return err
	}
	if err := os.Rename(tmp.Name(), u.self); err != nil {
		os.Rename(old, u.self) // put the old one back
		return err
	}
	if runtime.GOOS != "windows" {
		os.Remove(old) // Windows keeps it until the next start (still in use)
	}
	return nil
}

func (u *updater) cleanupOld() { os.Remove(u.self + ".old") }

// restart starts the (new) program and ends this one.
func (u *updater) restart() {
	cmd := exec.Command(u.self, os.Args[1:]...)
	cmd.Start()
	time.Sleep(300 * time.Millisecond)
	os.Exit(0)
}

func fromZip(data []byte, suffix string) ([]byte, error) {
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return nil, err
	}
	for _, f := range zr.File {
		if strings.HasSuffix(strings.ToLower(f.Name), suffix) {
			rc, err := f.Open()
			if err != nil {
				return nil, err
			}
			defer rc.Close()
			return io.ReadAll(io.LimitReader(rc, 500<<20))
		}
	}
	return nil, errors.New("the update archive has no program in it")
}

func fromTarGz(data []byte, name string) ([]byte, error) {
	gz, err := gzip.NewReader(bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	tr := tar.NewReader(gz)
	for {
		h, err := tr.Next()
		if err != nil {
			return nil, errors.New("the update archive has no program in it")
		}
		if filepath.Base(h.Name) == name && h.Typeflag == tar.TypeReg {
			return io.ReadAll(io.LimitReader(tr, 500<<20))
		}
	}
}

// status returns the last check, checking again if it's older than a day.
func (u *updater) status(force bool) updateInfo {
	u.mu.Lock()
	last := u.last
	u.mu.Unlock()
	if force || last.Checked.IsZero() || time.Since(last.Checked) > 24*time.Hour {
		return u.check()
	}
	return last
}
