#!/bin/bash
# Measures a built app and fails when it has grown past the budget or when the program shipped with its symbols again.
# Usage: Scripts/check-app-size.sh [path/to/StreamSetu.app]
# Budgets (KB) depend on the architectures in the program and can be raised on purpose through the environment: APP_BUDGET_KB, EXE_BUDGET_KB, FRAMEWORKS_BUDGET_KB.
# SYMBOLS=<folder>   also requires a .dSYM in that folder whose UUID matches the program (the symbols that make a crash report readable).
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-dist/StreamSetu.app}"
EXE="$APP/Contents/MacOS/StreamSetu"
[ -x "$EXE" ] || { echo "✘ $EXE not found"; exit 2; }
kb() { du -sk "$1" | awk '{print $1}'; }
APP_KB=$(kb "$APP"); EXE_KB=$(( $(stat -f %z "$EXE") / 1024 )); FW_KB=$(kb "$APP/Contents/Frameworks"); RES_KB=$(kb "$APP/Contents/Resources")
LOCALS=$(otool -l "$EXE" | awk '/cmd LC_DYSYMTAB/{f=1} f&&/nlocalsym/{print $2; exit}')
ARCHS="$(lipo -archs "$EXE" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
case "$ARCHS" in
  arm64)         DEF_APP=176000; DEF_EXE=68000;  DEF_FW=56000 ;;      # measured: 160,212 / 60,030 / 50,516 KB (2.20.2), about 10% headroom
  x86_64)        DEF_APP=152000; DEF_EXE=72000;  DEF_FW=67500 ;;      # measured: 137,568 / 65,069 / 61,332 KB (2.20.2), about 10% headroom
  "arm64 x86_64") DEF_APP=340000; DEF_EXE=130000; DEF_FW=108000 ;;    # estimate: both halves of every library and of the program
  *) echo "✘ unexpected architectures: $ARCHS"; exit 2 ;;
esac
APP_BUDGET_KB="${APP_BUDGET_KB:-$DEF_APP}"; EXE_BUDGET_KB="${EXE_BUDGET_KB:-$DEF_EXE}"; FW_BUDGET_KB="${FRAMEWORKS_BUDGET_KB:-$DEF_FW}"
echo "architectures: $ARCHS"
printf "app %s KB (budget %s)\nprogram %s KB (budget %s)\nframeworks %s KB (budget %s)\nresources %s KB\nlocal symbols left in the program: %s\n" "$APP_KB" "$APP_BUDGET_KB" "$EXE_KB" "$EXE_BUDGET_KB" "$FW_KB" "$FW_BUDGET_KB" "$RES_KB" "$LOCALS"
echo "largest items:"; du -sk "$APP"/Contents/*/* 2>/dev/null | sort -rn | head -6 | awk '{printf "  %7d KB  %s\n", $1, $2}'
bad=0
[ "$LOCALS" -le 1000 ] || { echo "✘ the program still carries $LOCALS local symbols (it was not stripped)"; bad=1; }
[ "$APP_KB" -le "$APP_BUDGET_KB" ] || { echo "✘ app is over its size budget"; bad=1; }
[ "$EXE_KB" -le "$EXE_BUDGET_KB" ] || { echo "✘ program is over its size budget"; bad=1; }
[ "$FW_KB" -le "$FW_BUDGET_KB" ] || { echo "✘ frameworks are over their size budget"; bad=1; }
if [ -n "${SYMBOLS:-}" ]; then
  EXE_UUIDS="$(dwarfdump --uuid "$EXE" | awk '{print $2}' | sort | tr '\n' ' ')"
  FOUND=0
  for d in "$SYMBOLS"/*.dSYM; do
    [ -d "$d" ] || continue
    [ "$(dwarfdump --uuid "$d" | awk '{print $2}' | sort | tr '\n' ' ')" = "$EXE_UUIDS" ] && FOUND=1
  done
  [ "$FOUND" = 1 ] && echo "✔ matching .dSYM found in $SYMBOLS" || { echo "✘ no .dSYM in $SYMBOLS matches the program's UUID ($EXE_UUIDS)"; bad=1; }
fi
[ "$bad" = 0 ] && echo "✔ within budget"
exit $bad
