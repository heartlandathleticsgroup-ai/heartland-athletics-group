#!/usr/bin/env bash
# Assemble the integrated Deno candidate for offline review ONLY.
# Never deploy, invoke Supabase CLI, copy secrets, or configure a scheduler.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$(mktemp -d /tmp/hag-communications-candidate-XXXXXX)"
trap 'rm -rf "$out"' ERR
files=(communications-mode one-click-candidate integrated-communications functional-campaign-runtime-candidate campaign-signed-workers-fixture campaign-restricted-driver-candidate gmail-campaign-broker-candidate provider-wire-candidate campaign-delivery-fixture campaign-mime-fixture twilio-status-candidate twilio-signature twilio-runtime-candidate twilio-driver-candidate twilio-edge-candidate twilio-postgres-candidate twilio-join twilio-send-candidate twilio-worker-candidate twilio-webhook sport-contract backend policy authorization)
for spec in hag-campaign-email:email hag-campaign-sms:sms hag-sms-worker:ack hag-twilio-inbound:inbound hag-twilio-status:status; do
 name="${spec%%:*}"; kind="${spec##*:}"; dir="$out/supabase/functions/$name"
 mkdir -p "$dir/release/gmail/runtime" "$dir/admin"
 for file in "${files[@]}"; do cp "$root/release/gmail/runtime/$file.mjs" "$dir/release/gmail/runtime/"; done
 cp "$root/release/gmail/communications-entry.mjs" "$dir/release/gmail/"
 cp "$root/release/gmail/deno.json" "$root/release/gmail/deno.lock" "$dir/"
 cp "$root/admin/campaign-preview.mjs" "$dir/admin/"
 printf 'import {createHostedCommunicationsRuntime} from "./release/gmail/communications-entry.mjs";\nDeno.serve(createHostedCommunicationsRuntime("%s").%s);\n' "$kind" "$kind" > "$dir/index.ts"
done
# Preserve platform JWT on ALL locked review artifacts; real Twilio callbacks
# cannot use this configuration. Any signature-only callback release requires
# a separate review and authorization. No public JOIN endpoint is generated.
cat > "$out/supabase/config.toml" <<'TOML'
project_id = "hag-communications-candidate-local"
[functions.hag-campaign-email]
verify_jwt = true
[functions.hag-campaign-sms]
verify_jwt = true
[functions.hag-sms-worker]
verify_jwt = true
[functions.hag-twilio-inbound]
verify_jwt = true
[functions.hag-twilio-status]
verify_jwt = true
TOML
cat > "$out/REVIEW-ONLY.txt" <<'TXT'
NOT APPROVED FOR DEPLOYMENT. Source locks remain false. This artifact does
not replace the existing hosted locked functions or Gmail welcome/control
routes. hag-sms-worker is only a proposed name; do not create it. No JOIN
endpoint, scheduler, migration, credentials, provider or website overlay.
Twilio signature-only gateway acceptance, independent email readiness and
provider tests remain separate release gates. Never connect Twilio here.
TXT
trap - ERR
printf '%s\n' "$out"
