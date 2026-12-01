#!/usr/bin/env bash
set -euo pipefail
pkg="$(bash release/gmail/package-sms-disabled.sh)"
trap 'rm -rf "$pkg"' EXIT
test "$(find "$pkg/supabase/functions" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 2
test "$(find "$pkg" -type f | wc -l)" -eq 6
test "$(grep -c '^verify_jwt = true$' "$pkg/supabase/config.toml")" -eq 2
for name in hag-twilio-inbound hag-twilio-status; do
 dir="$pkg/supabase/functions/$name"
 node --input-type=module - "$dir/locked.mjs" <<'JS'
import assert from "node:assert/strict";
import {pathToFileURL} from "node:url";
const {handler,SMS_DEPLOYMENT_UNLOCKED}=await import(pathToFileURL(process.argv[2]));
assert.equal(SMS_DEPLOYMENT_UNLOCKED,false);
const r=new Request("https://example.test/locked",{method:"POST",body:"must not read"});
assert.equal(handler(r).status,503);
assert.equal(r.bodyUsed,false);
assert.equal(handler({get body(){throw Error("body read");}}).status,503);
JS
 grep -Fxq 'Deno.serve(handler);' "$dir/index.ts"
done
echo 'PASS: two isolated inert SMS endpoint packages, JWT enabled, no database or network dependency'
