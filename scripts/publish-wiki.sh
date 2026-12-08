#!/bin/sh
# Publish docs/*.md to the GitHub wiki (ItsMeBrianD/FactoryOS.wiki).
# The wiki is a separate git repo that GitHub creates once the first wiki page
# exists. Create any page in the web UI first, then run this script from anywhere:
#   ./scripts/publish-wiki.sh
# Pages that are in the wiki but not in docs/ are deleted, so docs/ stays the source.
set -e
cd "$(dirname "$0")/.."
WIKI="${WIKI_REMOTE:-git@github.com:itsmebriand/factoryos.wiki.git}"
src=$(git rev-parse --short HEAD 2>/dev/null || echo local)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git clone -q "$WIKI" "$tmp/wiki"
find "$tmp/wiki" -maxdepth 1 -name '*.md' -delete
cp docs/*.md "$tmp/wiki/"
cd "$tmp/wiki"
git add -A
if git diff --cached --quiet; then
  echo "Wiki already matches docs/ ($src)."
  exit 0
fi
git commit -q -m "Sync wiki from docs/ ($src)"
git push -q origin HEAD
echo "Wiki updated from docs/ ($src)."
