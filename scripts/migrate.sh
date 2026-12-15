#!/bin/bash
# Moves an install from before the rename (Dictate) over to Hum: settings,
# models, recordings, logs, menu choices, the launch agent and the command.
# install.sh and setup.sh run it; it does nothing once there is nothing left
# to move, so running it again is safe.
#
# A Dictate 0.1.x `dictate update` is still running while this runs, and
# looks for its log and data at the old paths afterwards, so those paths are
# left as links to the new ones. `--tidy` removes the links (update.sh and
# setup.sh run it first). `--early` only moves the folders, leaving links so
# the old app keeps working: setup.sh runs it before reading the settings,
# and the rest happens once the new app is built.
set -u

CONFIG_BASE="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_BASE="${XDG_DATA_HOME:-$HOME/.local/share}"
STATE_BASE="${XDG_STATE_HOME:-$HOME/.local/state}"
OLD_LABEL=cc.stanleywang.dictate
NEW_LABEL=cc.stanleywang.hum
OLD_PLIST="$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
NEW_PLIST="$HOME/Library/LaunchAgents/$NEW_LABEL.plist"
OLD_APP="$HOME/Applications/Dictate.app"
NEW_BIN="$HOME/Applications/Hum.app/Contents/MacOS/hum"
BIN_DIR="$HOME/.local/bin"

say() { printf '%s\n' "$*"; }

tidy() {
  local base
  for base in "$CONFIG_BASE" "$DATA_BASE" "$STATE_BASE"; do
    [ -L "$base/dictate" ] && rm -f "$base/dictate"
  done
  [ -L "$STATE_BASE/hum/dictate.log" ] && rm -f "$STATE_BASE/hum/dictate.log"
  return 0
}
if [ "${1:-}" = --tidy ]; then tidy; exit 0; fi

real_dir() { [ -d "$1" ] && [ ! -L "$1" ]; }
early=0; [ "${1:-}" = --early ] && early=1
if ! { [ -e "$OLD_APP" ] || [ -f "$OLD_PLIST" ] || real_dir "$CONFIG_BASE/dictate" \
  || real_dir "$DATA_BASE/dictate" || real_dir "$STATE_BASE/dictate"; }; then
  exit 0
fi

say "Moving Dictate over to Hum"

# move_dir OLD NEW LINK: OLD's contents into NEW. With NEW missing it is a
# rename; otherwise what NEW lacks is moved and the rest stays in OLD.
# LINK=1 leaves OLD as a link to NEW for a running pre-rename updater.
move_dir() {
  local old="$1" new="$2" link="$3" entry
  real_dir "$old" || return 0
  if [ ! -e "$new" ]; then
    mkdir -p "$(dirname "$new")"
    mv "$old" "$new" || return 1
  else
    for entry in "$old"/* "$old"/.[!.]* "$old"/..?*; do
      [ -e "$entry" ] || [ -L "$entry" ] || continue
      [ -e "$new/$(basename "$entry")" ] || mv "$entry" "$new/"
    done
    rmdir "$old" 2>/dev/null || { say "  Left $old: what is still in it is also in $new."; return 0; }
  fi
  [ "$link" = 1 ] && ln -s "$new" "$old"
  say "  ~${old#"$HOME"} -> ~${new#"$HOME"}"
}
move_dir "$CONFIG_BASE/dictate" "$CONFIG_BASE/hum" 1
move_dir "$DATA_BASE/dictate" "$DATA_BASE/hum" 1
move_dir "$STATE_BASE/dictate" "$STATE_BASE/hum" 1

# The log is hum.log now; the old name points at it.
if [ -f "$STATE_BASE/hum/dictate.log" ] && [ ! -L "$STATE_BASE/hum/dictate.log" ] && [ ! -e "$STATE_BASE/hum/hum.log" ]; then
  mv "$STATE_BASE/hum/dictate.log" "$STATE_BASE/hum/hum.log" && ln -s hum.log "$STATE_BASE/hum/dictate.log"
fi

# Paths written down before the rename: where the source is, and the model.
note="$DATA_BASE/hum/source"
if [ -f "$note" ] && grep -q "^$DATA_BASE/dictate/" "$note"; then
  sed "s#^$DATA_BASE/dictate/#$DATA_BASE/hum/#" "$note" >"$note.new" && mv "$note.new" "$note"
fi
config="$CONFIG_BASE/hum/config.json"
if [ -e "$config" ] && grep -q '/\.local/share/dictate/' "$config"; then
  # Edit the file a link points at (a dotfiles repo, say), not the link.
  target="$(perl -MCwd -e 'print Cwd::abs_path(shift)' "$config")"
  perl -pi -e 's#/\.local/share/dictate/#/.local/share/hum/#g' "$target" && say "  Model path in the config now points at ~/.local/share/hum"
fi

[ "$early" = 1 ] && exit 0

# Stop the old daemon (only the daemon: a running `dictate update` has arguments).
launchctl bootout "gui/$(id -u)/$OLD_LABEL" 2>/dev/null || true
pkill -fx "$OLD_APP/Contents/MacOS/dictate" 2>/dev/null || true
# Only the old app read the settings through the old path.
[ -L "$CONFIG_BASE/dictate" ] && rm -f "$CONFIG_BASE/dictate"

# Menu choices (microphone, style, mute) live in the app's defaults.
if defaults read "$OLD_LABEL" >/dev/null 2>&1; then
  if ! defaults read "$NEW_LABEL" >/dev/null 2>&1; then
    defaults export "$OLD_LABEL" - | defaults import "$NEW_LABEL" -
  fi
  defaults delete "$OLD_LABEL" >/dev/null 2>&1 || true
fi

# The launch agent, renamed with the same settings.
if [ -f "$OLD_PLIST" ]; then
  if [ ! -f "$NEW_PLIST" ]; then
    sed -e "s#$OLD_LABEL#$NEW_LABEL#g" -e 's#Dictate\.app/Contents/MacOS/dictate#Hum.app/Contents/MacOS/hum#g' \
      -e 's#/dictate/dictate\.log#/hum/hum.log#g' "$OLD_PLIST" >"$NEW_PLIST"
  fi
  rm -f "$OLD_PLIST"
fi

# The command: `hum`, with `dictate` kept as a quiet alias so scripts that
# run `dictate listen` keep working.
if [ -e "$BIN_DIR/dictate" ] || [ -L "$BIN_DIR/dictate" ]; then
  ln -sf "$NEW_BIN" "$BIN_DIR/hum"
  rm -f "$BIN_DIR/dictate"
  cat >"$BIN_DIR/dictate" <<'EOF'
#!/bin/sh
# dictate is now called hum.
[ -t 2 ] && echo "(dictate is now called hum)" >&2
exec "$HOME/.local/bin/hum" "$@"
EOF
  chmod 755 "$BIN_DIR/dictate"
  say "  The command is hum now; dictate still works and runs it."
fi

rm -rf "$OLD_APP"
# Grants for the old app, which is gone; Hum asks for its own.
tccutil reset Accessibility "$OLD_LABEL" >/dev/null 2>&1 || true
tccutil reset Microphone "$OLD_LABEL" >/dev/null 2>&1 || true
say "  macOS will ask again for Microphone and Accessibility, this time for Hum."
