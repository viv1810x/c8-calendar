# C8 Calendar

A clean, Business-Calendar-style calendar for **iPhone, iPad, iPhone Duo, Mac, Apple Watch, Windows and Linux**
(plus a browser version built into C8 Calendar Server). Sign every device into the same account and they all share one calendar.

## ⚠️ What you need: a calendar server

C8 Calendar is the app. **To sync between your devices it needs a calendar server to connect to** — the app
doesn't include one. Pick one:

| Calendar server | What to do |
|---|---|
| **C8 Calendar Server** (recommended, free) | Install it on any computer that stays on — home server, Raspberry Pi, NAS, Mac or VPS. One line: `curl -fsSL https://raw.githubusercontent.com/viv1810x/c8-calendar-server/HEAD/get.sh \| sh`, or Docker. → [c8-calendar-server](https://github.com/viv1810x/c8-calendar-server) |
| **Nextcloud** | Already have one? Make sure the **Calendar** app is enabled (Nextcloud → Apps), then sign in with an app password. |
| **iCloud** | Sign in with your Apple ID and an app-specific password from account.apple.com. |
| **Other CalDAV** | Radicale, Baïkal, SOGo, Synology, Fastmail, Zimbra, company servers. |

Without a server you can still use **On My Device** calendars, but they stay on that one device.

## Download
- **Mac, Windows, Linux:** [Releases](https://github.com/viv1810x/c8-calendar/releases/latest) — `.dmg` · installer or portable `.zip` · `.deb` or `.tar.gz`. They update themselves.
- **iPhone, iPad, Apple Watch:** App Store (coming soon).

## Quick start
1. Set up a calendar server (above). C8 Calendar Server prints its address, a username and a password when it starts.
2. In the app: **Settings → Add Account** → choose **C8 Calendar Server** (or Nextcloud / iCloud / CalDAV).
3. Enter the address — e.g. `192.168.1.10` for C8 Calendar Server (`http://` and port `5232` are added for you) or
   `192.168.1.10:8080` for Nextcloud — plus the username and password. Do the same on every device.

## Troubleshooting
| Message | Meaning |
|---|---|
| **404 / “No calendar server answered at this address”** | Something answered, but it isn't a calendar server (often a website or dashboard on that port). Check you installed C8 Calendar Server or enabled Nextcloud's Calendar app, and that the address/port is right (C8 Calendar Server: **5232**). |
| **“Nothing answered at that address”** | No server running there, wrong port, or your device can't reach it (on another network? turn on Tailscale/VPN). |
| **“The username or password was rejected”** | Wrong login. Nextcloud with two-step login and iCloud need an **app password**. |

How each platform is built and published: [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md).

## Where events live
| Option | How |
|---|---|
| **On this device** | "On My Device" calendars (Personal, Work by default). Stored locally with SwiftData, never uploaded. |
| **C8 Calendar Server** (recommended) | Our own self-hosted server in [`Server/`](Server/README.md): one small binary or `docker compose up -d`. |
| **Nextcloud** | Use the calendars of an existing Nextcloud. |
| **Other CalDAV** | Radicale, Baïkal, SOGo, Synology, Zimbra, Fastmail, company CalDAV servers. |
| **iCloud** | CalDAV at caldav.icloud.com with an app-specific password. |
| **Exchange / Microsoft 365 / Google (corporate)** | Settings → "Connect Device Accounts": uses the accounts already added in system Settings (EventKit), so company sign-in rules keep working. |

Move a whole calendar between device and server: Settings → account → calendar → **Move all events to…**.
New calendars can be created on the server (MKCALENDAR) or on the device.

## Features
- Day, Week (7 / 5 / 3 / 2 days), Month (with the day's list below) and Agenda views; swipe to change dates, pinch to zoom the timeline
- Recurring events (daily/weekly/monthly/yearly, BYDAY ordinals, COUNT/UNTIL, EXDATE, edited single occurrences); delete one occurrence or the series
- Sync: pushes local changes with If-Match (no blind overwrites), pulls only changed events via ETags, keeps unknown iCalendar data (alarms, attendees) intact
- Self-signed certificate option for home-lab servers; passwords in the Keychain
- Watch app: Up Next card + 14-day agenda, sent from the iPhone
- **Customization**: theme, 12 accent colors, event style (tinted/filled/outlined), corner roundness, text size, weekend shading, week numbers, event times in month, first weekday, week length, default view, hour height, scroll-to hour, 24-hour time, agenda range, hide empty days, swipe on/off, floating + button on/off, sync interval, default calendar & event length, per-calendar name & color (any color via picker)

## Build
```bash
./gen.sh                     # XcodeGen → C8Calendar.xcodeproj
xcodebuild -scheme C8Calendar -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGN_IDENTITY=- build
xcodebuild -scheme C8Calendar -destination 'platform=macOS,variant=Mac Catalyst' CODE_SIGN_IDENTITY=- build
```
Debug launch args: `-seedDemo YES` (sample events), `-testMode month|week|day|agenda`,
`-testCalDAV <url> -testUser <u> -testPass <p>`.

## Tests
Unit tests cover the iCalendar parser/writer and recurrence. The CalDAV integration test runs against a real server:
```bash
pip install radicale && radicale --server-hosts 127.0.0.1:5232 --auth-type none --storage-filesystem-folder /tmp/rad &
TEST_RUNNER_CALDAV_URL=http://127.0.0.1:5232/ TEST_RUNNER_CALDAV_USER=test \
  xcodebuild test -scheme C8Calendar -destination 'platform=iOS Simulator,name=iPhone 18 Pro' CODE_SIGN_IDENTITY=-
```
