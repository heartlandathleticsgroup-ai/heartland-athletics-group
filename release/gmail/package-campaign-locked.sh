#!/usr/bin/env bash
# Assemble review-only local artifacts, never invoke Supabase CLI or deploy.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$(mktemp -d /tmp/hag-campaign-locked-XXXXXX)"
for spec in hag-campaign-email:email hag-campaign-sms:sms hag-campaign-status-review:smsStatus; do
 name="${spec%%:*}";kind="${spec##*:}";dir="$out/supabase/functions/$name"
 mkdir -p "$dir/release/gmail/runtime" "$dir/admin"
 for file in communications-mode functional-campaign-runtime-candidate campaign-signed-workers-fixture campaign-restricted-driver-candidate gmail-campaign-broker-candidate provider-wire-candidate campaign-delivery-fixture campaign-mime-fixture branded-campaign-mime campaign-native-wake campaign-route backend policy authorization twilio-status-candidate twilio-signature; do
  cp "$root/release/gmail/runtime/$file.mjs" "$dir/release/gmail/runtime/"
 done
 cp "$root/admin/campaign-preview.mjs" "$dir/admin/"
 if [[ "$kind" == email ]]; then
  cp "$root/release/gmail/deno.json" "$root/release/gmail/deno.lock" "$dir/"
  cat > "$dir/index.ts" <<'TS'
import postgres from "npm:postgres@3.4.9";
import {createHostedCampaignRuntime} from "./release/gmail/runtime/functional-campaign-runtime-candidate.mjs";
Deno.serve(createHostedCampaignRuntime({kind:"email",postgres,read:name=>Deno.env.get(name),fetcher:globalThis.fetch.bind(globalThis)}).email);
TS
 else
  printf 'import {createHostedCampaignRuntime} from "./release/gmail/runtime/functional-campaign-runtime-candidate.mjs";\nDeno.serve(createHostedCampaignRuntime().%s);\n' "$kind" > "$dir/index.ts"
 fi
done
cat > "$out/supabase/config.toml" <<'TOML'
project_id = "hag-campaign-locked-local"
[functions.hag-campaign-email]
verify_jwt = true
[functions.hag-campaign-sms]
verify_jwt = true
[functions.hag-campaign-status-review]
verify_jwt = true
TOML
# Status review placeholder intentionally not the existing live Twilio callback.
printf '%s\n' "$out"
