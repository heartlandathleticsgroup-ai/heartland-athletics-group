#!/usr/bin/env bash
# Assembles only two new inert endpoints. Never invokes CLI, deploys, or accesses credentials.
set -euo pipefail
out="$(mktemp -d /tmp/hag-sms-disabled-XXXXXX)"
for name in hag-twilio-inbound hag-twilio-status; do
 dir="$out/supabase/functions/$name"
 mkdir -p "$dir"
 cat > "$dir/locked.mjs" <<'JS'
export const SMS_DEPLOYMENT_UNLOCKED=false;
export function handler(_request){
 return new Response(null,{status:503,headers:{"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}});
}
JS
 cat > "$dir/index.ts" <<'TS'
import {handler} from "./locked.mjs";
Deno.serve(handler);
TS
done
cat > "$out/supabase/config.toml" <<'TOML'
project_id = "hag-sms-disabled-local"
[functions.hag-twilio-inbound]
verify_jwt = true
[functions.hag-twilio-status]
verify_jwt = true
TOML
cat > "$out/README.txt" <<'TXT'
INERT PACKAGE ONLY. No runtime credentials, SQL, network client, provider API,
subscriber enrollment, or live webhook handling. Both handlers return 503
without reading a request. Platform JWT stays enabled; never connect Twilio
to these placeholders. Future signature-authenticated release requires a
separate reviewed package, carrier verification and explicit activation.
Deploy only these two new names if separately preflighted; never use this
local config to replace the production project config or other functions.
TXT
printf '%s\n' "$out"
