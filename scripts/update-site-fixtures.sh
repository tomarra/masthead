#!/bin/sh
# Refreshes Packages/SiteKit/Tests/Fixtures from the live site repo and site.
# Run after posts are added to tomarra.github.io, then re-run the SiteKit tests.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/Packages/SiteKit/Tests/Fixtures"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

git clone --quiet --depth 1 https://github.com/tomarra/tomarra.github.io "$work/site"
rm -rf "$dest/_posts"
mkdir -p "$dest"
cp -R "$work/site/_posts" "$dest/_posts"
cp "$work/site/_config.yml" "$dest/_config.yml"
cp "$work/site/.vscode/cspell.json" "$dest/cspell.json"

# Post URLs as the live site publishes them, to check permalinks against.
curl -fsS https://tomarra.com/sitemap.xml \
  | grep -o '<loc>[^<]*</loc>' | sed -e 's#<loc>##' -e 's#</loc>##' \
  | grep -E '/[0-9]{4}/[0-9]{2}/[0-9]{2}/' | sort > "$dest/sitemap-post-urls.txt"

{
  echo "repo: tomarra/tomarra.github.io"
  echo "commit: $(git -C "$work/site" rev-parse HEAD)"
  echo "fetched: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "posts: $(ls "$dest/_posts" | wc -l | tr -d ' ')"
} > "$dest/SOURCE.txt"
cat "$dest/SOURCE.txt"

echo "Next: python3 -I scripts/record-live-posts.py, so PreviewKit's live-site comparison covers the same posts."
