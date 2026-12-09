#!/usr/bin/env bash
set -euo pipefail
# Local synthetic browser only: no real tokens, provider calls, or user data.
dir="$(mktemp -d)"
server=""
generated="tests/.native-inquiry-public-browser-generated.html"
trap 'if [ -n "$server" ]; then kill "$server" 2>/dev/null || true; fi; rm -f "$generated"; rm -rf "$dir"' EXIT
node --input-type=module <<'NODE'
import {readFileSync,writeFileSync} from "node:fs";
const {original}=JSON.parse(readFileSync("tests/native-inquiry-formspree-baseline.json","utf8"));
const files=[original.html,original.config,original.mount,readFileSync("admin/index.html","utf8")];
const source=readFileSync("tests/native-inquiry-public-browser.html","utf8");
if(source.split("/*FIXTURE_SOURCE*/null").length!==2)throw Error("Fixture marker mismatch");
writeFileSync("tests/.native-inquiry-public-browser-generated.html",source.replace("/*FIXTURE_SOURCE*/null",()=>JSON.stringify(files).replaceAll("<","\\u003c")));
NODE
python3 -m http.server 18763 --bind 127.0.0.1 >"$dir/http.log" 2>&1 &
server=$!
for i in $(seq 1 30); do if curl --silent --fail http://127.0.0.1:18763/tests/.native-inquiry-public-browser-generated.html >/dev/null; then break; fi; sleep 0.2; done
browser="$(command -v google-chrome || command -v chromium || command -v chromium-browser)"
"$browser" --headless --no-sandbox --disable-gpu --disable-dev-shm-usage --disable-background-networking --disable-component-update --disable-sync --no-first-run --no-default-browser-check --user-data-dir="$dir/profile" --enable-logging=stderr --virtual-time-budget=20000 --dump-dom http://127.0.0.1:18763/tests/.native-inquiry-public-browser-generated.html >"$dir/dom" 2>"$dir/browser.log"
grep -oE '<p id="result">[^<]*</p>' "$dir/dom"
if ! grep -Fq '<p id="result">PASS_PUBLIC_DESKTOP_MOBILE</p>' "$dir/dom"; then tail -40 "$dir/browser.log"; exit 1; fi
