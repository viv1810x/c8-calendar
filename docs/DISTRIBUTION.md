# Getting C8 Calendar to people

| Platform | What people install | Built from | How it's native |
|---|---|---|---|
| iPhone, iPad, iPhone Duo | App Store | `C8Calendar/` (SwiftUI) | Swift/SwiftUI |
| Apple Watch | comes with the iPhone app | `C8CalendarWatch/` | SwiftUI for watchOS |
| **Mac** | **Mac App Store** *or* **`.dmg` from GitHub** | same project, Mac Catalyst | the same SwiftUI app, built for macOS |
| **Windows** | **installer `.exe` or portable `.zip` from GitHub** | `Desktop/` (Go) | own window (Microsoft WebView2), runs offline |
| **Linux** | **`.deb` or `.tar.gz` from GitHub** | `Desktop/` (Go) | own window (WebKitGTK), runs offline |
| Server | Docker, one-line installer, binaries | `Server/` (Go) | — |

Every app signs in to the same account and shares one calendar: **C8 Calendar Server, Nextcloud, iCloud or any
CalDAV server**. The Windows/Linux app talks CalDAV itself (same protocol as the iPhone app), so it doesn't need
C8 Calendar Server; it works with whatever the iPhone uses. Events stay on the server, so a new computer or phone
starts with everything already there.

## Publishing the downloads on GitHub
1. Make a free GitHub account and a **public** repository for downloads (e.g. `yourname/c8-calendar`; the server
   repo from `tools/publish-server.sh` works too). This source repo can stay private.
2. In this repo: **Settings → Secrets and variables → Actions**
   - variable `PUBLIC_REPO` = `yourname/c8-calendar`
   - secret `PUBLIC_REPO_TOKEN` = a fine-grained token with *Contents: read and write* on that repo
3. Release: `git tag apps-v1.0.0 && git push --tags` (or Actions → release-apps → Run workflow).
   GitHub builds the Mac DMG, Windows installer + portable zip, Linux .deb + .tar.gz, and attaches them to a release.

Build locally instead: `tools/make-mac-dmg.sh 1.0.0` (Mac) · `Desktop/build.sh` then `Desktop/packaging/make-deb.sh 1.0.0` (Linux).

## Updates
| Copy | How it updates |
|---|---|
| iPhone / iPad / Watch / Mac App Store | the App Store (Apple doesn't allow apps to update themselves there) |
| Mac from GitHub (DMG) | built-in: checks daily, “Update Now” downloads `…-mac.zip`, verifies it, replaces the app, reopens |
| Windows installer | built-in: downloads the new `…-windows-setup.exe`, runs it silently, the new version opens |
| Windows portable | built-in: swaps `C8 Calendar.exe` in place and restarts |
| Linux `.deb` | built-in: downloads the new `.deb`, asks for your password (pkexec), installs, restarts |
| Linux `.tar.gz` | built-in: swaps the `c8-calendar` program in place and restarts |
| C8 Calendar Server | run the one-line installer again, or `docker pull` + restart |

The apps look for GitHub Releases tagged `apps-vX.Y.Z` in `PUBLIC_REPO` (the workflow builds that address in), pick
the newest one (server releases in the same repo are ignored), and refuse any download whose SHA-256 doesn't match
the release's `SHA256SUMS`. People can turn automatic checks off in Settings, use “Check for updates”, or skip a version.
To ship an update: bump nothing by hand, just tag `apps-v1.0.1` and push.

## First launch without paid signing
- **Mac DMG** (ad-hoc signed): right-click the app → Open once (macOS 15+: System Settings → Privacy & Security →
  Open Anyway). With an Apple Developer account, add the `MAC_*`/`NOTARY_*` secrets and the workflow signs and
  notarizes it, so it opens normally.
- **Windows**: SmartScreen may say "Windows protected your PC" → *More info* → *Run anyway*, until the installer is
  signed with a code-signing certificate. Needs WebView2, which Windows 10/11 already have.
- **Linux**: `sudo apt install ./c8-calendar_1.0.0_amd64.deb`, or unpack the tar.gz and run `c8-calendar`
  (needs `libwebkit2gtk-4.1-0`, standard on Ubuntu 22.04+, Debian 12, Fedora, Mint).

## Mac App Store
The Mac app is the iPhone/iPad app built for macOS (same bundle ID `com.c8server.calendar`), so with
*Universal Purchase* one App Store listing covers iPhone, iPad and Mac.
1. Apple Developer account ($99/year), then in App Store Connect create the app (or add macOS to the iOS app).
2. Xcode → choose **My Mac (Mac Catalyst)** → Product → Archive → Distribute App → App Store Connect.
3. The sandbox entitlements are already in `C8Calendar/C8Calendar-mac.entitlements` (network client, calendars).
GitHub (DMG) and App Store copies can be installed side by side; both sync through the same account.
