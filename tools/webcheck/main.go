// Test helper for the web app (not shipped). Proxies a running C8 Calendar Server on the same origin and adds:
//
//	/__login?u=USER&p=PASS&next=/   signs the web app in (localStorage) and opens it, for headless screenshots
//	/__ics-test                      runs ics.js checks in the browser and prints PASS/FAIL into the page
//
//	go run ./tools/webcheck -listen :5299 -server http://127.0.0.1:5235
package main

import (
	"flag"
	"fmt"
	"html"
	"io"
	"log"
	"strings"
	"net/http"
	"net/http/httputil"
	"net/url"
)

func main() {
	listen := flag.String("listen", "127.0.0.1:5299", "")
	server := flag.String("server", "http://127.0.0.1:5235", "")
	fakeGH := flag.String("fakegithub", "", "serve a fake GitHub releases API from this folder instead (updater tests)")
	tag := flag.String("tag", "apps-v1.0.1", "release tag for -fakegithub")
	flag.Parse()
	if *fakeGH != "" {
		serveFakeGitHub(*listen, *fakeGH, *tag)
		return
	}
	target, _ := url.Parse(*server)
	proxy := httputil.NewSingleHostReverseProxy(target)
	base := proxy.Director
	proxy.Director = func(r *http.Request) { base(r); r.Host = target.Host } // the desktop app only accepts its own Host
	http.HandleFunc("/__login", func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		next := q.Get("next")
		if next == "" {
			next = "/"
		}
		fmt.Fprintf(w, `<script>localStorage.setItem("c8.creds", JSON.stringify({user:%q,pass:%q}));localStorage.setItem("c8.settings", %q);location.replace(%q)</script>`,
			q.Get("u"), q.Get("p"), q.Get("settings"), html.EscapeString(next))
	})
	http.HandleFunc("/__ics-test", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, icsTest)
	})
	// The real app page plus a script that saves events through the app's own code path.
	http.HandleFunc("/__write-test", func(w http.ResponseWriter, r *http.Request) {
		res, err := http.Get(*server + "/")
		if err != nil {
			http.Error(w, err.Error(), 502)
			return
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		page := strings.Replace(string(b), "</body>", writeTest+"</body>", 1)
		fmt.Fprint(w, page)
	})
	http.Handle("/", proxy)
	log.Fatal(http.ListenAndServe(*listen, nil))
}

const writeTest = `<pre id="wt" style="position:fixed;bottom:0;left:0;background:#ff0;z-index:99">running</pre><script>
(async () => {
  const out = [], ok = (c, m) => out.push((c ? "PASS " : "FAIL ") + m), wait = ms => new Promise(r => setTimeout(r, ms));
  const until = async (f, ms = 8000) => { for (let t = 0; t < ms; t += 100) { if (f()) return true; await wait(100); } return false; };
  try {
    ok(await until(() => __c8.calendars().length > 0), "calendars loaded");
    const today = new Date(), at = h => new Date(today.getFullYear(), today.getMonth(), today.getDate(), h);
    const one = ICS.make({ uid: "web-bookclub", title: "Book club (saved in the web app)", location: "Library", notes: "", start: at(12), end: at(13), allDay: false, rrule: null });
    __c8.putEvent("personal", "web-bookclub.ics", one, null);
    const rep = ICS.make({ uid: "web-yoga", title: "Yoga (weekly, web app)", location: "", notes: "", start: at(7), end: at(8), allDay: false, rrule: { freq: "WEEKLY", interval: 1, byDay: [] } });
    __c8.putEvent("personal", "web-yoga.ics", rep, null);
    ok(await until(() => __c8.queue().length === 0), "queued changes sent");
    await __c8.sync();
    const y = __c8.findObj("personal", "web-yoga.ics");
    ok(!!(y && y.etag), "server ETag recorded");
    __c8.putEvent("personal", "web-yoga.ics", ICS.exclude(y.ics, ICS.addDays(at(7), 7)), y.etag);
    ok(await until(() => __c8.queue().length === 0), "edit sent with If-Match");
    const creds = JSON.parse(localStorage.getItem("c8.creds"));
    const r = await fetch("/api/calendars/personal/objects", { headers: { Authorization: "Basic " + btoa(creds.user + ":" + creds.pass), "X-C8-Client": "web" } });
    const objs = await r.json(), names = objs.map(o => o.name);
    ok(names.includes("web-bookclub.ics") && names.includes("web-yoga.ics"), "both events on the server");
    const yoga = objs.find(o => o.name === "web-yoga.ics");
    ok(yoga && yoga.ics.includes("EXDATE") && yoga.ics.includes("RRULE:FREQ=WEEKLY"), "one occurrence removed on the server");
    ok(ICS.instances(yoga.ics, at(0), ICS.addDays(at(0), 21)).length === 2, "3 weeks show 2 yoga classes");
  } catch (e) { out.push("FAIL " + e.stack); }
  document.getElementById("wt").textContent = out.join("\n");
})();
</script>`

const icsTest = `<!doctype html><meta charset="utf-8"><pre id="out">running</pre><script src="/ics.js"></script><script>
const out = []; const ok = (c, m) => out.push((c ? "PASS " : "FAIL ") + m);
try {
  const sample = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:a\r\nDTSTART;TZID=America/New_York:20261102T090000\r\nDTEND;TZID=America/New_York:20261102T093000\r\nSUMMARY:Stand-up\\, daily\r\nDESCRIPTION:Line one\\nfol\r\n ded\r\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=6\r\nEXDATE;TZID=America/New_York:20261104T090000\r\nBEGIN:VALARM\r\nTRIGGER:-PT10M\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
  const s = ICS.series(sample);
  ok(s.master.title === "Stand-up, daily", "unescape title");
  ok(s.master.notes === "Line one\nfolded", "unfold + newline");
  const inst = ICS.instances(sample, new Date(2026, 9, 1), new Date(2027, 0, 1));
  ok(inst.length === 5, "COUNT + EXDATE -> 5 (got " + inst.length + ")");
  ok(inst.every(i => +i.end - +i.start === 30 * 60000), "durations");
  const fmt = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "numeric", hour12: false });
  ok(inst.every(i => fmt.format(i.start) === "09"), "9:00 in New York for every occurrence");
  const m = ICS.parseRRule("FREQ=MONTHLY;BYDAY=-1FR;COUNT=3");
  const lf = ICS.occurrences(m, new Date(2026, 0, 30, 10), new Date(2026, 0, 1), new Date(2027, 0, 1)).map(d => d.getDate());
  ok(lf.join() === "30,27,27", "last Fridays (got " + lf + ")");
  const made = ICS.make({ uid: "x1", title: "Lunch; with, friends", location: "", notes: "", start: new Date(2026, 10, 30, 12), end: new Date(2026, 10, 30, 13), allDay: false, rrule: null });
  ok(ICS.series(made).master.title === "Lunch; with, friends", "escape round-trip");
  const upd = ICS.update(sample, Object.assign({}, s.master, { title: "Renamed", rrule: s.master.rrule }));
  ok(upd.includes("BEGIN:VALARM") && upd.includes("SUMMARY:Renamed") && upd.includes("SEQUENCE:1"), "update keeps alarms, bumps SEQUENCE");
  ok(upd.split("\r\n").every(l => new TextEncoder().encode(l).length <= 75), "lines folded");
  const daily = ICS.make({ uid: "d", title: "Daily", start: new Date(2026, 10, 1, 8), end: new Date(2026, 10, 1, 9), allDay: false, rrule: { freq: "DAILY", interval: 1, byDay: [] } });
  const ex = ICS.exclude(daily, new Date(2026, 10, 3, 8));
  ok(ICS.instances(ex, new Date(2026, 10, 1), new Date(2026, 10, 6)).length === 4, "exclude one occurrence");
  const bday = ICS.make({ uid: "b", title: "Birthday", start: new Date(2020, 2, 5), end: new Date(2020, 2, 6), allDay: true, rrule: { freq: "YEARLY", interval: 1, byDay: [] } });
  const bi = ICS.instances(bday, new Date(2026, 0, 1), new Date(2027, 0, 1));
  ok(bi.length === 1 && bi[0].start.getMonth() === 2 && bi[0].start.getDate() === 5 && bday.includes("DTSTART;VALUE=DATE:20200305"), "yearly all-day");
  // The iPhone app writes events like this; make sure the web app reads them the same.
  const ios = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//C8 Server//C8 Calendar 1.0//EN\r\nBEGIN:VEVENT\r\nUID:i\r\nDTSTART:20261130T210000Z\r\nDTEND:20261130T220000Z\r\nSUMMARY:From iPhone\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
  ok(ICS.instances(ios, new Date(Date.UTC(2026, 10, 30)), new Date(Date.UTC(2026, 11, 2))).length === 1, "reads iPhone-written event");
} catch (e) { out.push("FAIL exception " + e.stack); }
document.getElementById("out").textContent = out.join("\n");
</script>`
