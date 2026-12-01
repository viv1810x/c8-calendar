# C8 Calendar

A clean, Business-Calendar-style calendar for **iPhone, iPad, iPhone Duo, Mac, Apple Watch, Windows and Linux**
(plus a browser version built into C8 Calendar Server). Sign every device into the same account (C8 Calendar
Server, Nextcloud, iCloud or any CalDAV server) and they all share one calendar.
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
