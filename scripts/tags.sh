# Release tags (vX.Y.Z). Sourced by setup.sh, update.sh and release.sh.

# The newest release tag on the remote (origin), or nothing.
latest_tag() {
  git -C "$1" ls-remote --tags --refs origin 'v[0-9]*' 2>/dev/null \
    | sed 's|.*refs/tags/||' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1
}

# The release this checkout is, or is built on ("v0.2.0"), or nothing.
current_tag() {
  git -C "$1" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null
}

# Whether tag $2 is a newer release than tag $1 (or $1 is empty).
tag_newer() {
  [ -n "$2" ] || return 1
  [ -z "$1" ] && return 0
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$2" ]
}

# Whether the checkout follows releases rather than a branch someone works
# on: a detached HEAD (as the installer leaves it), or the installer's own
# clone (an install from before releases, still on main).
follows_releases() {
  ! git -C "$1" symbolic-ref -q HEAD >/dev/null && return 0
  [ "$(cd "$1" && pwd -P)" = "$(cd "${XDG_DATA_HOME:-$HOME/.local/share}/dictate/src" 2>/dev/null && pwd -P)" ]
}

# Moves a release checkout to tag $2. Fails, changing nothing, on local edits.
move_to_tag() {
  [ -z "$(git -C "$1" status --porcelain --untracked-files=no)" ] || return 1
  git -C "$1" fetch -q --depth 1 origin tag "$2" && git -C "$1" checkout -q "$2"
}
