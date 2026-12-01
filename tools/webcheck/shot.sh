#!/bin/bash
# Screenshot the web app with headless Chrome through the webcheck helper (which signs in for you).
#   tools/webcheck/shot.sh OUT.png WIDTH,HEIGHT 'SETTINGS_JSON_URLENCODED' [USER] [PASS]
OUT="$1"; SIZE="$2"; SETTINGS="$3"; USER_="${4:-demo}"; PASS_="${5:-demopassword}"
CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
P=$(mktemp -d)
"$CH" --headless=new --disable-gpu --use-mock-keychain --no-first-run --no-default-browser-check --password-store=basic \
  --hide-scrollbars --user-data-dir="$P" --window-size="$SIZE" --virtual-time-budget=6000 \
  --screenshot="$OUT" "http://127.0.0.1:5299/__login?u=$USER_&p=$PASS_&settings=$SETTINGS" >/dev/null 2>&1 &
PID=$!
for i in $(seq 1 40); do kill -0 $PID 2>/dev/null || break; sleep 1; done
kill $PID 2>/dev/null
rm -rf "$P"
ls -la "$OUT"
