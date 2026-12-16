#!/bin/bash
# Guided setup: asks which model, language and hotkey, then downloads,
# builds, installs, walks through the macOS permissions and has you try it.
# install.sh runs it after getting the source; `hum setup` runs it again
# later to change the model or hotkey, or to update.
#
# Safe to run again: what is already there (model, certificate, config keys
# not asked about) is kept. Without a terminal to ask (or HUM_YES=1) it
# takes the recommended answers; HUM_MODEL (an id from models.sh or a
# path), HUM_LANGUAGE, HUM_HOTKEY, HUM_LOGIN and HUM_CERT
# (1 or 0) override them.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/models.sh"
. "$ROOT/scripts/tags.sh"
# hum itself finds its home with getpwuid, not $HOME; exported, these
# make it read and write the same files this script does.
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/hum"
STATE="$XDG_STATE_HOME/hum"
CONFIG="$XDG_CONFIG_HOME/hum/config.json"
APP="$HOME/Applications/Hum.app"
BIN_IN_APP="$APP/Contents/MacOS/hum"
LABEL="cc.stanleywang.hum"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DAEMON_LOG="$STATE/hum.log"
SETUP_LOG="$DATA/setup.log"
# Settings and models from before the rename to Hum, moved over first so
# they are read below; the rest moves once Hum is installed.
"$ROOT/scripts/migrate.sh" --early
mkdir -p "$DATA" "$STATE"
: >"$SETUP_LOG"

# ---------- terminal helpers ----------

if [ -t 1 ]; then
  B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; C=$'\033[36m'; N=$'\033[0m'
else B=""; D=""; G=""; Y=""; R=""; C=""; N=""; fi
INTERACTIVE=0
if [ -z "${HUM_YES:-}" ] && { : </dev/tty; } 2>/dev/null; then INTERACTIVE=1; fi

STEP=0
STEPS=8
step() { STEP=$((STEP + 1)); printf '\n%s[%d/%d] %s%s\n' "$B" "$STEP" "$STEPS" "$1" "$N"; }
note() { printf '      %s\n' "$*"; }
dim() { printf '      %s%s%s\n' "$D" "$*" "$N"; }
ok() { printf '  %s✓%s   %s\n' "$G" "$N" "$*"; }
warn() { printf '  %s!%s   %s\n' "$Y" "$N" "$*"; }
die() {
  printf '\n  %s✗   %s%s\n' "$R" "$*" "$N" >&2
  [ -s "$SETUP_LOG" ] && { printf '\n%sLast lines of %s:%s\n' "$D" "$SETUP_LOG" "$N"; tail -15 "$SETUP_LOG"; } >&2
  printf '\nFix that and run the same command again; finished steps are skipped.\n' >&2
  exit 1
}

# ask PROMPT DEFAULT: sets REPLY (DEFAULT when there is no one to ask).
ask() {
  if [ "$INTERACTIVE" = 1 ]; then
    printf '      %s %s[%s]%s ' "$1" "$D" "$2" "$N" >/dev/tty
    IFS= read -r REPLY </dev/tty || REPLY=""
    [ -n "$REPLY" ] || REPLY="$2"
  else REPLY="$2"; fi
}
# yes PROMPT DEFAULT(y|n): true for yes.
yes() {
  local hint="y/N"; [ "$2" = y ] && hint="Y/n"
  if [ "$INTERACTIVE" = 1 ]; then
    printf '      %s %s[%s]%s ' "$1" "$D" "$hint" "$N" >/dev/tty
    IFS= read -r REPLY </dev/tty || REPLY=""
  else REPLY=""; fi
  case "${REPLY:-$2}" in [yY]*) return 0 ;; *) return 1 ;; esac
}
# choose DEFAULT OPTION...: numbered menu; sets CHOICE to the number picked.
choose() {
  local def="$1"; shift
  local i=1
  for opt in "$@"; do
    if [ "$i" = "$def" ]; then printf '      %s%d)%s %s\n' "$C" "$i" "$N" "$opt"
    else printf '      %d) %s\n' "$i" "$opt"; fi
    i=$((i + 1))
  done
  while :; do
    ask "Choose 1-$#:" "$def"
    case "$REPLY" in *[!0-9]* | "") ;; *) if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le $# ]; then CHOICE="$REPLY"; return; fi ;; esac
    note "${Y}Type a number from 1 to $#.${N}"
  done
}
# quietly LABEL CMD...: runs CMD into the setup log with a spinner.
quietly() {
  local label="$1"; shift
  printf '\n== %s\n' "$label" >>"$SETUP_LOG"
  "$@" >>"$SETUP_LOG" 2>&1 &
  local pid=$! t0=$SECONDS i=0 frames='|/-\'
  while kill -0 "$pid" 2>/dev/null; do
    if [ -t 1 ]; then printf '\r  %s%s%s   %s %s(%ds)%s' "$C" "${frames:i++%4:1}" "$N" "$label" "$D" $((SECONDS - t0)) "$N"; fi
    sleep 0.2
  done
  wait "$pid"; local rc=$?
  [ -t 1 ] && printf '\r\033[K'
  if [ "$rc" = 0 ]; then ok "$label $D($((SECONDS - t0))s)$N"; else return "$rc"; fi
}
hotkey_name() {
  printf '%s' "$1" | awk -F+ '{ for (i = 1; i <= NF; i++) { n = split($i, w, "_"); p = ""; for (j = 1; j <= n; j++) p = p (j > 1 ? " " : "") toupper(substr(w[j], 1, 1)) substr(w[j], 2); out = out (i > 1 ? "+" : "") p } print out }'
}
# Reads a key of the current config, "" when unset. Plain JSON, no jq needed.
config_get() {
  [ -f "$CONFIG" ] || return 0
  /usr/bin/plutil -extract "$1" raw -o - "$CONFIG" 2>/dev/null || true
}

# ---------- what is there already ----------

ram_gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))
chip="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo Mac)"
arm=0; [ "$(uname -m)" = arm64 ] && arm=1
cur_model="$(config_get model)"
if [ -z "$cur_model" ]; then
  # No model key: hum uses Transcribe 2, or Transcribe 1 when only that
  # is downloaded (an install from before 2 was the default).
  cur_model="$(model_path cohere2-q8)"
  [ -f "$cur_model" ] || [ ! -f "$(model_path cohere-q8)" ] || cur_model="$(model_path cohere-q8)"
fi
cur_model_abs="${cur_model/#\~/$HOME}"
cur_hotkey="$(config_get hotkey)"; [ -n "$cur_hotkey" ] || cur_hotkey="control+space"
cur_language="$(config_get language)"
# null in the config: let the model detect it.
[ -f "$CONFIG" ] && [ "$(/usr/bin/plutil -type language "$CONFIG" 2>/dev/null)" = null ] && cur_language=auto
have_cert=0; security find-identity -v -p codesigning 2>/dev/null | grep -q '"hum-dev"\|"dictate-dev"' && have_cert=1
reinstall=0; [ -d "$APP" ] && reinstall=1

printf '%s\n' "$ROOT" >"$DATA/source"

printf '\n%sSetting up hum%s %s(%s, %d GB memory, macOS %s)%s\n' "$B" "$N" "$D" "$chip" "$ram_gb" "$(sw_vers -productVersion)" "$N"
if [ "$reinstall" = 1 ]; then dim "hum is already installed; this updates it and keeps your settings unless you change them."; fi
[ "$INTERACTIVE" = 1 ] || dim "No terminal to ask, so the recommended answers are used."

# A release checkout (what the installer makes): offer the newest release.
if [ -d "$ROOT/.git" ] && follows_releases "$ROOT" && git -C "$ROOT" remote get-url origin >/dev/null 2>&1; then
  have_tag="$(current_tag "$ROOT")"; want_tag="$(latest_tag "$ROOT")"
  if tag_newer "$have_tag" "$want_tag"; then
    if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
      dim "hum $want_tag is out, but $ROOT has local changes, so it stays as it is."
    elif yes "hum $want_tag is out (this is ${have_tag:-older}). Update to it?" y; then
      move_to_tag "$ROOT" "$want_tag" && HUM_BOOTSTRAPPED=1 exec /bin/bash "$ROOT/scripts/setup.sh" "$@"
      warn "Could not update; going on with this version."
    fi
  fi
# A re-run from `hum setup` on a branch: offer what is new upstream.
elif [ -z "${HUM_BOOTSTRAPPED:-}" ] && [ -d "$ROOT/.git" ] && git -C "$ROOT" remote get-url origin >/dev/null 2>&1; then
  if git -C "$ROOT" fetch -q origin 2>/dev/null; then
    upstream="$(git -C "$ROOT" rev-parse -q --verify '@{u}' 2>/dev/null || true)"
    if [ -n "$upstream" ] && [ "$(git -C "$ROOT" rev-list --count "HEAD..$upstream")" -gt 0 ]; then
      if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
        dim "There is a newer version, but $ROOT has local changes, so it stays as it is."
      elif yes "A newer version of hum is available. Update to it?" y; then
        git -C "$ROOT" merge -q --ff-only "$upstream" && HUM_BOOTSTRAPPED=1 exec /bin/bash "$ROOT/scripts/setup.sh" "$@"
        warn "Could not update; going on with this version."
      fi
    fi
  fi
fi

# ---------- questions ----------

step "Language"
cohere_lang=1
if [ -n "${HUM_LANGUAGE:-}" ]; then
  language="$HUM_LANGUAGE"
else
  default_lang="${cur_language:-en}"
  note "Which language will you dictate in? Cohere Transcribe, the model hum is tuned for, knows:"
  printf '%s\n' "$COHERE_LANGUAGES" | awk '{ printf "%s%-3s %-11s", (NR % 4 == 1 ? "      " : ""), $1, $2; if (NR % 4 == 0) print "" } END { if (NR % 4) print "" }'
  dim "Another language works too, with a different model (you will be offered one)."
  ask "Language code:" "$default_lang"
  language="$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]')"
fi
[ "$language" = auto ] || printf '%s\n' "$COHERE_LANGUAGES" | awk -v l="$language" '$1 == l { f = 1 } END { exit !f }' || cohere_lang=0
if [ "$cohere_lang" = 1 ]; then ok "Language: $language"
else warn "Cohere Transcribe does not know \"$language\"; Whisper large-v3-turbo (99 languages) will be recommended."; fi

step "Speech model"
# Recommended: Cohere Q8, Q4 on 8 GB Macs; Parakeet (smallest, fastest) on
# Intel, where everything runs on the CPU; Whisper for other languages.
if [ "$cohere_lang" = 0 ]; then rec=whisper-turbo
elif [ "$arm" = 0 ]; then rec=parakeet-v3
elif [ "$ram_gb" -le 8 ]; then rec=cohere2-q4
else rec=cohere2-q8; fi

model_line() { printf '%-22s %7s   %s' "$(model_field "$1" 7)" "$(model_size "$1")" "$(model_field "$1" 8)"; }

model_id=""; model_file=""
if [ -n "${HUM_MODEL:-}" ]; then
  if [ -n "$(model_field "$HUM_MODEL" 2)" ]; then model_id="$HUM_MODEL"; else model_file="$HUM_MODEL"; fi
else
  note "hum runs the model on this Mac; nothing you say leaves it. Downloaded once from Hugging Face."
  opts=(); ids=()
  have_current=0
  if [ "$reinstall" = 1 ] && [ -f "$cur_model_abs" ]; then
    have_current=1
    opts+=("Keep the current model     ${D}$(basename "$cur_model_abs")${N}"); ids+=(keep)
  fi
  for id in cohere2-q8 cohere2-q4; do
    tag=""; [ "$id" = "$rec" ] && tag="  ${G}← recommended${N}"
    opts+=("$(model_line "$id")$tag"); ids+=("$id")
  done
  opts+=("Other models…"); ids+=(other)
  opts+=("A model file I already have"); ids+=(file)
  def=1
  if [ "$have_current" = 0 ]; then
    case "$rec" in cohere2-q8) def=1 ;; cohere2-q4) def=2 ;; *) def=3 ;; esac
  fi
  # On Transcribe 1 from before 2 was the default: suggest moving up.
  if [ "$have_current" = 1 ]; then
    case "$(model_id_for_path "$cur_model_abs")" in cohere-q8 | cohere-q4)
      note "You are on Cohere Transcribe 1. Version 2 makes about a quarter fewer mistakes"
      note "and is a little faster; the old file stays on disk, so you can switch back."
      case "$rec" in cohere2-q8) def=2 ;; cohere2-q4) def=3 ;; esac ;;
    esac
  fi
  [ "$ram_gb" -le 8 ] && [ "$arm" = 1 ] && dim "With ${ram_gb} GB of memory, Q4 leaves more room for your other apps."
  choose "$def" "${opts[@]}"
  pick="${ids[$((CHOICE - 1))]}"
  case "$pick" in
    keep) model_file="$cur_model_abs" ;;
    other)
      note "Parakeet and Whisper also run on transcribe.cpp. hum's text rules were tuned on"
      note "Cohere, so expect a few more rough edges in punctuation and formatting with them."
      def=1; [ "$rec" = whisper-turbo ] && def=2
      others=(parakeet-v3 whisper-turbo cohere-q8)
      choose "$def" "$(model_line parakeet-v3)" "$(model_line whisper-turbo)" "$(model_line cohere-q8)"
      model_id="${others[$((CHOICE - 1))]}" ;;
    file)
      note "A transcribe.cpp GGUF (Cohere, Parakeet, Whisper, Canary, Qwen3-ASR, Granite, …)."
      dim "More at https://huggingface.co/handy-computer"
      while :; do
        ask "Path to the .gguf:" ""
        f="${REPLY/#\~/$HOME}"
        if [ -f "$f" ] && [ "$(head -c 4 "$f")" = GGUF ]; then model_file="$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"; break; fi
        note "${Y}That is not a GGUF file. Try again, or press Ctrl-C to stop.${N}"
      done ;;
    *) model_id="$pick" ;;
  esac
fi
if [ -n "$model_id" ]; then
  model_file="$(model_path "$model_id")"
  ok "Model: $(model_field "$model_id" 7) $D($(model_size "$model_id"))$N"
else
  model_id="$(model_id_for_path "$model_file")"
  ok "Model: $(basename "$model_file")"
fi
case "$model_id:$language" in
  parakeet-*:en | parakeet-*:fr | parakeet-*:de | parakeet-*:es | parakeet-*:it | parakeet-*:pt | parakeet-*:nl | parakeet-*:pl | parakeet-*:el) ;;
  parakeet-*) warn "Parakeet knows European languages only, so \"$language\" will not work well with it." ;;
esac
# The language hint: Parakeet detects the language itself.
case "$model_id:$language" in parakeet-*:* | *:auto) language_value=null ;; *) language_value="$language" ;; esac

step "Hotkey"
if [ -n "${HUM_HOTKEY:-}" ]; then
  hotkey="$HUM_HOTKEY"
else
  note "Tap it to start, talk, tap again: the text is typed where your cursor is."
  note "Or hold it while you talk and let go. Escape cancels."
  keys=(control+space option+space right_command fn)
  labels=("Control+Space" "Option+Space" "Right Command   ${D}(the key alone)${N}" "Fn              ${D}(the globe key alone)${N}")
  def=1; i=1
  for k in "${keys[@]}"; do [ "$k" = "$cur_hotkey" ] && def=$i; i=$((i + 1)); done
  extra=()
  if [ "$def" = 1 ] && [ "$cur_hotkey" != control+space ]; then
    extra=("Keep $(hotkey_name "$cur_hotkey")"); keys=("$cur_hotkey" "${keys[@]}"); labels=("${extra[@]}" "${labels[@]}")
  fi
  labels+=("Something else"); keys+=(other)
  choose "$def" "${labels[@]}"
  hotkey="${keys[$((CHOICE - 1))]}"
  if [ "$hotkey" = other ]; then
    dim "Modifiers joined with +: control, option, command, shift; then a key: space, a-z, f1-f19,"
    dim "or one modifier alone such as right_option."
    ask "Hotkey:" "control+space"
    hotkey="$(printf '%s' "$REPLY" | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
  fi
fi
ok "Hotkey: $(hotkey_name "$hotkey")"
[ "$hotkey" = fn ] && dim "Set System Settings > Keyboard > \"Press 🌐 key to\" to \"Do Nothing\" so macOS leaves Fn alone."

step "A few choices"
if [ -n "${HUM_LOGIN:-}" ]; then login="$HUM_LOGIN"
elif yes "Start hum when you log in?" y; then login=1; else login=0; fi
make_cert=0
if [ -n "${HUM_CERT:-}" ]; then make_cert="$HUM_CERT"
elif [ "$have_cert" = 0 ]; then
  note "macOS ties the Microphone and Accessibility permissions to how the app is signed. A local"
  note "signing certificate (made on this Mac, no Apple account) keeps them across updates; without"
  note "it you approve both again after every update. macOS may ask for your login password."
  if yes "Create the certificate?" y; then make_cert=1; fi
fi

# The CLI: a dir already on PATH, else ~/.local/bin added to the shell profile.
bin_dir=""; add_path=0
for d in "$HOME/.local/bin" "$HOME/bin" /usr/local/bin; do
  case ":$PATH:" in *":$d:"*) if [ -w "$d" ] || { [ ! -e "$d" ] && [ "${d#"$HOME"}" != "$d" ]; }; then bin_dir="$d"; break; fi ;; esac
done
if [ -z "$bin_dir" ]; then
  bin_dir="$HOME/.local/bin"
  note "The \`hum\` command (transcribe files, check setup) goes in ~/.local/bin, which is not on your PATH."
  if yes "Add ~/.local/bin to your PATH in ~/.zprofile?" y; then add_path=1; fi
fi

printf '\n'
note "${B}Ready.${N} This downloads what is missing, builds hum (a few minutes) and installs it"
note "to ~/Applications. You can leave it running; it will ask for you at the permissions step."
if [ "$INTERACTIVE" = 1 ] && ! yes "Start?" y; then printf '      Nothing changed.\n'; exit 0; fi

# ---------- work ----------

step "Download"
quietly "transcribe.cpp library" "$ROOT/scripts/fetch-deps.sh" || die "Could not download transcribe.cpp."
if [ -n "$model_id" ] && [ "$(model_field "$model_id" 2)" != "" ]; then
  if [ -f "$model_file" ] && [ "$(shasum -a 256 "$model_file" | cut -d' ' -f1)" = "$(model_field "$model_id" 5)" ]; then
    ok "$(model_field "$model_id" 7) already downloaded"
  else
    fetch_model "$model_id" || true
    [ -f "$model_file" ] || die "The model download did not finish. Run again to resume it."
    ok "$(model_field "$model_id" 7) downloaded"
  fi
fi

step "Build and install"
if [ "$make_cert" = 1 ]; then
  if "$ROOT/scripts/make-cert.sh" >>"$SETUP_LOG" 2>&1; then ok "Signing certificate created"
  else warn "Could not create the certificate; going on with ad-hoc signing. See $SETUP_LOG"; fi
fi
quietly "Build hum" "$ROOT/scripts/build-app.sh" || die "The build failed."
BUILT="$ROOT/dist/Hum.app/Contents/MacOS/hum"
quietly "Check the model loads" "$BUILT" model "$model_file" || die "hum could not load $model_file."
grep -E '^(model|runs on):' "$SETUP_LOG" | tail -2 | sed 's/^/      /'
if [ "$(tail -5 "$SETUP_LOG" | grep -c 'runs on: CPU')" -gt 0 ]; then warn "The model runs on the CPU here, so transcription will be slow."; fi

# Only keys asked about and changed are written; the rest of the file is kept.
tilde='~'
model_value="$model_file"
case "$model_file" in "$HOME"/*) model_value="$tilde${model_file#"$HOME"}" ;; esac
# set_key KEY VALUE DEFAULT: writes KEY unless it already says VALUE, or is
# absent and VALUE is what an absent key means.
set_key() {
  local type now
  if type="$(/usr/bin/plutil -type "$1" "$CONFIG" 2>/dev/null)"; then
    if [ "$type" = null ]; then now=null; else now="$(config_get "$1")"; fi
    [ "${now/#\~/$HOME}" = "${2/#\~/$HOME}" ] && return 0
  else
    [ "${2/#\~/$HOME}" = "${3/#\~/$HOME}" ] && return 0
  fi
  "$BUILT" config set "$1" "$2" >>"$SETUP_LOG" 2>&1
}
# A new install starts from the starter settings (no recordings or history kept,
# example word rules); an existing config is left as it is.
"$BUILT" config starter >>"$SETUP_LOG" 2>&1 || die "Could not write $CONFIG."
{ set_key model "$model_value" "$HOME/.local/share/hum/models/cohere-transcribe-2.0-Q8_0.gguf" && set_key language "$language_value" en \
  && set_key hotkey "$hotkey" control+space; } || die "Could not write $CONFIG."
ok "Settings saved to ${CONFIG/#$HOME/~}"

if [ "$login" = 1 ]; then
  mkdir -p "$(dirname "$PLIST")"
  cat >"$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$BIN_IN_APP</string></array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF
elif [ -f "$PLIST" ]; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
fi

log_start=0; [ -f "$DAEMON_LOG" ] && log_start=$(wc -c <"$DAEMON_LOG" | tr -d ' ')
quietly "Install to ~/Applications" "$ROOT/scripts/install.sh" --no-build || die "Could not install."
[ "$login" = 1 ] && ok "Starts when you log in" || { open "$APP"; ok "Started"; }

mkdir -p "$bin_dir"
ln -sf "$BIN_IN_APP" "$bin_dir/hum"
if [ "$add_path" = 1 ] && ! grep -qs '.local/bin' "$HOME/.zprofile"; then
  printf '\n# hum\nexport PATH="$HOME/.local/bin:$PATH"\n' >>"$HOME/.zprofile"
fi
ok "\`hum\` command in ${bin_dir/#$HOME/~}"

# ---------- permissions and a first try ----------

# new_log: what the daemon logged since it was started above.
new_log() { [ -f "$DAEMON_LOG" ] && tail -c +"$((log_start + 1))" "$DAEMON_LOG" || true; }
# drain_tty: what was typed or pasted without Return, into TYPED. The
# terminal holds a partial line until it leaves canonical mode.
drain_tty() {
  local saved; saved="$(stty -g </dev/tty)"
  stty -icanon min 0 time 2 </dev/tty
  TYPED="$(dd bs=4096 count=1 </dev/tty 2>/dev/null)"
  stty "$saved" </dev/tty
}
# wait_log OK_PATTERN SECONDS: until a new log line matches, Enter skips.
# Returns 0 on a match, 1 on Enter or timeout. Text typed (or pasted) here
# also ends the wait, and is left in TYPED.
wait_log() {
  local t0=$SECONDS; TYPED=""
  while [ $((SECONDS - t0)) -lt "$2" ]; do
    new_log | grep -q "$1" && return 0
    if [ "$INTERACTIVE" = 1 ]; then
      if IFS= read -r -t 1 TYPED </dev/tty; then sleep 1.5; new_log | grep -q "$1" && return 0; return 1; fi
      # A paste with no Return stays in the terminal's line; take it so it
      # does not end up at the shell prompt afterwards.
      if new_log | grep -q "$1"; then
        sleep 1; drain_tty
        return 0
      fi
    else sleep 1; fi
  done
  return 1
}

step "Permissions"
hk="$(hotkey_name "$hotkey")"
if [ "$INTERACTIVE" = 0 ]; then
  dim "Open Hum and approve Microphone and Accessibility when macOS asks."
elif wait_log " ready: " 5; then
  ok "Accessibility already allowed"
else
  note "macOS asks two things now. Allow both; hum does nothing without them:"
  note "  ${B}Microphone${N}     to hear you."
  note "  ${B}Accessibility${N}  to see the hotkey and type the text where your cursor is."
  note "For Accessibility, macOS opens System Settings: turn on ${B}Hum${N} in the list."
  note "${D}If Hum is already there and on, turn it off and on again (an older build is remembered).${N}"
  sleep 2
  if ! new_log | grep -q " ready: "; then
    open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
  fi
  dim "Waiting… (press Enter to skip)"
  if wait_log " ready: " 600; then ok "Accessibility allowed"
  else warn "Not allowed yet. hum keeps checking; turn on Hum under Privacy & Security > Accessibility."; fi
fi
if [ "$INTERACTIVE" = 1 ] && new_log | grep -q "asking for Screen Recording"; then
  note "One more, and optional: ${B}Screen Recording${N}."
  note "While you record, a small bird shows by your cursor. With Screen Recording, it turns"
  note "black or white to stand out against what is under it. Hum reads only the few pixels"
  note "under the bird, about once a second; it never saves a picture or sends anything."
  note "Turn on ${B}Hum${N} in the list System Settings opened. If macOS asks to quit and reopen Hum, let it."
  note "${D}Skip it and the bird follows light and dark mode; Settings › Appearance › Match the background turns it off.${N}"
fi
if new_log | grep -q "microphone access denied"; then
  warn "Microphone access was denied."
  note "Turn on Hum under System Settings > Privacy & Security > Microphone."
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone" 2>/dev/null || true
fi

step "Try it"
if [ "$INTERACTIVE" = 1 ] && wait_log "welcome tour started" 5; then
  # A new install: Gaz, the bird, runs the first try in a small window of his own.
  note "A short tour has opened: ${B}Gaz${N}, the bird, walks you through a first dictation."
  note "Run ${B}hum tour${N} to see it again."
elif [ "$INTERACTIVE" = 1 ] && new_log | grep -q " ready: "; then
  note "Press ${B}$hk${N}, say a sentence, then press ${B}$hk${N} again."
  note "The menu bar dot turns red while it listens. The text is typed here, at the prompt below."
  dim "(press Enter to skip)"
  printf '      %s›%s ' "$C" "$N"
  if wait_log "transcribed \|no speech" 180; then
    sleep 0.5
    if new_log | grep -q "no speech"; then
      printf '\n'; warn "It heard no speech. Check the input in the menu bar dot's menu, or run: hum doctor"
    else
      printf '\n'
      [ -n "$TYPED" ] && note "Heard: ${B}$TYPED${N}"
      ok "It works."
    fi
  else
    [ -n "$TYPED" ] || printf '\n'
    dim "Skipped."
  fi
else
  dim "Once permissions are allowed: press $hk, talk, press it again."
fi

# ---------- done ----------

printf '\n%sdictate is installed.%s\n\n' "$G$B" "$N"
cat <<EOF
  ${B}Hum${N}      $hk to start and stop, or hold it while you talk. Escape cancels.
               Hold Shift as you stop to copy instead of typing; Option to also press Return.
  ${B}Menu bar${N}     the dot: microphone, recent recordings, style, quit.
  ${B}Settings${N}     ${CONFIG/#$HOME/~}  ${D}(changes apply as you save)${N}
  ${B}Commands${N}     hum doctor           check that everything works
               hum setup            change model or hotkey
               hum update           get the newest release
               hum transcribe FILE  transcribe an audio file
               hum help             everything else
  ${B}Uninstall${N}    hum uninstall
EOF
if [ "$add_path" = 1 ]; then
  printf '\n  %sThe hum command works in new terminal windows.%s\n' "$D" "$N"
fi
printf '\n'
