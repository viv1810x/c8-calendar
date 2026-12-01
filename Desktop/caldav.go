package main

import (
	"bytes"
	"crypto/tls"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// A small CalDAV (RFC 4791) client, the Go twin of the iPhone app's CalDAVClient.swift.
// It works with C8 Calendar Server, Nextcloud, iCloud, Radicale, Baïkal, SOGo, Fastmail and other CalDAV servers.

type davClient struct {
	user, pass string
	http       *http.Client
}

func newDAVClient(user, pass string, allowSelfSigned bool) *davClient {
	tr := http.DefaultTransport.(*http.Transport).Clone()
	if allowSelfSigned {
		tr.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} // only when the user turns it on for a home server
	}
	return &davClient{user: user, pass: pass, http: &http.Client{
		Transport: tr, Timeout: 45 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }, // we follow redirects ourselves, keeping the method
	}}
}

var errUnauthorized = errors.New("the username or password was rejected (iCloud needs an app-specific password)")

// errRateLimited: the server is pausing this device after too many wrong sign-ins (HTTP 429).
var errRateLimited = errors.New("too many wrong sign-ins from this device; the server is pausing it")

// loginStop reports errors where trying other addresses or requests would only make things worse.
func loginStop(err error) bool { return err == errUnauthorized || err == errRateLimited }

type davError struct {
	Code int
	URL  string
}

func (e *davError) Error() string { return fmt.Sprintf("server answered %d for %s", e.Code, e.URL) }

// do sends a request, following redirects without turning PROPFIND/REPORT into GET.
func (c *davClient) do(method, rawURL string, body []byte, hdr map[string]string) (*http.Response, []byte, error) {
	u := rawURL
	for hop := 0; hop < 6; hop++ {
		req, err := http.NewRequest(method, u, bytes.NewReader(body))
		if err != nil {
			return nil, nil, err
		}
		req.SetBasicAuth(c.user, c.pass)
		req.Header.Set("User-Agent", "C8Calendar-Desktop/1.0")
		for k, v := range hdr {
			req.Header.Set(k, v)
		}
		res, err := c.http.Do(req)
		if err != nil {
			return nil, nil, err
		}
		data, _ := io.ReadAll(io.LimitReader(res.Body, 64<<20))
		res.Body.Close()
		if res.StatusCode >= 300 && res.StatusCode < 400 && res.Header.Get("Location") != "" {
			next, err := res.Request.URL.Parse(res.Header.Get("Location"))
			if err != nil {
				return nil, nil, err
			}
			// Some servers (Nextcloud behind a proxy) redirect https://host:port to http://host:port; stay on https.
			if cur := res.Request.URL; cur.Scheme == "https" && next.Scheme == "http" && cur.Host == next.Host {
				next.Scheme = "https"
			}
			u = next.String()
			continue
		}
		if res.StatusCode == 401 {
			return res, data, errUnauthorized
		}
		if res.StatusCode == 429 {
			return res, data, errRateLimited
		}
		return res, data, nil
	}
	return nil, nil, fmt.Errorf("too many redirects for %s", rawURL)
}

func (c *davClient) xml(method, u, depth, body string) ([]davResponse, *url.URL, error) {
	hdr := map[string]string{"Content-Type": "application/xml; charset=utf-8"}
	if depth != "" {
		hdr["Depth"] = depth
	}
	res, data, err := c.do(method, u, []byte(body), hdr)
	if err != nil {
		return nil, nil, err
	}
	if res.StatusCode != 207 && res.StatusCode != 200 {
		return nil, nil, &davError{res.StatusCode, u}
	}
	return parseMultistatus(data), res.Request.URL, nil
}

const nsList = `xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:ic="http://apple.com/ns/ical/"`

func (c *davClient) propfind(u, depth, props string) ([]davResponse, *url.URL, error) {
	return c.xml("PROPFIND", u, depth, `<?xml version="1.0" encoding="utf-8"?><d:propfind `+nsList+`><d:prop>`+props+`</d:prop></d:propfind>`)
}

func resolve(base *url.URL, href string) string {
	r, err := base.Parse(strings.TrimSpace(href))
	if err != nil {
		return href
	}
	return r.String()
}

// homeSet finds the user's calendar home from a server root, a /.well-known address, a principal or the home itself.
func (c *davClient) homeSet(start string) (string, error) {
	starts := []string{start}
	if u, err := url.Parse(start); err == nil {
		starts = append(starts, resolve(u, "/.well-known/caldav"))
	}
	var lastErr error = errors.New("no CalDAV calendars were found at that address")
	for _, s := range starts {
		rs, base, err := c.propfind(s, "0", "<d:current-user-principal/><c:calendar-home-set/>")
		if loginStop(err) {
			return "", err
		}
		if err != nil {
			lastErr = err
			continue
		}
		if len(rs) > 0 {
			if h := rs[0].prop("calendar-home-set").child("href"); h != nil {
				return resolve(base, h.text()), nil
			}
			if p := rs[0].prop("current-user-principal").child("href"); p != nil {
				principal := resolve(base, p.text())
				rs2, base2, err := c.propfind(principal, "0", "<c:calendar-home-set/>")
				if err == nil && len(rs2) > 0 {
					if h := rs2[0].prop("calendar-home-set").child("href"); h != nil {
						return resolve(base2, h.text()), nil
					}
				}
			}
		}
	}
	return "", lastErr
}

type remoteCalendar struct {
	URL, Name, Color, Tag string
	Components            []string
	ReadOnly              bool
}

func (c *davClient) calendars(home string) ([]remoteCalendar, error) {
	rs, base, err := c.propfind(home, "1", `<d:resourcetype/><d:displayname/><cs:getctag/><d:sync-token/><ic:calendar-color/>
		<c:supported-calendar-component-set/><d:current-user-privilege-set/>`)
	if err != nil {
		return nil, err
	}
	var out []remoteCalendar
	for _, r := range rs {
		if r.prop("resourcetype").child("calendar") == nil {
			continue
		}
		comps := []string{}
		for _, comp := range r.prop("supported-calendar-component-set").children() {
			if n := comp.attr("name"); n != "" {
				comps = append(comps, strings.ToUpper(n))
			}
		}
		if len(comps) == 0 {
			comps = []string{"VEVENT", "VTODO"}
		}
		if !contains(comps, "VEVENT") {
			continue // a task list, not a calendar
		}
		u := resolve(base, r.Href)
		name := strings.TrimSpace(r.prop("displayname").text())
		if name == "" {
			name = strings.Trim(u[strings.LastIndex(strings.TrimSuffix(u, "/"), "/")+1:], "/")
		}
		color := strings.TrimSpace(r.prop("calendar-color").text())
		if len(color) == 9 {
			color = color[:7] // #RRGGBBAA → #RRGGBB
		}
		tag := strings.TrimSpace(r.prop("getctag").text())
		if tag == "" {
			tag = strings.TrimSpace(r.prop("sync-token").text())
		}
		privs := r.prop("current-user-privilege-set")
		readOnly := privs != nil && privs.find("write") == nil && privs.find("all") == nil && privs.find("write-content") == nil && privs.find("bind") == nil
		out = append(out, remoteCalendar{URL: u, Name: name, Color: color, Tag: tag, Components: comps, ReadOnly: readOnly})
	}
	return out, nil
}

type remoteObject struct{ URL, Name, ETag, ICS string }

func objectName(u string) string {
	n := u[strings.LastIndex(u, "/")+1:]
	if d, err := url.PathUnescape(n); err == nil {
		return d
	}
	return n
}

// objects lists every event in a calendar with its data.
func (c *davClient) objects(cal string) ([]remoteObject, error) {
	q := `<?xml version="1.0" encoding="utf-8"?><c:calendar-query ` + nsList + `><d:prop><d:getetag/><c:calendar-data/></d:prop>
		<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT"/></c:comp-filter></c:filter></c:calendar-query>`
	rs, base, err := c.xml("REPORT", cal, "1", q)
	if err == nil {
		out := []remoteObject{}
		missing := []string{}
		for _, r := range rs {
			u := resolve(base, r.Href)
			if strings.TrimSuffix(u, "/") == strings.TrimSuffix(cal, "/") {
				continue
			}
			data := r.prop("calendar-data").text()
			if data == "" {
				missing = append(missing, u) // some servers only send ETags here
				continue
			}
			out = append(out, remoteObject{URL: u, Name: objectName(u), ETag: strings.TrimSpace(r.prop("getetag").text()), ICS: data})
		}
		more, err := c.multiget(cal, missing)
		return append(out, more...), err
	}
	if loginStop(err) {
		return nil, err
	}
	// Fallback for servers without calendar-query: list, then fetch.
	rs, base, err = c.propfind(cal, "1", "<d:getetag/><d:getcontenttype/>")
	if err != nil {
		return nil, err
	}
	var urls []string
	for _, r := range rs {
		u := resolve(base, r.Href)
		if strings.TrimSuffix(u, "/") == strings.TrimSuffix(cal, "/") || strings.HasSuffix(u, "/") {
			continue
		}
		urls = append(urls, u)
	}
	return c.multiget(cal, urls)
}

func (c *davClient) multiget(cal string, urls []string) ([]remoteObject, error) {
	var out []remoteObject
	for i := 0; i < len(urls); i += 100 {
		chunk := urls[i:min(i+100, len(urls))]
		var hrefs strings.Builder
		for _, u := range chunk {
			p, _ := url.Parse(u)
			hrefs.WriteString("<d:href>" + xmlEscape(p.EscapedPath()) + "</d:href>")
		}
		rs, base, err := c.xml("REPORT", cal, "1", `<?xml version="1.0" encoding="utf-8"?><c:calendar-multiget `+nsList+`><d:prop><d:getetag/><c:calendar-data/></d:prop>`+hrefs.String()+`</c:calendar-multiget>`)
		if err != nil {
			return out, err
		}
		for _, r := range rs {
			if data := r.prop("calendar-data").text(); data != "" {
				u := resolve(base, r.Href)
				out = append(out, remoteObject{URL: u, Name: objectName(u), ETag: strings.TrimSpace(r.prop("getetag").text()), ICS: data})
			}
		}
	}
	return out, nil
}

func (c *davClient) makeCalendar(home, name, color string) (string, error) {
	id := fmt.Sprintf("c8-%x", time.Now().UnixNano())
	u := strings.TrimSuffix(home, "/") + "/" + id + "/"
	body := `<?xml version="1.0" encoding="utf-8"?><c:mkcalendar ` + nsList + `><d:set><d:prop><d:displayname>` + xmlEscape(name) +
		`</d:displayname><ic:calendar-color>` + xmlEscape(color) + `</ic:calendar-color><c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set></d:prop></d:set></c:mkcalendar>`
	res, _, err := c.do("MKCALENDAR", u, []byte(body), map[string]string{"Content-Type": "application/xml; charset=utf-8"})
	if err != nil {
		return "", err
	}
	if res.StatusCode != 201 && res.StatusCode != 200 {
		return "", &davError{res.StatusCode, u}
	}
	return u, nil
}

func (c *davClient) patchCalendar(cal string, name, color *string) error {
	var props strings.Builder
	if name != nil {
		props.WriteString("<d:displayname>" + xmlEscape(*name) + "</d:displayname>")
	}
	if color != nil {
		props.WriteString("<ic:calendar-color>" + xmlEscape(*color) + "</ic:calendar-color>")
	}
	_, _, err := c.xml("PROPPATCH", cal, "", `<?xml version="1.0" encoding="utf-8"?><d:propertyupdate `+nsList+`><d:set><d:prop>`+props.String()+`</d:prop></d:set></d:propertyupdate>`)
	return err
}

func contains(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}

func xmlEscape(s string) string {
	var b bytes.Buffer
	xml.EscapeText(&b, []byte(s))
	return b.String()
}
