#!/usr/bin/env bash
# Writes CHANGELOG.md for the tag being released: the commits since the previous tag,
# in the packager's format, without the "Co-Authored-By:" trailers.
# Usage: .github/changelog.sh <tag> [owner/repo]
set -euo pipefail
tag="$1"
repo="${2:-xpdemon/ForeverCraftOrder}"
prev=$(git describe --tags --abbrev=0 "${tag}^" 2>/dev/null || true)
range="${prev:+$prev..}$tag"
date=$(git log -1 --format=%cs "$tag")

{
  echo "# Forever Craft Order"
  echo
  echo "## [$tag](https://github.com/$repo/tree/$tag) ($date)"
  if [ -n "$prev" ]; then
    echo "[Full Changelog](https://github.com/$repo/compare/$prev...$tag) [Previous Releases](https://github.com/$repo/releases)"
  else
    echo "[Full Changelog](https://github.com/$repo/commits/$tag) [Previous Releases](https://github.com/$repo/releases)"
  fi
  echo
  git log "$range" --pretty=format:'###%B%n' \
    | grep -v -i '^[[:space:]]*co-authored-by:' \
    | sed -e 's/^/    /' -e 's/^ *$//' -e 's/^    ###/- /' -e '/^[[:space:]]*$/d' -e 's/$/  /'
} > CHANGELOG.md
