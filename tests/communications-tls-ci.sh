#!/usr/bin/env bash
# Disposable schema, loopback-only TLS, synthetic credentials. Never run against a linked project.
set -euo pipefail
deno="$1"
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
export PATH="$(pg_config --bindir):$PATH"
dir="$(mktemp -d /tmp/hag-integrated-pg-XXXXXX)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$dir/ca.key" -out "$dir/ca.crt" -subj "/CN=HAG isolated communications CA" -days 1 >/dev/null 2>&1
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$dir/wrong.key" -out "$dir/wrong.crt" -subj "/CN=Wrong isolated CA" -days 1 >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -keyout "$dir/server.key" -out "$dir/server.csr" -subj "/CN=aws-1-us-east-2.pooler.supabase.com" >/dev/null 2>&1
printf 'subjectAltName=DNS:aws-1-us-east-2.pooler.supabase.com\nextendedKeyUsage=serverAuth\n' > "$dir/ext"
openssl x509 -req -in "$dir/server.csr" -CA "$dir/ca.crt" -CAkey "$dir/ca.key" -CAcreateserial -out "$dir/server.crt" -days 1 -extfile "$dir/ext" >/dev/null 2>&1
chmod 600 "$dir/server.key"
port="$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')"
initdb -D "$dir/data" --auth=trust --no-locale >/dev/null
printf 'local all all trust\nhostssl all all 127.0.0.1/32 scram-sha-256\n' > "$dir/data/pg_hba.conf"
pg_ctl -D "$dir/data" -l "$dir/server.log" -o "-k $dir -p $port -c listen_addresses=127.0.0.1 -c ssl=on -c ssl_cert_file=$dir/server.crt -c ssl_key_file=$dir/server.key -c log_statement=none -c log_min_error_statement=panic" -w start >/dev/null
createdb -h "$dir" -p "$port" hag_integrated_qa
for file in tests/subscription-ci-schema.sql tests/subscription-gmail-auth-fixture.sql release/gmail/consolidated-migration.sql release/gmail/disabled-deployment-preflight.sql release/gmail/welcome-incremental.sql release/gmail/sport-preferences-incremental.sql release/gmail/sms-hosted-preflight.sql release/gmail/sms-hosted-dependencies.sql release/gmail/consent-release-candidate.sql release/gmail/sender-test-candidate.sql release/gmail/manual-optout-candidate.sql release/gmail/twilio-consent-candidate.sql release/gmail/twilio-dispatch-candidate.sql release/gmail/twilio-delivery-candidate.sql release/gmail/twilio-budget-candidate.sql release/gmail/twilio-runtime-boundaries-candidate.sql release/gmail/twilio-reconciliation-candidate.sql release/gmail/optout-admin-candidate.sql release/gmail/campaign-review-candidate.sql release/gmail/sms-final-safeguards-candidate.sql release/gmail/sms-timezone-candidate.sql release/gmail/sms-disabled-identities-candidate.sql release/gmail/sms-disabled-postflight.sql release/gmail/campaign-delivery-queue-candidate.sql release/gmail/campaign-shared-quota-worker-candidate.sql release/gmail/campaign-render-receipts-candidate.sql release/gmail/campaign-early-receipts-candidate.sql release/gmail/campaign-email-links-candidate.sql release/gmail/campaign-cross-lane-reconcile-candidate.sql release/gmail/campaign-disabled-postflight.sql release/gmail/campaign-runtime-permissions-preflight.sql release/gmail/campaign-runtime-permissions-candidate.sql release/gmail/campaign-runtime-permissions-postflight.sql release/gmail/campaign-final-send-preflight.sql release/gmail/campaign-final-send-candidate.sql release/gmail/campaign-final-send-postflight.sql; do
 psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_integrated_qa -f "$file" > /dev/null
done
# Clone the untouched disposable schema to keep welcome acceptance independent
# of the existing SMS/campaign fixtures. Apply the exact Gmail-only release
# before enabling ANY fixture login, because roles are cluster-wide.
createdb -h "$dir" -p "$port" -T hag_integrated_qa hag_welcome_qa
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f release/gmail/signed-welcome-disabled-release.sql
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f tests/signed-worker-runtime-permission-db.sql
if psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f release/gmail/signed-welcome-disabled-release.sql >/dev/null 2>&1; then
 echo "FAIL: duplicate signed welcome release accepted"; exit 1
fi
echo "PASS: exact Gmail-only release and duplicate migration refusal"
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f release/gmail/gmail-scheduler-disabled-release.sql
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f tests/gmail-scheduler-disabled-release-db.sql
if psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f release/gmail/gmail-scheduler-disabled-release.sql >/dev/null 2>&1; then
 echo "FAIL: duplicate Gmail scheduler release accepted"; exit 1
fi
echo "PASS: exact Gmail-only scheduler release and duplicate migration refusal"
python3 tests/gmail-scheduler-transport-acl.py "$dir" "$port"
node tests/external-welcome-transport.test.mjs
node tests/welcome-runner-candidate.test.mjs
python3 tests/gmail-workflow-pin-review.py
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f release/gmail/external-welcome-admission-candidate.sql
if psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f release/gmail/external-welcome-admission-candidate.sql >/dev/null 2>&1; then
 echo "FAIL: duplicate external welcome migration accepted"; exit 1
fi
echo "PASS: exact external welcome admission migration and duplicate refusal"
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa -f tests/external-welcome-admission-db.sql
python3 release/gmail/private-dispatch-acceptance.py --self-test
createdb -h "$dir" -p "$port" -T hag_welcome_qa hag_dispatch_qa
node tests/dispatch-diagnostic.test.mjs
python3 tests/private-dispatch-diagnostic.test.py
python3 tests/private-dispatch-final-pilot.test.py
python3 tests/private-dispatch-local-auth.test.py
"$deno" check --cached-only --frozen --config release/gmail/deno.json release/gmail/dispatch-diagnostic/index.mjs
python3 tests/private-dispatch-acceptance-tls.py "$dir" "$port" "$deno"
# Only this disposable server's owner is used for fixture setup/assertions.
# Runtime connections use eight independently authenticated restricted logins.
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_integrated_qa <<'SQL'
create role hag_test_owner login superuser password 'fixture-owner-not-for-production';
do $fixture$
declare k text; i int:=0;
begin
 foreach k in array array['sms_intake','sms_inbound','sms_dispatch','sms_receipts','campaign_email','campaign_sms','campaign_broker','campaign_receipts'] loop
  i:=i+1;
  execute format('alter role %I login password %L valid until %L','hag_'||k||'_login','fixture-runtime-password-'||i,'infinity');
 end loop;
end $fixture$;
SQL
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa <<'SQL'
alter role hag_gmail_control_login login password 'fixture-welcome-password-0' valid until 'infinity';
alter role hag_gmail_dispatch_login login password 'fixture-welcome-password-1' valid until 'infinity';
alter role hag_subscription_gateway_login login password 'fixture-welcome-password-2' valid until 'infinity';
SQL
HAG_TEST_PORT="$port" HAG_TEST_CA="$dir/ca.crt" \
 "$deno" run --cached-only --frozen --config release/gmail/deno.json --no-prompt --allow-env --allow-read="$dir/ca.crt" --allow-net="127.0.0.1:$port" tests/welcome-integrated-tls.test.mjs
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -p "$port" -d hag_welcome_qa <<'SQL'
alter role hag_gmail_control_login nologin password null;
alter role hag_gmail_dispatch_login nologin password null;
alter role hag_subscription_gateway_login nologin password null;
SQL
HAG_TEST_PORT="$port" HAG_TEST_CA="$dir/ca.crt" HAG_TEST_WRONG_CA="$dir/wrong.crt" \
 "$deno" run --cached-only --frozen --config release/gmail/deno.json --no-prompt --allow-env --allow-read="$dir/ca.crt,$dir/wrong.crt" --allow-net="127.0.0.1:$port" tests/communications-integrated-tls.test.mjs
echo 'PASS: isolated full-schema Deno communications acceptance; no external provider transport'
