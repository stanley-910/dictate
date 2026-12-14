#!/bin/bash
# Remove dictate, asking about each part. The app goes; what took a while to
# get or is yours (models, settings, recordings and history) is kept unless
# you say otherwise. `dictate uninstall` runs this.
set -u
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/dictate"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/dictate"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dictate"
APP="$HOME/Applications/Dictate.app"
LABEL="cc.stanleywang.dictate"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SRC="$(cat "$DATA/source" 2>/dev/null || true)"

if [ -t 1 ]; then B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; N=$'\033[0m'; else B=""; D=""; G=""; N=""; fi
yes() {
  local hint="y/N"; [ "$2" = y ] && hint="Y/n"
  printf '  %s %s[%s]%s ' "$1" "$D" "$hint" "$N"
  IFS= read -r REPLY </dev/tty || REPLY=""
  case "${REPLY:-$2}" in [yY]*) return 0 ;; *) return 1 ;; esac
}
size() { du -sh "$@" 2>/dev/null | awk '{ s = $1 } END { print s }'; }
done_() { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }

printf '\n%sUninstall dictate%s\n\n' "$B" "$N"

if yes "Remove the app, its login item and the dictate command?" y; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  pkill -fx "$APP/Contents/MacOS/dictate" 2>/dev/null || true
  rm -rf "$APP" "$PLIST"
  for d in "$HOME/.local/bin" "$HOME/bin" /usr/local/bin; do
    [ -L "$d/dictate" ] && [ "$(readlink "$d/dictate")" = "$APP/Contents/MacOS/dictate" ] && rm -f "$d/dictate"
  done
  tccutil reset Accessibility "$LABEL" >/dev/null 2>&1 || true
  tccutil reset Microphone "$LABEL" >/dev/null 2>&1 || true
  defaults delete "$LABEL" >/dev/null 2>&1 || true
  done_ "App removed, permissions reset"
fi

if [ -d "$DATA/models" ] && yes "Delete the downloaded models ($(size "$DATA/models"))?" n; then
  rm -rf "$DATA/models"; done_ "Models deleted"
fi

if [ -d "$STATE" ] && yes "Delete your recordings, history and logs ($(size "$STATE"))?" n; then
  rm -rf "$STATE"; done_ "Recordings and history deleted"
fi

if [ -e "$CONFIG_DIR" ]; then
  if [ -L "$CONFIG_DIR/config.json" ]; then
    printf '  %sSettings are a link into %s; left alone.%s\n' "$D" "$(readlink "$CONFIG_DIR/config.json")" "$N"
  elif yes "Delete your settings ($CONFIG_DIR)?" n; then
    rm -rf "$CONFIG_DIR"; done_ "Settings deleted"
  fi
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -q '"dictate-dev"' \
  && yes "Delete the dictate-dev signing certificate from your keychain?" n; then
  security delete-identity -c dictate-dev >/dev/null 2>&1 && done_ "Certificate deleted"
fi

# Only the installer's own clone, never a checkout you made.
if [ -n "$SRC" ] && [ "$SRC" = "$DATA/src" ] && [ -d "$SRC" ] && yes "Delete the source the installer downloaded ($(size "$SRC"))?" y; then
  rm -rf "$SRC"; done_ "Source deleted"
fi
[ -f "$DATA/source" ] && [ ! -d "$SRC" ] && rm -f "$DATA/source"
rmdir "$DATA" 2>/dev/null || true
printf '\n  Done.\n\n'
