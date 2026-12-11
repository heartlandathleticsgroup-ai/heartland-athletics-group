#!/usr/bin/env bash
set -euo pipefail
# Copy exact current admin markup; remove production scripts and replace CSP.
# No real Auth, credentials or network calls from this fixture.
dir="$(mktemp -d)"
server=""
fixture="tests/gm-admin-publication-fixture.html"
trap 'if [ -n "$server" ]; then kill "$server" 2>/dev/null || true; fi; rm -f "$fixture"; rm -rf "$dir"' EXIT
python3 - <<'PY'
from pathlib import Path
import re
s=Path('admin/index.html').read_text()
s=re.sub(r'<script\b[^>]*>[\s\S]*?</script>','',s)
s=re.sub(r'<meta http-equiv="Content-Security-Policy"[^>]*>', '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'self\'; style-src \'self\'; img-src \'self\' data:; frame-src \'self\'; connect-src \'none\'; form-action \'none\'">',s)
s=s.replace('href="./','href="/admin/')
s=s.replace('</body>','<p id="result">PENDING</p><script type="module" src="/tests/gm-admin-publication-browser.mjs"></script></body>')
Path('tests/gm-admin-publication-fixture.html').write_text(s)
PY
python3 -m http.server 18764 --bind 127.0.0.1 >"$dir/http.log" 2>&1 &
server=$!
for i in $(seq 1 30); do if curl --silent --fail http://127.0.0.1:18764/"$fixture" >/dev/null; then break; fi; sleep 0.2; done
browser="$(command -v google-chrome || command -v chromium || command -v chromium-browser)"
"$browser" --headless --no-sandbox --disable-gpu --disable-dev-shm-usage --disable-background-networking --disable-component-update --disable-sync --no-first-run --no-default-browser-check --user-data-dir="$dir/profile" --virtual-time-budget=12000 --dump-dom http://127.0.0.1:18764/"$fixture" >"$dir/dom" 2>"$dir/browser.log"
grep -oE '<p id="result">[^<]*</p>' "$dir/dom"
grep -Fq '<p id="result">PASS_DESKTOP_MOBILE</p>' "$dir/dom"
echo 'PASS: exact admin markup in real Chromium, top navigation, private module load, closed release features, logout and stale response denial'
