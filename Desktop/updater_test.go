package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func tarGz(name string, body []byte) []byte {
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	tw.WriteHeader(&tar.Header{Name: "c8-calendar/" + name, Mode: 0o755, Size: int64(len(body)), Typeflag: tar.TypeReg})
	tw.Write(body)
	tw.Close()
	gz.Close()
	return buf.Bytes()
}

// fakeGitHub serves a releases list plus assets, like api.github.com and its download URLs.
func fakeGitHub(t *testing.T, asset []byte, sumOverride string) *httptest.Server {
	var ts *httptest.Server
	name := fmt.Sprintf("C8-Calendar-9.9.9-%s-%s.tar.gz", runtime.GOOS, runtime.GOARCH)
	sum := sha256.Sum256(asset)
	sums := hex.EncodeToString(sum[:]) + "  " + name + "\n"
	if sumOverride != "" {
		sums = sumOverride + "  " + name + "\n"
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/repos/me/c8/releases", func(w http.ResponseWriter, r *http.Request) {
		rel := func(tag string, pre bool, assets ...string) map[string]any {
			list := []map[string]any{}
			for _, a := range assets {
				list = append(list, map[string]any{"name": a, "browser_download_url": ts.URL + "/dl/" + a, "size": 1})
			}
			return map[string]any{"tag_name": tag, "prerelease": pre, "html_url": ts.URL + "/r/" + tag, "body": "notes for " + tag, "assets": list}
		}
		json.NewEncoder(w).Encode([]any{
			rel("v5.0.0", false, "server.bin"),            // a server release in the same repo: ignored
			rel("apps-v0.5.0", false),                     // older
			rel("apps-v10.0.0-beta", true, name),          // pre-release: ignored
			rel("apps-v9.9.9", false, name, "SHA256SUMS"), // the one
		})
	})
	mux.HandleFunc("/dl/"+name, func(w http.ResponseWriter, r *http.Request) { w.Write(asset) })
	mux.HandleFunc("/dl/SHA256SUMS", func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, sums) })
	ts = httptest.NewServer(mux)
	t.Cleanup(ts.Close)
	return ts
}

func testUpdater(t *testing.T, ts *httptest.Server) (*updater, string) {
	dir := t.TempDir()
	self := filepath.Join(dir, "c8-calendar")
	os.WriteFile(self, []byte("OLD VERSION"), 0o755)
	return &updater{api: ts.URL, repo: "me/c8", self: self, client: ts.Client()}, self
}

func TestVersionCompare(t *testing.T) {
	cases := []struct {
		a, b string
		want bool
	}{{"1.10.0", "1.9.9", true}, {"1.0.0", "1.0.0", false}, {"2.0", "1.99.99", true}, {"1.0.0", "1.0.1", false}, {"v1.2.0", "1.1.9", true}}
	for _, c := range cases {
		if got := newer(c.a, c.b); got != c.want {
			t.Errorf("newer(%s,%s)=%v", c.a, c.b, got)
		}
	}
}

func TestUpdateCheckAndInstall(t *testing.T) {
	newBin := []byte("NEW VERSION 9.9.9")
	ts := fakeGitHub(t, tarGz("c8-calendar", newBin), "")
	u, self := testUpdater(t, ts)

	info := u.check()
	if !info.Available || info.Latest != "9.9.9" || !info.CanAuto || info.Notes != "notes for apps-v9.9.9" {
		t.Fatalf("check: %+v", info)
	}
	restart, err := u.install()
	if err != nil || !restart {
		t.Fatalf("install: %v %v", restart, err)
	}
	got, _ := os.ReadFile(self)
	if !bytes.Equal(got, newBin) {
		t.Fatalf("program not replaced: %q", got)
	}
	if st, _ := os.Stat(self); st.Mode()&0o111 == 0 {
		t.Fatal("new program is not executable")
	}
}

func TestUpdateRejectsDamagedDownload(t *testing.T) {
	ts := fakeGitHub(t, tarGz("c8-calendar", []byte("NEW")), "0000000000000000000000000000000000000000000000000000000000000000")
	u, self := testUpdater(t, ts)
	if _, err := u.install(); err == nil {
		t.Fatal("a download with the wrong checksum must be refused")
	}
	if got, _ := os.ReadFile(self); string(got) != "OLD VERSION" {
		t.Fatalf("the app must stay untouched, got %q", got)
	}
}

func TestNoUpdateWhenCurrent(t *testing.T) {
	ts := fakeGitHub(t, tarGz("c8-calendar", []byte("x")), "")
	u, _ := testUpdater(t, ts)
	old := version
	version = "9.9.9"
	defer func() { version = old }()
	if info := u.check(); info.Available {
		t.Fatalf("should be up to date: %+v", info)
	}
}
