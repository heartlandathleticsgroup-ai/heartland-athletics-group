#!/usr/bin/env bash
set -euo pipefail
python3 release/gmail/private-dispatch-replace.py --self-test
python3 release/gmail/private-scheduler-key-handoff.py --self-test
node tests/email-only-acceptance.test.mjs
node tests/email-only-release.test.mjs
python3 release/gmail/private-email-hosted-acceptance.py --self-test
# Only official pinned Deno binary + locked npm dependency may be fetched.
# All execution below is isolated: no Supabase or Google network access.
pkg="$(bash release/gmail/package.sh)"
scratch="$(mktemp -d /tmp/hag-deno-XXXXXX)"
trap 'rm -rf "$pkg" "$scratch"' EXIT
test -f "$pkg/public/preferences/consent.mjs"
grep -q 'GMAIL_RELEASE_ENABLED=false' "$pkg/public/admin/gmail-controls.mjs"
grep -q 'PREFERENCE_RELEASE_ENABLED=false' "$pkg/public/preferences/preferences.mjs"
curl --fail --silent --show-error --location --proto '=https' --max-time 90 \
 https://github.com/denoland/deno/releases/download/v2.9.8/deno-x86_64-unknown-linux-gnu.zip -o "$scratch/deno.zip"
echo "e890975bc2549807bbcc0b584ffafda72cc7c93349dd99c80483dd784f6c4609  $scratch/deno.zip" | sha256sum -c -
unzip -q "$scratch/deno.zip" -d "$scratch"
export DENO_DIR="$scratch/cache"
deno="$scratch/deno"
"$deno" --version
for fn in hag-gmail-control hag-gmail-worker hag-subscriptions; do
 dir="$pkg/supabase/functions/$fn"
 (cd "$dir"; "$deno" cache --frozen --config deno.json index.ts; "$deno" check --frozen --config deno.json index.ts)
done
# No --allow-net, --allow-run or project secrets in these tests.
"$deno" run --no-lock --no-prompt tests/gmail-release-runtime.test.mjs
dir="$pkg/supabase/functions/hag-gmail-control"
cat > "$dir/disabled-check.mjs" <<'JS'
import {handler,canonicalEdgeRequest,RELEASE_RUNTIME_UNLOCKED} from "./edge-entry.mjs";
if(RELEASE_RUNTIME_UNLOCKED!==false)throw Error("Source-level deployment lock missing");
if(canonicalEdgeRequest(new Request("http://edge-internal/hag-gmail-control/oauth/gmail/callback?state=test"),"control").url!=="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-control/oauth/gmail/callback?state=test")throw Error("Internal route mapping");
let rejected=false;try{canonicalEdgeRequest(new Request("http://edge-internal/other"),"control");}catch{rejected=true;}if(!rejected)throw Error("Unrelated route accepted");
for(const kind of ["control","worker","preferences"]){
 const name={control:"hag-gmail-control",worker:"hag-gmail-worker",preferences:"hag-subscriptions"}[kind];
 const r=await handler(kind)(new Request("http://edge-internal/"+name));
 if(r.status!==503||!(await r.json()).disabled)throw Error("Release is not locked");
}
console.log("PASS: packaged Deno entrypoints start in disabled mode with no network permissions");
JS
(cd "$dir"; env HAG_GMAIL_RUNTIME_STATE=disabled "$deno" run --cached-only --frozen --allow-env=HAG_GMAIL_RUNTIME_STATE disabled-check.mjs)
(cd "$dir"; env HAG_GMAIL_RUNTIME_STATE=approved-runtime HAG_GMAIL_OAUTH_ENABLED=true HAG_GMAIL_SEND_ENABLED=true HAG_PREFERENCES_ENABLED=true HAG_SPORT_PREFERENCES_ENABLED=true "$deno" run --cached-only --frozen --no-prompt disabled-check.mjs)
echo "PASS: source lock overrides every enabled environment flag, with no env or network permissions"
bash tests/gmail-release-tls-ci.sh "$deno"
"$deno" cache --frozen --config release/gmail/deno.json release/gmail/communications-entry.mjs
bash tests/communications-tls-ci.sh "$deno"
# Integrated review artifact is separate from existing deployable packages.
candidate="$(bash release/gmail/package-communications-candidate.sh)"
case "$candidate" in /tmp/hag-communications-candidate-*) ;; *) exit 1;; esac
trap 'rm -rf "$pkg" "$scratch" "$candidate"' EXIT
test "$(grep -Fxc 'verify_jwt = true' "$candidate/supabase/config.toml")" = 5
test "$(find "$candidate/supabase/functions" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" = 5
for spec in hag-campaign-email:email hag-campaign-sms:sms hag-sms-worker:ack hag-twilio-inbound:inbound hag-twilio-status:status; do
 fn="${spec%%:*}"; kind="${spec##*:}"; dir="$candidate/supabase/functions/$fn"
 cmp release/gmail/deno.lock "$dir/deno.lock"
 grep -Fx "Deno.serve(createHostedCommunicationsRuntime(\"$kind\").$kind);" "$dir/index.ts"
 (cd "$dir"; "$deno" check --cached-only --frozen --config deno.json index.ts)
 cat > "$dir/locked-check.mjs" <<'JS'
import assert from "node:assert/strict";
import {createHostedCommunicationsRuntime,HOSTED_COMMUNICATIONS_ENTRY_UNLOCKED} from "./release/gmail/communications-entry.mjs";
import {COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED} from "./release/gmail/runtime/integrated-communications.mjs";
assert.equal(HOSTED_COMMUNICATIONS_ENTRY_UNLOCKED,false);
assert.equal(COMMUNICATIONS_RUNTIME_RELEASE_UNLOCKED,false);
const runtime=createHostedCommunicationsRuntime();
const poison=new Proxy({}, {get(){throw Error("Locked handler inspected request");}});
for(const kind of ["email","sms","ack","inbound","status"]){
 const response=await runtime[kind](poison);
 assert.equal(response.status,503);
 assert.equal(response.headers.get("cache-control"),"no-store");
}
await assert.rejects(()=>runtime.join(poison),/disabled/);
await runtime.close();
JS
 # No env, network, run or filesystem permissions granted to the smoke test.
 (cd "$dir"; env HAG_COMMUNICATIONS_RUNTIME_STATE=approved-runtime HAG_SMS_ENROLLMENT_ENABLED=true HAG_SMS_DISPATCH_ENABLED=true HAG_SMS_INBOUND_ENABLED=true HAG_SMS_RECEIPTS_ENABLED=true HAG_GMAIL_SEND_ENABLED=true HAG_CAMPAIGN_EMAIL_ENABLED=true HAG_CAMPAIGN_SMS_ENABLED=true "$deno" run --cached-only --frozen --no-prompt --config deno.json locked-check.mjs)
done
echo "PASS: integrated Deno package, all five handlers inert under enabled flags, frozen lock, no credentials or network"
echo "PASS: locked dependency and review-only deployment package"
