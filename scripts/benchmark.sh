#!/bin/sh
# Repeatable speed and quality check without a microphone.
#
#   scripts/benchmark.sh                 compare against saved baselines
#   scripts/benchmark.sh --baseline      save this build's output as the baselines
#   scripts/benchmark.sh --daemon-log    also summarize the daemon's timing lines
#
# Synthesizes fixed speech with `say` (a short note, a list, and a long
# passage that crosses chunk cuts and seam probes), then runs each through
# `dictate transcribe` (whole file) and `dictate transcribe --live` (played
# in at real time, cut and decoded as a recording is). Text must match the
# baseline byte for byte; the times are wall clock per run.
#
# Limits: `say` speech is clean and has no room noise or pauses between
# words, so it does not exercise the speech gate the way a real mic does,
# and --live plays in at real time, so its wall time is the audio's length
# plus the wait after the end. Paste, Return and hotkey timings exist only
# in the daemon's log ("stop key to ..." lines, numbers only), which
# --daemon-log summarizes. Nothing here reads or prints transcripts of your
# own recordings.
#
# DICTATE_BIN picks the binary (default .build/release/dictate);
# DICTATE_BENCH_DIR the work folder (default .build/bench, git-ignored).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${DICTATE_BIN:-$ROOT/.build/release/dictate}"
DIR="${DICTATE_BENCH_DIR:-$ROOT/.build/bench}"
SAVE=0
DAEMON=0
for arg in "$@"; do
  case "$arg" in
    --baseline) SAVE=1 ;;
    --daemon-log) DAEMON=1 ;;
    *) echo "usage: $0 [--baseline] [--daemon-log]" >&2; exit 2 ;;
  esac
done
[ -x "$BIN" ] || { echo "missing $BIN; run: swift build -c release" >&2; exit 1; }
mkdir -p "$DIR/out" "$DIR/baseline"

speak() {
  [ -f "$DIR/$1.aiff" ] || say -o "$DIR/$1.aiff" "$2"
}
speak short "This is a test of the quick brown fox. New paragraph. The total is five megabytes."
speak list "Three things colon first the plan semicolon second the budget. New paragraph. Number one, always keep a backup. Number two, try the same example twice. Number three, compare the results before changing the settings."
speak long "This morning, I went to the library and picked up three books on computer science. The first one was about how to build a reliable program. The second explained why it is important to measure performance before making changes. The third book had a bright green cover and several diagrams. After lunch, I sat down at my desk, opened my notebook, and wrote a list of the things I wanted to remember. Later that evening I called my sister, and we talked about her new job at the hospital, the long commute, and the small apartment she found near the river. She said the rent is twelve hundred dollars a month, which seemed fair to both of us. We also talked about the trip we are planning for the spring, the cabin by the lake, and whether the old car would make it up the mountain road. Before bed I read two chapters of the green book, made a note to return it on Friday, and set an alarm for six thirty so I could get to the gym before work. The next morning the alarm went off, I made coffee, and I spent twenty minutes reviewing the notes from the day before. Then I walked to the station, caught the early train, and arrived at the office just as the doors opened."

now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time'; }
fail=0
printf '%-6s %-8s %8s %7s  %s\n' sample mode wall_s audio_s result
for name in short list long; do
  audio="$DIR/$name.aiff"
  secs=$(afinfo "$audio" | awk '/estimated duration/ {printf "%.1f", $3}')
  for mode in offline live; do
    out="$DIR/out/$name.$mode.txt"
    flag=""
    [ "$mode" = live ] && flag="--live"
    t0=$(now)
    # shellcheck disable=SC2086
    "$BIN" transcribe $flag "$audio" >"$out" 2>"$DIR/out/$name.$mode.log"
    t1=$(now)
    wall=$(echo "$t1 - $t0" | bc)
    base="$DIR/baseline/$name.txt"
    if [ "$SAVE" = 1 ] && [ "$mode" = offline ]; then cp "$out" "$base"; fi
    if [ ! -f "$base" ]; then
      result="no baseline (run with --baseline)"
    elif cmp -s "$out" "$base"; then
      result="same"
    else
      result="DIFFERENT"
      fail=1
    fi
    printf '%-6s %-8s %8.2f %7s  %s\n' "$name" "$mode" "$wall" "$secs" "$result"
  done
  # Offline and live must agree with each other too.
  if ! cmp -s "$DIR/out/$name.offline.txt" "$DIR/out/$name.live.txt"; then
    echo "$name: offline and live differ" >&2
    fail=1
  fi
done
echo "decode times (from each run's log):"
grep -h "transcribed .* in [0-9]* ms" "$DIR"/out/*.log | sed 's/^[^ ]* /  /' || true

if [ "$DAEMON" = 1 ]; then
  LOG="${XDG_STATE_HOME:-$HOME/.local/state}/dictate/dictate.log"
  echo "daemon: stop key to paste key, ms (last 50 dictations)"
  grep -o 'stop key to paste, ms: .*' "$LOG" | tail -50 | grep -o 'paste +[0-9]*' | grep -o '[0-9]*' | sort -n \
    | awk '{a[NR]=$1} END {if (NR) printf "  n %d  median %d  p90 %d  max %d\n", NR, a[int((NR+1)/2)], a[int(NR*0.9+0.5)], a[NR]; else print "  none yet"}'
  echo "daemon: paste to Return, ms"
  grep -o 'stop key to paste, ms: .*' "$LOG" | tail -50 | grep 'return +' \
    | sed -E 's/.*paste \+([0-9]+).*return \+([0-9]+).*/\2 \1/' | awk '{print $1 - $2}' | sort -n \
    | awk '{a[NR]=$1} END {if (NR) printf "  n %d  min %d  median %d\n", NR, a[1], a[int((NR+1)/2)]; else print "  none yet"}'
  echo "daemon: cold starts in the last 50: $(grep -o 'stop key to .*' "$LOG" | tail -50 | grep -c 'model cold' || true)"
fi
exit "$fail"
