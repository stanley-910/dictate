#!/bin/bash
# `hum update`: moves the source to the newest release, then rebuilds
# and reinstalls. Settings, models and recordings are not touched.
# A checkout on a branch (someone working on hum) is fast-forwarded to
# its upstream instead.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/tags.sh"
# Links left at the old paths by the move from Dictate are no longer needed.
"$ROOT/scripts/migrate.sh" --tidy
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
DAEMON_LOG="$XDG_STATE_HOME/hum/hum.log"
APP="$HOME/Applications/Hum.app"

B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; R=$'\033[31m'; N=$'\033[0m'
[ -t 1 ] || { B=; D=; G=; R=; N=; }
say() { printf '%s\n' "$*"; }
die() { printf '%s%s%s\n' "$R" "$*" "$N" >&2; exit 1; }

app_version() { /usr/bin/plutil -extract HumVersion raw -o - "$APP/Contents/Info.plist" 2>/dev/null; }
installed="$(app_version || echo none)"
say "${B}Updating hum${N} ${D}(installed: $installed, source: $ROOT)${N}"

[ -d "$ROOT/.git" ] || die "$ROOT is not a git checkout, so it cannot be updated; run the install command again."
if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  say "${D}$ROOT has local changes, so the source is left as it is and rebuilt.${N}"
elif follows_releases "$ROOT"; then
  have="$(current_tag "$ROOT")"
  want="$(latest_tag "$ROOT")"
  [ -n "$want" ] || die "Could not find a release (no network, or none published yet)."
  if tag_newer "$have" "$want"; then
    say "Getting $want ${D}(was ${have:-none})${N}"
    move_to_tag "$ROOT" "$want" || die "Could not get $want."
  else
    say "The source is at the newest release, $want."
  fi
else
  branch="$(git -C "$ROOT" symbolic-ref --short HEAD)"
  if git -C "$ROOT" fetch -q --tags origin 2>/dev/null && git -C "$ROOT" rev-parse -q --verify '@{u}' >/dev/null; then
    git -C "$ROOT" merge -q --ff-only '@{u}' || die "Could not fast-forward $branch; update it by hand."
    say "Fast-forwarded $branch ${D}(a branch checkout follows its upstream, not releases)${N}"
  else
    say "${D}Could not fetch $branch's upstream; rebuilding it as it is.${N}"
  fi
fi

source_version="$(git -C "$ROOT" describe --tags --match 'v[0-9]*' 2>/dev/null)"
if [ "${source_version#v}" = "$installed" ] && [ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  say "${G}hum $installed is up to date.${N}"
  exit 0
fi

say "Building ${D}(about a minute)${N}"
log="$(mktemp -t hum-update)"
"$ROOT/scripts/build-app.sh" >"$log" 2>&1 || { tail -20 "$log" >&2; die "The build failed; hum was not changed. Log: $log"; }
start=0; [ -f "$DAEMON_LOG" ] && start=$(wc -c <"$DAEMON_LOG" | tr -d ' ')
"$ROOT/scripts/install.sh" --no-build >>"$log" 2>&1 || { tail -20 "$log" >&2; die "Could not install. Log: $log"; }
rm -f "$log"

now="$(app_version || echo unknown)"
for _ in $(seq 1 30); do
  if [ -f "$DAEMON_LOG" ] && tail -c +"$((start + 1))" "$DAEMON_LOG" | grep -q '^.* ready: \|waiting for Accessibility\|Accessibility not granted'; then break; fi
  sleep 1
done
if tail -c +"$((start + 1))" "$DAEMON_LOG" 2>/dev/null | grep -q 'Accessibility not granted\|waiting for Accessibility'; then
  say "${G}Updated to $now.${N} macOS wants Accessibility allowed again: System Settings > Privacy & Security > Accessibility."
else
  say "${G}Updated to $now${N} and restarted."
fi
