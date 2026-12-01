package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
)

// serveFakeGitHub answers GET /repos/<any>/releases with one release whose assets are the files in dir
// (plus a generated SHA256SUMS), and serves those files. Used to test the apps' updaters end to end.
func serveFakeGitHub(listen, dir, tag string) {
	entries, _ := os.ReadDir(dir)
	var sums strings.Builder
	var assets []map[string]any
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		data, _ := os.ReadFile(filepath.Join(dir, e.Name()))
		h := sha256.Sum256(data)
		fmt.Fprintf(&sums, "%s  %s\n", hex.EncodeToString(h[:]), e.Name())
		assets = append(assets, map[string]any{"name": e.Name(), "browser_download_url": "http://" + listen + "/dl/" + e.Name()})
	}
	assets = append(assets, map[string]any{"name": "SHA256SUMS", "browser_download_url": "http://" + listen + "/dl/SHA256SUMS"})
	http.HandleFunc("/repos/", func(w http.ResponseWriter, r *http.Request) {
		log.Printf("releases requested: %s", r.URL.Path)
		json.NewEncoder(w).Encode([]any{map[string]any{"tag_name": tag, "body": "Test update", "html_url": "http://" + listen + "/release", "assets": assets}})
	})
	http.HandleFunc("/dl/", func(w http.ResponseWriter, r *http.Request) {
		name := filepath.Base(r.URL.Path)
		log.Printf("download: %s", name)
		if name == "SHA256SUMS" {
			fmt.Fprint(w, sums.String())
			return
		}
		http.ServeFile(w, r, filepath.Join(dir, name))
	})
	log.Fatal(http.ListenAndServe(listen, nil))
}
