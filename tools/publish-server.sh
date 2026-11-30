#!/bin/bash
# Publishes Server/ as its own public GitHub repo and releases a version.
#
#   brew install gh && gh auth login      # once
#   tools/publish-server.sh YOUR_GITHUB_NAME [version]
#
# After this, people install with:
#   curl -fsSL https://raw.githubusercontent.com/YOUR_GITHUB_NAME/c8-calendar-server/main/get.sh | sh
set -euo pipefail
cd "$(dirname "$0")/.."
OWNER="${1:?usage: tools/publish-server.sh GITHUB_NAME [version]}"
VERSION="${2:-1.0.0}"
REPO="$OWNER/c8-calendar-server"
command -v gh >/dev/null || { echo "Install the GitHub CLI first: brew install gh && gh auth login"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Sign in first: gh auth login"; exit 1; }

# Point the installer, compose file and docs at your repo.
sed -i '' "s#OWNER/c8-calendar-server#$REPO#g; s#ghcr.io/OWNER/#ghcr.io/$(echo "$OWNER" | tr '[:upper:]' '[:lower:]')/#g" \
  Server/get.sh Server/docker-compose.yml Server/README.md
sed -i '' "s#OWNER/c8-calendar-server#$REPO#g" C8Calendar/Views/AddAccountView.swift
git add Server C8Calendar/Views/AddAccountView.swift
git diff --cached --quiet || git commit -qm "Point server installer at github.com/$REPO"

# Create the repo (public, so anyone can download releases) if it doesn't exist yet.
gh repo view "$REPO" >/dev/null 2>&1 || gh repo create "$REPO" --public \
  --description "Self-hosted calendar server for the C8 Calendar app (CalDAV)"

# Push only the Server/ folder as that repo's main branch, then tag a release.
SPLIT=$(git subtree split --prefix Server)
git push "https://github.com/$REPO.git" "$SPLIT:refs/heads/main"
git push "https://github.com/$REPO.git" "$SPLIT:refs/tags/v$VERSION"

echo
echo "✓ Pushed. GitHub is now building v$VERSION: https://github.com/$REPO/actions"
echo "  When it's done (≈3 min), anyone can install with:"
echo "    curl -fsSL https://raw.githubusercontent.com/$REPO/main/get.sh | sh"
echo "  or with Docker:"
echo "    docker run -d --name c8-calendar -p 5232:5232 -v c8cal:/data --restart unless-stopped ghcr.io/$(echo "$REPO" | tr '[:upper:]' '[:lower:]')"
