#!/bin/bash
# Packs the Linux build into a .deb (Ubuntu, Debian, Mint, Pop!_OS…) and a portable .tar.gz.
#   Desktop/packaging/make-deb.sh VERSION
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-1.0.0}"
ARCH=$(go env GOARCH); DEBARCH=$ARCH; [ "$ARCH" = arm ] && DEBARCH=armhf
BIN="dist/c8-calendar-linux-$ARCH"
ROOT=$(mktemp -d)
install -Dm755 "$BIN" "$ROOT/usr/bin/c8-calendar"
install -Dm644 packaging/c8-calendar.desktop "$ROOT/usr/share/applications/c8-calendar.desktop"
install -Dm644 packaging/icon-256.png "$ROOT/usr/share/icons/hicolor/256x256/apps/c8-calendar.png"
mkdir -p "$ROOT/DEBIAN"
cat > "$ROOT/DEBIAN/control" <<EOF
Package: c8-calendar
Version: $VERSION
Section: utils
Priority: optional
Architecture: $DEBARCH
Depends: libgtk-3-0, libwebkit2gtk-4.1-0
Maintainer: C8 Server <noreply@c8server.local>
Description: C8 Calendar desktop app
 Calendar for Linux that syncs with C8 Calendar on iPhone, iPad, Mac and Apple Watch
 through C8 Calendar Server, Nextcloud, iCloud or any CalDAV server.
EOF
dpkg-deb --root-owner-group --build "$ROOT" "dist/c8-calendar_${VERSION}_${DEBARCH}.deb"
# Portable archive: binary + desktop entry + icon.
TGZ=$(mktemp -d)/c8-calendar
mkdir -p "$TGZ"
cp "$BIN" "$TGZ/c8-calendar"; cp packaging/c8-calendar.desktop packaging/icon-256.png "$TGZ/"
tar -C "$(dirname "$TGZ")" -czf "dist/C8-Calendar-$VERSION-linux-$ARCH.tar.gz" c8-calendar
ls -la dist
