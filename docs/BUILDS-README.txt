C8 Calendar 1.0.0 — builds from 1 December 2026 (source commit 6bbc596)

Apple/
  C8-Calendar-1.0.0-mac.dmg        Mac app (native). Open the DMG, drag to Applications.
                                   First launch: right-click the app → Open (it isn't notarized yet).
  C8-Calendar-1.0.0-mac.zip        The same Mac app as a zip (what the built-in updater uses).
  C8-Calendar-1.0.0-iOS-unsigned.ipa   iPhone/iPad app with the Apple Watch app inside.
                                   Unsigned: it must be signed (Xcode, or a tool like Sideloadly/AltStore with
                                   your Apple ID) before it installs on a device.

Server/  (C8 Calendar Server — the self-hosted calendar everything syncs with)
  c8-calendar-server-<os>-<cpu>    Pick the one for the machine. On Linux / macOS:
                                     chmod +x c8-calendar-server-linux-amd64
                                     ./c8-calendar-server-linux-amd64 -data ./data
                                   It prints the address and a first username/password.
  install.sh                       Linux service installer; put the binary in a "dist" folder next to it first:
                                     mkdir dist && mv c8-calendar-server-linux-* dist/ && sudo ./install.sh
  docker-compose.yml, Dockerfile   Docker option (needs the Go sources next to the Dockerfile)
  README.md                        Full server instructions.

Windows/
  C8-Calendar-1.0.0-windows-setup.exe     Installer (Start menu shortcut, updates itself). SmartScreen: More info → Run anyway.
  C8-Calendar-1.0.0-windows-portable.zip  No install: unzip and run "C8 Calendar.exe".
Linux/
  c8-calendar_1.0.0_amd64.deb             Ubuntu/Debian/Mint: sudo apt install ./c8-calendar_1.0.0_amd64.deb
  C8-Calendar-1.0.0-linux-amd64.tar.gz    Any distro: unpack and run c8-calendar (needs libwebkit2gtk-4.1).

The same files are on GitHub:  https://github.com/viv1810x/c8-calendar/releases   (apps)
                                https://github.com/viv1810x/c8-calendar-server/releases   (server)
The Mac, Windows and Linux apps check those releases for updates.

New in this build: optional Special Calendars (Settings → Special Calendars, all off by default with Select All):
moon phases, full moon names, super/micromoons, eclipses, equinoxes/solstices, meteor showers, perihelion/aphelion,
dark-sky windows, sunrise/sunset, golden hour, blue hour, astronomical night, daylight saving changes.
