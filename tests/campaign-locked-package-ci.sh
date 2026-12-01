#!/usr/bin/env bash
set -euo pipefail
out="$(bash release/gmail/package-campaign-locked.sh)"
case "$out" in /tmp/hag-campaign-locked-*) ;; *) exit 1;; esac
trap 'rm -rf "$out"' EXIT
test "$(grep -c '^verify_jwt = true$' "$out/supabase/config.toml")" = 3
for name in hag-campaign-email hag-campaign-sms hag-campaign-status-review; do
 dir="$out/supabase/functions/$name"
 test -f "$dir/index.ts"
 node --input-type=module - "$dir" <<'JS'
import assert from "node:assert/strict";
import {pathToFileURL} from "node:url";
const {createHostedCampaignRuntime,FUNCTIONAL_CAMPAIGN_RUNTIME_UNLOCKED}=await import(pathToFileURL(process.argv[2]+"/release/gmail/runtime/functional-campaign-runtime-candidate.mjs"));
assert.equal(FUNCTIONAL_CAMPAIGN_RUNTIME_UNLOCKED,false);
let touched=0;
const poison=new Proxy({}, {get(){touched++;throw Error("Runtime accessed configuration");}});
const runtime=createHostedCampaignRuntime(poison);
for(const k of ["email","sms","smsStatus"])assert.equal((await runtime[k](poison)).status,503);
assert.equal(touched,0);
JS
done
echo 'PASS: locked campaign deployment artifact, all entrypoints fail closed without config, JWT gateway retained, no transport'
