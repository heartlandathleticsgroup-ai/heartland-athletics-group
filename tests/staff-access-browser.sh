#!/usr/bin/env bash
set -euo pipefail
dir="$(mktemp -d)";server=""
trap 'if [ -n "$server" ];then kill "$server" 2>/dev/null || true;fi;rm -rf "$dir"' EXIT
python3 -m http.server 18765 --bind 127.0.0.1 >"$dir/http.log" 2>&1 & server=$!
for i in $(seq 1 30);do if curl --noproxy "*" --silent --fail http://127.0.0.1:18765/tests/staff-access-browser.html >/dev/null;then break;fi;sleep .2;done
curl --noproxy "*" --silent --show-error --fail http://127.0.0.1:18765/tests/staff-access-browser.html >/dev/null
browser="$(command -v google-chrome || command -v chromium || command -v chromium-browser)"
node tests/staff-access-browser-runner.mjs "$browser" "$dir/profile" http://127.0.0.1:18765/tests/staff-access-browser.html
