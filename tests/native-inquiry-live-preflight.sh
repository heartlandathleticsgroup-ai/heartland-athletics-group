#!/usr/bin/env bash
set -euo pipefail
# Read-only public HTTP checks. Never submit a form, solve a challenge, or send a message.
source "$(dirname "${BASH_SOURCE[0]}")/public-exact-readback.sh"
mode="${1:-preflight}"
case "$mode" in preflight|postflight) ;; *) echo "FAIL: invalid publication phase" >&2; exit 1;; esac
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
if [[ "$mode" == preflight ]]; then
  node --input-type=module - "$dir" <<'NODE'
import {readFileSync,writeFileSync} from "node:fs";
import {join} from "node:path";
const b=JSON.parse(readFileSync("tests/native-inquiry-formspree-baseline.json","utf8"));
if(typeof b.original.html!=="string"||typeof b.privacy!=="string")throw Error("Missing exact rollback bytes");
writeFileSync(join(process.argv[2],"contact"),b.original.html);
writeFileSync(join(process.argv[2],"privacy"),b.privacy);
NODE
  contact="$dir/contact"; privacy="$dir/privacy"
else
  contact="contact/index.html"; privacy="privacy/index.html"
fi
assets=(
  'contact/' "$contact"
  'admin/record-operations.mjs?v=2' 'admin/record-operations.mjs'
  'admin/native-inquiry-lookup.mjs?v=6e-release1' 'admin/native-inquiry-lookup.mjs'
  'subscribe/sms/' 'subscribe/sms/index.html'
  'subscribe/' 'subscribe/index.html'
  'privacy/' "$privacy"
  'sms-terms/' 'sms-terms/index.html'
  'subscribe/email/' 'subscribe/email/index.html'
  'assets/assets/hag-logo.png' 'assets/assets/hag-logo.png'
)
if [[ "$mode" == postflight ]]; then
  assets+=(
    'release/inquiries/site-mount.mjs?v=6e-public2' 'release/inquiries/site-mount.mjs'
    'release/inquiries/site-config.mjs?v=6e-public2' 'release/inquiries/site-config.mjs'
    'release/inquiries/site-candidate.css?v=6e-public2' 'release/inquiries/site-candidate.css'
    'release/inquiries/browser-transport-candidate.mjs?v=6e2' 'release/inquiries/browser-transport-candidate.mjs'
  )
fi
verify_public_assets "${assets[@]}"
echo "PASS: $mode contact, admin, SMS, privacy and required frontend source verification"
