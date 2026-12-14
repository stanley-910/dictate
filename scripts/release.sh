#!/bin/bash
# Cuts a release: scripts/release.sh 0.2.0
# Tags main as v0.2.0 with notes made from the feat:/fix: lines since the
# last release, pushes the tag and publishes a GitHub release (gh). Running
# apps see it within a day and offer the update. Pass --dry-run to only
# print the notes.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/tags.sh"
cd "$ROOT"

dry=0
[ "${1:-}" = --dry-run ] && { dry=1; shift; }
version="${1:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: scripts/release.sh [--dry-run] X.Y.Z" >&2; exit 2; }
tag="v$version"

last="$(current_tag "$ROOT" || true)"
if [ -n "$last" ] && ! tag_newer "$last" "$tag"; then
  echo "$tag is not newer than $last" >&2; exit 1
fi
range="${last:+$last..}HEAD"

# feat: and fix: subjects, newest first, without the prefix.
section() {
  git log --format=%s "$range" | sed -n "s/^$1: //p" | sed 's/^/- /'
}
if [ -z "$last" ]; then
  # The first release: the whole history is too long to list.
  feats="- The first tagged release. From here on, Dictate shows in the menu bar when a new one is out."
  fixes=""
else
  feats="$(section feat)"; fixes="$(section fix)"
fi
[ -n "$feats$fixes" ] || { echo "nothing to release since ${last:-the start}" >&2; exit 1; }
notes="$(
  [ -n "$feats" ] && printf '## New\n\n%s\n\n' "$feats"
  [ -n "$fixes" ] && printf '## Fixed\n\n%s\n\n' "$fixes"
  printf 'Update from the menu bar (Update to %s…), or run `dictate update`.\n' "$version"
)"

if [ "$dry" = 1 ]; then
  printf '%s %s\n\n%s\n' "$tag" "${last:+(since $last)}" "$notes"
  exit 0
fi

[ "$(git symbolic-ref --short HEAD)" = main ] || { echo "not on main" >&2; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "main has uncommitted changes" >&2; exit 1; }
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "main is not the same as origin/main; push or pull first" >&2; exit 1; }
command -v gh >/dev/null || { echo "needs the GitHub CLI (gh)" >&2; exit 1; }

echo "Running the tests"
swift test >/dev/null 2>&1 || { echo "swift test failed" >&2; exit 1; }

git tag -a "$tag" -m "dictate $version"
git push -q origin "$tag"
printf '%s\n' "$notes" | gh release create "$tag" --title "dictate $version" --notes-file - --verify-tag
echo "released $tag"
