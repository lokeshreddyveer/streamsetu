#!/bin/bash
# Shared helpers for driving the Debug app (STREAMSETU_TESTING) from a script. Everything waits for a CONDITION and advances the moment it holds; a timeout is only a ceiling.
#   boot [W H]           launch, wait for the window and the driver, optionally size the window (waits until it is that size)
#   cmd "<driver cmd>"   hand the driver a command and wait for its acknowledgement (state file `seq` goes up)
#   wait_idle [timeout]  wait until the app has nothing in flight (network, availability checks) for a moment
#   settle [timeout]     wait until the window stops changing (two equal captures in a row)
#   snap NAME            settle, then capture (one image per meaningful state)
#   wait_state KEY VAL   wait until the driver's state file says KEY is VAL (navigation is deterministic, no guessing)
UI_STATE=/tmp/streamsetu-explore-state.json
UI_CMD=/tmp/streamsetu-explore-cmd.txt
UI_OUT=${UI_OUT:-/tmp/ui-out}
UI_STATS=${UI_STATS:-/tmp/ui-stats.txt}
mkdir -p "$UI_OUT"

now_ms() { perl -MTime::HiRes=time -e 'printf "%d", time*1000'; }
stat_add() { echo "$1" >> "$UI_STATS"; }

# polls every 100 ms and returns as soon as the command succeeds; returns 1 at the ceiling
wait_until() { local limit=$1; shift; local end=$(( $(now_ms) + limit * 1000 )); until "$@"; do [ "$(now_ms)" -gt "$end" ] && return 1; sleep 0.1; done; }

state_seq() { grep -o '"seq":[0-9]*' "$UI_STATE" 2>/dev/null | cut -d: -f2; }
seq_changed() { [ "$(state_seq)" != "$1" ]; }
state_is() { grep -q "\"$1\":\"$2\"" "$UI_STATE" 2>/dev/null || grep -q "\"$1\":$2[,}]" "$UI_STATE" 2>/dev/null; }
wait_state() { wait_until "${3:-10}" state_is "$1" "$2"; }

cmd() {
  local before; before=$(state_seq); local t0; t0=$(now_ms)
  printf "%s\n" "$1" > "$UI_CMD"
  wait_until 5 seq_changed "$before" || echo "WARN no ack: $1"
  stat_add "cmd $(( $(now_ms) - t0 ))ms $1"
}

win_size() { osascript -e 'tell application "System Events" to tell process "REDDY" to get size of window 1' 2>/dev/null | tr -d ' '; }
win_count() { [ "$(osascript -e 'tell application "System Events" to tell process "REDDY" to get count of windows' 2>/dev/null)" -ge 1 ] 2>/dev/null; }
set_size() { # waits until the window has the size (or the largest the screen allows: two equal reads in a row)
  osascript -e "tell application \"System Events\" to tell process \"REDDY\" to set size of window 1 to {$1, $2}" >/dev/null 2>&1
  local last=""; wait_until 8 bash -c "s=\$(osascript -e 'tell application \"System Events\" to tell process \"REDDY\" to get size of window 1' | tr -d ' '); [ \"\$s\" = '$1,$2' ]" || true
}

# loading is finished when nothing has been in flight (network, availability checks) for a moment: the app says so in its state file, so no guessed delay and no skeleton screenshot
state_num() { grep -o "\"$1\":[0-9]*" "$UI_STATE" 2>/dev/null | cut -d: -f2; }
is_idle() { [ "$(state_num inflight)" = "0" ] && [ $(( $(now_ms) - $(state_num idleSince) )) -ge "${QUIET_MS:-350}" ]; }
wait_idle() { wait_until "${1:-25}" is_idle; }

win_rect() { osascript -e 'tell application "System Events" to tell process "REDDY" to get {position, size} of window 1' 2>/dev/null | tr -d ' '; }
# Captures the app window only. With no window it captures nothing (it never falls back to a screen region, which could hold someone else's windows).
# Captures the Debug app's own window by its window id (never a screen region, so another window lying over it cannot appear). With no such window it captures nothing and fails.
# The process name is REDDY (the Debug build); the installed app is "StreamSetu" and is never matched. CAPTURE_OWNER and SCREENCAPTURE exist so a test can substitute both.
win_id() { osascript -l JavaScript "$(dirname "${BASH_SOURCE[0]}")/win-id.js" "${CAPTURE_OWNER:-REDDY}" "${CAPTURE_TITLE:-}" 2>/dev/null; }
grab() { local id; id=$(win_id); [ -n "$id" ] || return 1; ${SCREENCAPTURE:-screencapture} -x -o -l "$id" "$1"; }
settle() { # two identical captures in a row, at most $1 seconds (animated content may never settle: then the ceiling ends it)
  local limit=${1:-6} prev="" cur end; end=$(( $(now_ms) + limit * 1000 ))
  while [ "$(now_ms)" -lt "$end" ]; do
    grab /tmp/ui-settle.png; cur=$(md5 -q /tmp/ui-settle.png)
    [ "$cur" = "$prev" ] && return 0
    prev=$cur; sleep 0.12
  done; return 1
}
snap() { wait_idle 12 || echo "WARN still loading at ceiling: $1"; settle 3; local W H; IFS=, read W H <<< "$(win_size)"; grab "$UI_OUT/$1.png"; echo "$1 window=${W}x${H}" >> "$UI_OUT/sizes.txt"; stat_add "snap $1"; }

boot() {
  local t0; t0=$(now_ms)
  pkill -x REDDY; wait_until 10 bash -c '! pgrep -x REDDY >/dev/null'; rm -f "$UI_STATE" "$UI_CMD"
  ( cd ~/Documents/iptv/macos && env STREAMSETU_TESTING=1 ${UI_ENV:-} .build/debug/REDDY >/dev/null 2>&1 & )
  wait_until 40 win_count || { echo "WARN no window"; return 1; }
  osascript -e 'tell application "System Events" to tell process "REDDY" to set frontmost to true'
  osascript -e 'tell application "System Events" to tell process "REDDY" to click menu item "Music" of menu 1 of menu bar item "Navigate" of menu bar 1' >/dev/null
  # the first launch may show the consent sheet over Music: if the driver is not up shortly, answer it once and wait again
  wait_until 12 test -f "$UI_STATE" || { /tmp/consent.sh >/dev/null; wait_until 20 test -f "$UI_STATE"; } || echo "WARN driver not up"
  [ -n "$1" ] && set_size "$1" "$2"
  stat_add "boot $(( $(now_ms) - t0 ))ms"
}

# Pages with no network dependency (Library, local lists) are ready when their first frame is stable: the app-wide network counter that `wait_idle` reads is also busy with
# Music's own background content, so it can stay above zero on a page that has long since finished. `snap_local` waits for a stable frame only.
snap_local() { settle 4; local W H; IFS=, read W H <<< "$(win_size)"; grab "$UI_OUT/$1.png"; echo "$1 window=${W}x${H}" >> "$UI_OUT/sizes.txt"; stat_add "snap_local $1"; }

# `timed NAME "driver command"`: milliseconds from the command to the first stable frame that differs from the frame before it (a UI measurement, resolution about one
# capture, ~100 ms). Not a data-processing benchmark: it includes layout, drawing and any network the page waits on.
timed() {
  local name=$1 line=$2 before prev="" cur t0 end; grab /tmp/ui-timed.png || { echo "TIMED $name: no window"; return 1; }
  before=$(md5 -q /tmp/ui-timed.png); t0=$(now_ms); printf "%s\n" "$line" > "$UI_CMD"; end=$(( t0 + ${TIMED_CEILING:-15} * 1000 ))
  while [ "$(now_ms)" -lt "$end" ]; do
    grab /tmp/ui-timed.png || break; cur=$(md5 -q /tmp/ui-timed.png)
    if [ "$cur" = "$prev" ] && [ "$cur" != "$before" ]; then echo "TIMED $name: $(( $(now_ms) - t0 )) ms to a stable frame"; return 0; fi
    prev=$cur
  done
  echo "TIMED $name: no stable changed frame within ${TIMED_CEILING:-15} s"; return 1
}
