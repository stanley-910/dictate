#!/bin/sh
# dictate installer. The one command:
#
#   curl -fsSL https://raw.githubusercontent.com/stanley-910/dictate/main/install.sh | sh
#
# Checks the Mac, gets the developer tools if they are missing, clones (or
# updates) the source, and hands over to scripts/setup.sh, which asks a few
# questions and does the rest. Run from a checkout (./install.sh) it uses
# that checkout instead of cloning.
#
# DICTATE_SRC     where to clone (default ~/.local/share/dictate/src)
# DICTATE_REPO    what to clone (default https://github.com/stanley-910/dictate.git)
# DICTATE_BRANCH  a branch to follow instead of releases (default: the
#                 newest release tag, or main before there is one)
set -eu

REPO="${DICTATE_REPO:-https://github.com/stanley-910/dictate.git}"
BRANCH="${DICTATE_BRANCH:-}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/dictate"
SRC="${DICTATE_SRC:-$DATA/src}"

if [ -t 1 ]; then B="$(printf '\033[1m')"; D="$(printf '\033[2m')"; R="$(printf '\033[31m')"; N="$(printf '\033[0m')"
else B=""; D=""; R=""; N=""; fi
say() { printf '%s\n' "$*"; }
die() { printf '%s%s%s\n' "$R" "$*" "$N" >&2; exit 1; }
# Answers come from the terminal: stdin is this script when piped from curl.
ask() {
  if [ -r /dev/tty ] && [ -z "${DICTATE_YES:-}" ]; then
    printf '%s' "$1" >/dev/tty; read -r reply </dev/tty || reply=""
  else reply=""; fi
}

say ""
say "${B}dictate${N} ${D}offline dictation for macOS${N}"
say ""

# The Mac
[ "$(uname -s)" = Darwin ] || die "dictate runs on macOS only."
os="$(sw_vers -productVersion)"
[ "${os%%.*}" -ge 14 ] || die "dictate needs macOS 14 (Sonoma) or later; this Mac has $os."
if [ "$(uname -m)" != arm64 ] && [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" != 1 ]; then
  say "${R}This is an Intel Mac.${N} dictate is built for Apple Silicon; it may build, but transcription"
  say "would run on the CPU and be slow."
  ask "Continue anyway? [y/N] "
  case "$reply" in [yY]*) ;; *) exit 1 ;; esac
fi

# Developer tools: Swift and git come with the Command Line Tools.
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swift >/dev/null 2>&1; then
  say "dictate is built from source, which needs Apple's Command Line Tools (Swift, git)."
  say "A macOS window will ask to install them; it takes a few minutes."
  xcode-select --install >/dev/null 2>&1 || true
  printf 'Waiting for the Command Line Tools'
  until xcode-select -p >/dev/null 2>&1 && xcrun --find swift >/dev/null 2>&1; do
    printf '.'; sleep 5
  done
  say " done."
fi
# A full Xcode whose license was never accepted makes every tool refuse.
if ! xcrun swift --version >/dev/null 2>&1; then
  if xcrun swift --version 2>&1 | grep -qi license; then
    say "Xcode's license has not been accepted yet; accepting it needs your password."
    sudo xcodebuild -license accept || die "Accept it with: sudo xcodebuild -license accept, then run this again."
  else
    die "Swift does not run: $(xcrun swift --version 2>&1 | head -1)"
  fi
fi

# The source: this checkout, or a clone.
here=""
case "$0" in */install.sh) here="$(cd "$(dirname "$0")" && pwd)" ;; esac
if [ -n "$here" ] && [ -f "$here/scripts/setup.sh" ] && [ -f "$here/Package.swift" ]; then
  SRC="$here"
  say "Using the checkout at ${B}$SRC${N}"
elif [ -d "$SRC/.git" ]; then
  say "Updating ${B}$SRC${N}"
  if [ -n "$(git -C "$SRC" status --porcelain --untracked-files=no)" ]; then
    say "${D}It has local changes, so it is left as it is.${N}"
  elif [ -n "$BRANCH" ] || git -C "$SRC" symbolic-ref -q HEAD >/dev/null; then
    # On a branch (an install from before releases, or DICTATE_BRANCH).
    b="${BRANCH:-$(git -C "$SRC" symbolic-ref --short HEAD)}"
    git -C "$SRC" fetch -q origin "$b" && git -C "$SRC" merge -q --ff-only FETCH_HEAD \
      || say "${D}Could not fast-forward; using it as it is.${N}"
  fi
  # A release checkout is moved to the newest release by setup.sh.
else
  # The newest release, or main before the first one.
  ref="$BRANCH"
  if [ -z "$ref" ]; then
    ref="$(git ls-remote --tags --refs "$REPO" 'v[0-9]*' 2>/dev/null | sed 's|.*refs/tags/||' \
      | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)"
    [ -n "$ref" ] || ref=main
  fi
  say "Downloading dictate ${B}$ref${N} to ${B}$SRC${N}"
  mkdir -p "$(dirname "$SRC")"
  # (A shallow clone of a tag warns that the tag "is not a commit"; it is fine.)
  err="$(git -c advice.detachedHead=false clone -q --depth 1 --branch "$ref" "$REPO" "$SRC" 2>&1)" \
    || { printf '%s\n' "$err" >&2; die "git clone $REPO failed."; }
fi

DICTATE_BOOTSTRAPPED=1 exec /bin/bash "$SRC/scripts/setup.sh"
