#!/bin/bash
# Builds the C8 Calendar desktop app for this computer into dist/.
#   ./build.sh            (macOS / Linux; on Windows use Git Bash or the GitHub workflow)
# Linux needs: sudo apt install libgtk-3-dev libwebkit2gtk-4.1-dev
#   (the window library asks pkg-config for webkit2gtk-4.0; on systems with only 4.1 this script adds an alias)
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${VERSION:-1.0.0}"
# The screens are shared with C8 Calendar Server; copy the current ones in.
rm -rf web && cp -R ../Server/web web
mkdir -p dist
OS=$(go env GOOS); ARCH=$(go env GOARCH)
# UPDATE_REPO (e.g. yourname/c8-calendar) turns on the built-in updater.
EXT=""; LDFLAGS="-s -w -X main.version=$VERSION -X main.updateRepo=${UPDATE_REPO:-}"
if [ "$OS" = windows ]; then EXT=".exe"; LDFLAGS="$LDFLAGS -H windowsgui"; fi
if [ "$OS" = linux ] && ! pkg-config --exists webkit2gtk-4.0 2>/dev/null && pkg-config --exists webkit2gtk-4.1; then
  ALIAS=$(mktemp -d)
  sed 's/^Name:.*/Name: webkit2gtk-4.0/' "$(pkg-config --variable=pcfiledir webkit2gtk-4.1)/webkit2gtk-4.1.pc" > "$ALIAS/webkit2gtk-4.0.pc"
  export PKG_CONFIG_PATH="$ALIAS:${PKG_CONFIG_PATH:-}"
fi
CGO_ENABLED=1 go build -trimpath -ldflags="$LDFLAGS" -o "dist/c8-calendar-$OS-$ARCH$EXT" .
echo "built dist/c8-calendar-$OS-$ARCH$EXT"
