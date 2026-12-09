#!/usr/bin/env bash
set -euo pipefail
# Local synthetic browser only: no real tokens, provider calls, or user data.
dir="$(mktemp -d)"
server=""
trap 'if [ -n "$server" ]; then kill "$server" 2>/dev/null || true; fi; rm -rf "$dir"' EXIT
python3 -m http.server 18763 --bind 127.0.0.1 >"$dir/http.log" 2>&1 &
server=$!
for i in $(seq 1 30); do if curl --silent --fail http://127.0.0.1:18763/tests/native-inquiry-public-browser.html >/dev/null; then break; fi; sleep 0.2; done
browser="$(command -v google-chrome || command -v chromium || command -v chromium-browser)"
"$browser" --headless --no-sandbox --disable-gpu --disable-dev-shm-usage --disable-background-networking --disable-component-update --disable-sync --no-first-run --no-default-browser-check --user-data-dir="$dir/profile" --virtual-time-budget=12000 --dump-dom http://127.0.0.1:18763/tests/native-inquiry-public-browser.html >"$dir/dom" 2>"$dir/browser.log"
grep -oE '<p id="result">[^<]*</p>' "$dir/dom"
grep -Fq '<p id="result">PASS_PUBLIC_DESKTOP_MOBILE</p>' "$dir/dom"
