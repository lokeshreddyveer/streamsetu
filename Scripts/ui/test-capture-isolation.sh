#!/bin/bash
# Regression test for the screenshot helper (ui-lib.sh `grab`): it must capture one window of the intended process by window id, and nothing else.
# Uses a blank synthetic window from a throwaway process and a fake `screencapture` that only records its arguments. Captures no real screen content.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; TMP=$(mktemp -d /tmp/capture-iso.XXXXXX); FAILS=0
ok() { echo "PASS $1"; }; bad() { echo "FAIL $1"; FAILS=$((FAILS+1)); }
cat > "$TMP/fakecap" <<'F'
#!/bin/bash
echo "$@" >> "$FAKE_LOG"
for a in "$@"; do last="$a"; done; : > "$last"
F
chmod +x "$TMP/fakecap"; export FAKE_LOG="$TMP/calls.log" SCREENCAPTURE="$TMP/fakecap"
source "$HERE/ui-lib.sh" 2>/dev/null

# 1. static: every screencapture call in the scripts selects a window with -l; none takes a region (-R), a display (-m, -D) or captures the whole screen
bad_calls=$(grep -rn "screencapture" "$HERE" "$HERE/../../macos/Scripts" 2>/dev/null | grep -v "^.*:.*#" | grep -v "test-capture-isolation.sh" | grep -v -e '-l "\$id"' || true)
[ -z "$bad_calls" ] && ok "every screencapture call selects a window with -l" || { bad "a screencapture call does not select a window: $bad_calls"; }
grep -E "screencapture.* -(R|m|D|C|i|S) " "$HERE/ui-lib.sh" | grep -v test- >/dev/null && bad "a region or display flag is used" || ok "no region or display capture flags"

# 2. the default target is the isolated Debug process, never the installed app
[ "$(grep -o 'CAPTURE_OWNER:-[A-Za-z]*' "$HERE/ui-lib.sh" | head -1)" = "CAPTURE_OWNER:-REDDY" ] && ok "default target is the Debug process REDDY" || bad "default target changed"
[ "${CAPTURE_OWNER:-REDDY}" != "StreamSetu" ] && ok "the installed app (StreamSetu) is not the target" || bad "target is the installed app"

# 3. no window of the target: nothing is captured and the helper fails
: > "$FAKE_LOG"; CAPTURE_OWNER=NoSuchProcess_$$ grab "$TMP/none.png" && bad "grab succeeded with no window" || ok "no window: grab fails"
[ ! -s "$FAKE_LOG" ] && [ ! -e "$TMP/none.png" ] && ok "no window: screencapture never called, no file" || bad "capture ran with no window"

# 4. a window exists but belongs to another process: still nothing (the default target REDDY is not running here)
swiftc -o "$TMP/capfx" "$HERE/fixtures/CaptureFixture.swift" 2>/dev/null || { bad "could not build the fixture window"; echo "FAILURES: $FAILS"; exit 1; }
"$TMP/capfx" & FX=$!
for i in $(seq 1 40); do [ -n "$(CAPTURE_OWNER=capfx win_id)" ] && break; sleep 0.25; done
if pgrep -x REDDY >/dev/null; then echo "NOTE the Debug app is running; skipping the other-process check"; else
  : > "$FAKE_LOG"; grab "$TMP/other.png" && bad "captured a window of another process" || ok "another process's window is not captured"
  [ ! -s "$FAKE_LOG" ] && ok "other process: screencapture never called" || bad "capture ran for another process"
fi

# 5. the intended window: captured by its own window id, with no region and no display flags
ID=$(CAPTURE_OWNER=capfx win_id); [ -n "$ID" ] && ok "fixture window found" || bad "fixture window not found"
: > "$FAKE_LOG"; CAPTURE_OWNER=capfx grab "$TMP/fx.png" && ok "intended window: grab succeeds" || bad "grab failed for the intended window"
[ "$(cat "$FAKE_LOG")" = "-x -o -l $ID $TMP/fx.png" ] && ok "capture call is exactly: window id $ID, no region, no display" || bad "unexpected capture call: $(cat "$FAKE_LOG")"
kill $FX 2>/dev/null; rm -rf "$TMP"
[ "$FAILS" = 0 ] && { echo "ALL PASS"; exit 0; } || { echo "FAILURES: $FAILS"; exit 1; }
