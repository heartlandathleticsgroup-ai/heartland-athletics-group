#!/usr/bin/env bash
set -euo pipefail
# Read-only public HTTP preflight. No credentials, challenge solving, or real submissions.
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
base="https://heartlandathleticsgroup.com"
mode="${1:-preflight}"
node --input-type=module <<'NODE' >"$dir/baseline"
import {readFileSync} from "node:fs";
const b=JSON.parse(readFileSync("tests/native-inquiry-formspree-baseline.json","utf8"));
process.stdout.write(b.original.html);
NODE
expected="contact/index.html"
if [[ "$mode" == preflight ]]; then expected="$dir/baseline"; fi
verify(){
 curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --max-time 15 "$base/$1" -o "$dir/http"
 cmp -s "$dir/http" "$2"
}
# GitHub Pages publication/cache propagation is asynchronous; bounded read-only checks.
ok=false
for attempt in 1 2 3 4 5 6; do
 if verify 'contact/' "$expected" &&
    verify 'admin/record-operations.mjs?v=2' admin/record-operations.mjs &&
    verify 'admin/native-inquiry-lookup.mjs?v=6e-release1' admin/native-inquiry-lookup.mjs; then ok=true;break;fi
 sleep 10
done
[[ "$ok" == true ]] || { echo "FAIL: current public contact or admin assets do not match expected release"; exit 1; }
echo "PASS: actual published contact and admin module bytes"
if [[ "$mode" == postflight ]]; then
 verify 'privacy/' privacy/index.html
 verify 'release/inquiries/site-mount.mjs?v=6e-public1' release/inquiries/site-mount.mjs
 verify 'release/inquiries/site-config.mjs?v=6e-public1' release/inquiries/site-config.mjs
 verify 'release/inquiries/browser-transport-candidate.mjs?v=6e2' release/inquiries/browser-transport-candidate.mjs
 echo "PASS: actual published privacy and native module assets"
fi
