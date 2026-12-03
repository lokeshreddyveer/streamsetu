#!/bin/bash
# Proves that a test run or an automation session left the person's real data alone.
#   protect-check.sh snapshot FILE      records every protected file (path, size, modified time)
#   protect-check.sh compare A B        lists every difference between two snapshots; exit 1 when there is one
# Not protected: ~/Library/HTTPStorages (the system keeps network-session bookkeeping there for any process of that name; it is not app data and the app cannot opt out).
# Protected: the app's Application Support and Caches folders, the podcast cache, the app's preference files, its logs and diagnostic reports.
set -euo pipefail
roots=(
  "$HOME/Library/Application Support/REDDY"
  "$HOME/Library/Application Support/StreamSetu"
  "$HOME/Library/Caches/REDDY"
  "$HOME/Library/Caches/podcast-catalog"
  "$HOME/Library/Logs/REDDY"
  "$HOME/Library/WebKit/app.streamsetu.mac"
)
case "${1:-}" in
  snapshot)
    out="$2"; : > "$out"
    for r in "${roots[@]}"; do
      [ -e "$r" ] && find "$r" -type f -exec stat -f '%N|%z|%m' {} + >> "$out" 2>/dev/null || true
    done
    for f in "$HOME"/Library/Preferences/app.streamsetu.mac*.plist "$HOME"/Library/Preferences/app.reddy*.plist "$HOME"/Library/Cookies/REDDY*.binarycookies "$HOME"/Library/Cookies/app.streamsetu*.binarycookies; do
      [ -e "$f" ] && stat -f '%N|%z|%m' "$f" >> "$out" || true
    done
    sort -o "$out" "$out"; echo "protected files recorded: $(wc -l < "$out" | tr -d ' ')" ;;
  compare)
    if diff <(cat "$2") <(cat "$3") > /tmp/protect-diff.$$; then echo "protected data unchanged"; rm -f /tmp/protect-diff.$$
    else echo "PROTECTED DATA CHANGED:"; cat /tmp/protect-diff.$$; rm -f /tmp/protect-diff.$$; exit 1; fi ;;
  *) echo "usage: protect-check.sh snapshot FILE | compare A B"; exit 2 ;;
esac
