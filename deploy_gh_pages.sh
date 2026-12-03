#!/usr/bin/env bash
# Deploy the ESP32-CAM MQTT control page to GitHub Pages (Git Bash / macOS / Linux).
# No GitHub CLI required - only Git.
#
# Usage:
#   bash deploy_gh_pages.sh https://github.com/YOURNAME/REPO.git
#
# Steps:
#   1. Create an EMPTY repository at https://github.com/new (no README/license).
#   2. Run this script with that repo URL.
#   3. GitHub -> repo Settings -> Pages -> Source = Deploy from a branch
#      -> Branch: main, Folder: / (root) -> Save.
#   4. Open https://YOURNAME.github.io/REPO/ after 1-2 minutes.
#
# Note: MQTT credentials are NOT stored in the page - they are typed in the
# browser and kept in localStorage only. A public repo is fine.

set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: bash deploy_gh_pages.sh https://github.com/USERNAME/REPO.git"
  exit 1
fi

REPO_URL="$1"
SITE_DIR="${SITE_DIR:-gh-pages-site}"

if ! command -v git >/dev/null 2>&1; then
  echo "ERROR: git not found. Install Git first." >&2
  exit 1
fi

case "$REPO_URL" in
  https://github.com/*/*.git) ;;
  *) echo "ERROR: RepoUrl must look like https://github.com/USERNAME/REPO.git" >&2; exit 1 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_HTML="$SCRIPT_DIR/mqtt_control.html"

if [ ! -f "$SOURCE_HTML" ]; then
  echo "ERROR: mqtt_control.html not found next to this script: $SOURCE_HTML" >&2
  exit 1
fi

TRIMMED="${REPO_URL%.git}"
REPO_NAME="${TRIMMED##*/}"
TRIMMED2="${TRIMMED%/*}"
USER_NAME="${TRIMMED2##*/}"
PAGES_URL="https://${USER_NAME}.github.io/${REPO_NAME}/"

SITE_PATH="$SCRIPT_DIR/$SITE_DIR"
echo "[1/4] Preparing site folder: $SITE_PATH"
mkdir -p "$SITE_PATH"
cp -f "$SOURCE_HTML" "$SITE_PATH/index.html"
cp -f "$SOURCE_HTML" "$SITE_PATH/mqtt_control.html"
: > "$SITE_PATH/.nojekyll"

cd "$SITE_PATH"

echo "[2/4] Initializing repository and committing..."
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "      existing Git repo detected, reusing it"
else
  git init -b main
fi

if [ -z "$(git config user.name || true)" ]; then
  git config user.name "ESP32-CAM Deploy"
fi
if [ -z "$(git config user.email || true)" ]; then
  git config user.email "deploy@localhost"
fi

git add index.html mqtt_control.html .nojekyll
if [ -n "$(git status --porcelain)" ]; then
  git commit -m "Deploy ESP32-CAM MQTT control page"
else
  echo "      nothing new to commit"
fi

echo "[3/4] Setting remote and pushing to $REPO_URL ..."
if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$REPO_URL"
else
  git remote add origin "$REPO_URL"
fi
git push -u origin main

echo ""
echo "[4/4] Done. Now enable GitHub Pages in the browser:"
echo "      1. Open  https://github.com/$USER_NAME/$REPO_NAME/settings/pages"
echo "      2. Source: Deploy from a branch"
echo "      3. Branch: main   Folder: / (root)   -> Save"
echo "      4. Wait 1-2 minutes, then open:"
echo "         $PAGES_URL"
echo ""
echo "Tip: if 'git push' asks for credentials, use a Personal Access Token"
echo "     (repo scope) as the password, or switch the remote to SSH."
