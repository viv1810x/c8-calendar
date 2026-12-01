package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

// Runs the desktop bridge against a real CalDAV server:
//
//	CALDAV_URL=http://127.0.0.1:5235/ CALDAV_USER=demo CALDAV_PASS=demopassword go test ./...
//
// Works the same against C8 Calendar Server, Radicale, Nextcloud, iCloud…
func TestBridgeAgainstServer(t *testing.T) {
	server := os.Getenv("CALDAV_URL")
	if server == "" {
		t.Skip("CALDAV_URL not set")
	}
	user, pass := os.Getenv("CALDAV_USER"), os.Getenv("CALDAV_PASS")
	t.Setenv("HOME", t.TempDir()) // keep the test's config away from the real one
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())

	b := newBridge()
	ts := httptest.NewServer(b)
	defer ts.Close()
	b.addr = strings.TrimPrefix(ts.URL, "http://")

	call := func(method, path, body string, hdr map[string]string) (*http.Response, string) {
		req, _ := http.NewRequest(method, ts.URL+path, strings.NewReader(body))
		req.SetBasicAuth(user, pass)
		req.Header.Set("X-C8-Token", b.token)
		for k, v := range hdr {
			req.Header.Set(k, v)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		data, _ := io.ReadAll(res.Body)
		res.Body.Close()
		return res, string(data)
	}

	// The screens are served with the security token baked in; the API refuses requests without it.
	res, err := http.Get(ts.URL + "/")
	if err != nil {
		t.Fatal(err)
	}
	page, _ := io.ReadAll(res.Body)
	if !strings.Contains(string(page), b.token) || !strings.Contains(string(page), "__C8_DESKTOP") {
		t.Fatal("token not injected into the app page")
	}
	if r, _ := http.Get(ts.URL + "/api/calendars"); r.StatusCode != 403 {
		t.Fatalf("API without token should be refused, got %d", r.StatusCode)
	}

	if r, body := call("POST", "/__desktop/connect", `{"url":"`+server+`"}`, nil); r.StatusCode != 200 {
		t.Fatalf("connect: %d %s", r.StatusCode, body)
	}
	if r, body := call("GET", "/api/me", "", nil); r.StatusCode != 200 || !strings.Contains(body, user) {
		t.Fatalf("me: %d %s", r.StatusCode, body)
	}

	// New calendar through MKCALENDAR, renamed through PROPPATCH.
	r, body := call("POST", "/api/calendars", `{"name":"Desktop Test","color":"#30A46C"}`, nil)
	if r.StatusCode != 201 {
		t.Fatalf("create calendar: %d %s", r.StatusCode, body)
	}
	var created struct{ ID, Href string }
	json.Unmarshal([]byte(body), &created)

	ics := "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\nBEGIN:VEVENT\r\nUID:desk-1\r\nDTSTAMP:20261130T120000Z\r\nDTSTART:20261201T150000Z\r\nDTEND:20261201T160000Z\r\nSUMMARY:Planning (from desktop)\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
	r, _ = call("PUT", created.Href+"desk-1.ics", ics, map[string]string{"If-None-Match": "*", "Content-Type": "text/calendar"})
	if r.StatusCode != 201 && r.StatusCode != 204 {
		t.Fatalf("put: %d", r.StatusCode)
	}

	_, body = call("GET", "/api/calendars", "", nil)
	var cals []struct {
		ID, Name, Href string
		Change         any
	}
	json.Unmarshal([]byte(body), &cals)
	found := false
	for _, c := range cals {
		if c.ID == created.ID && c.Name == "Desktop Test" {
			found = true
		}
	}
	if !found {
		t.Fatalf("new calendar not listed: %s", body)
	}

	_, body = call("GET", "/api/calendars/"+created.ID+"/objects", "", nil)
	var objs []struct{ Name, ETag, ICS, Href string }
	json.Unmarshal([]byte(body), &objs)
	if len(objs) != 1 || objs[0].Name != "desk-1.ics" || !strings.Contains(objs[0].ICS, "Planning (from desktop)") {
		t.Fatalf("objects: %s", body)
	}

	// Editing with a stale ETag is refused (no silent overwrites), with the right one it works.
	if r, _ := call("PUT", objs[0].Href, strings.Replace(ics, "Planning", "Changed", 1), map[string]string{"If-Match": `"stale"`}); r.StatusCode != 412 {
		t.Fatalf("stale edit should be 412, got %d", r.StatusCode)
	}
	if r, _ := call("PUT", objs[0].Href, strings.Replace(ics, "Planning", "Changed", 1), map[string]string{"If-Match": objs[0].ETag}); r.StatusCode >= 300 {
		t.Fatalf("edit: %d", r.StatusCode)
	}
	if r, _ := call("PATCH", "/api/calendars/"+created.ID, `{"name":"Desktop Renamed"}`, nil); r.StatusCode != 200 {
		t.Fatalf("rename: %d", r.StatusCode)
	}

	// A fresh bridge (app restarted) still finds the calendar by id.
	b2 := newBridge()
	ts2 := httptest.NewServer(b2)
	defer ts2.Close()
	b2.addr = strings.TrimPrefix(ts2.URL, "http://")
	req, _ := http.NewRequest("DELETE", ts2.URL+objs[0].Href, nil)
	req.SetBasicAuth(user, pass)
	req.Header.Set("X-C8-Token", b2.token)
	res2, err := http.DefaultClient.Do(req)
	if err != nil || (res2.StatusCode != 204 && res2.StatusCode != 200) {
		t.Fatalf("delete after restart: %v %v", err, res2)
	}
	time.Sleep(10 * time.Millisecond)
	_, body = call("GET", "/api/calendars/"+created.ID+"/objects", "", nil)
	if strings.Contains(body, "desk-1") {
		t.Fatalf("event should be gone: %s", body)
	}
}
