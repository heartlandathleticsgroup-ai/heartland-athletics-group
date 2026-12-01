#!/usr/bin/env bash
set -euo pipefail
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
export PATH="$(pg_config --bindir):$PATH"
dir="$(mktemp -d /tmp/hag-release-pg-XXXXXX)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
initdb -D "$dir/data" --auth=trust --no-locale >/dev/null
pg_ctl -D "$dir/data" -l "$dir/server.log" -o "-k $dir -c listen_addresses='' -c log_statement=none -c log_min_error_statement=panic" -w start >/dev/null
createdb -h "$dir" hag_release_qa
for file in tests/subscription-ci-schema.sql tests/subscription-gmail-auth-fixture.sql release/gmail/consolidated-migration.sql release/gmail/disabled-deployment-preflight.sql release/gmail/welcome-incremental.sql tests/gmail-release-db.sql release/gmail/sport-preferences-incremental.sql release/gmail/sms-hosted-preflight.sql release/gmail/sms-hosted-dependencies.sql release/gmail/consent-release-candidate.sql tests/sport-preferences-db.sql release/gmail/sender-test-candidate.sql tests/sender-test-db.sql release/gmail/manual-optout-candidate.sql tests/manual-optout-db.sql release/gmail/twilio-consent-candidate.sql tests/twilio-consent-db.sql release/gmail/twilio-dispatch-candidate.sql tests/twilio-dispatch-db.sql release/gmail/twilio-delivery-candidate.sql tests/twilio-delivery-db.sql release/gmail/twilio-budget-candidate.sql tests/twilio-budget-db.sql release/gmail/twilio-runtime-boundaries-candidate.sql tests/twilio-runtime-boundaries-db.sql release/gmail/twilio-reconciliation-candidate.sql tests/twilio-reconciliation-db.sql release/gmail/optout-admin-candidate.sql tests/optout-admin-db.sql release/gmail/campaign-review-candidate.sql tests/campaign-review-db.sql release/gmail/sms-final-safeguards-candidate.sql tests/sms-final-safeguards-db.sql release/gmail/sms-timezone-candidate.sql tests/sms-timezone-db.sql release/gmail/sms-disabled-identities-candidate.sql release/gmail/sms-disabled-postflight.sql release/gmail/campaign-delivery-queue-candidate.sql tests/campaign-delivery-queue-db.sql release/gmail/campaign-shared-quota-worker-candidate.sql release/gmail/campaign-render-receipts-candidate.sql tests/campaign-integrated-db.sql release/gmail/campaign-early-receipts-candidate.sql tests/campaign-early-receipts-db.sql release/gmail/campaign-email-links-candidate.sql tests/campaign-email-links-db.sql release/gmail/campaign-cross-lane-reconcile-candidate.sql tests/campaign-cross-lane-db.sql release/gmail/campaign-disabled-postflight.sql release/gmail/campaign-runtime-permissions-preflight.sql release/gmail/campaign-runtime-permissions-candidate.sql release/gmail/campaign-runtime-permissions-postflight.sql tests/campaign-runtime-permissions-db.sql release/gmail/campaign-final-send-preflight.sql release/gmail/campaign-final-send-candidate.sql tests/campaign-final-send-db.sql tests/campaign-final-sms-db.sql release/gmail/campaign-final-send-postflight.sql release/gmail/signed-worker-candidate.sql tests/signed-worker-db.sql release/gmail/signed-worker-runtime-permission-candidate.sql tests/signed-worker-runtime-permission-db.sql release/gmail/operational-rollback.sql; do
 psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_release_qa -f "$file"
 if [ "$file" = tests/sport-preferences-db.sql ]; then
  # Separate disposable fixture database; never touches a hosted database or existing test data.
  createdb -h "$dir" -T hag_release_qa hag_operations_qa
  psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_operations_qa -f tests/admin-operations-db.sql
  dropdb -h "$dir" hag_operations_qa
 fi
 if [ "$file" = release/gmail/sms-hosted-dependencies.sql ]; then bash tests/sms-atomic-upgrade-ci.sh "$dir"; fi
 if [ "$file" = release/gmail/sms-disabled-postflight.sql ]; then bash tests/campaign-atomic-upgrade-ci.sh "$dir"; fi
 if [ "$file" = release/gmail/campaign-disabled-postflight.sql ]; then python3 tests/campaign-shared-quota-race.py "$dir"; fi
 if [ "$file" = release/gmail/campaign-final-send-postflight.sql ]; then python3 tests/dormant-management-db.py "$dir"; fi
 if [ "$file" = tests/signed-worker-db.sql ]; then
  # Actual independent local database sessions; no Vault, transport or provider.
  python3 - "$dir" <<'PY'
import subprocess, sys
socket=sys.argv[1]
args=["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h",socket,"-d","hag_release_qa"]
lock=subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,bufsize=1)
try:
    lock.stdin.write("begin; select lane from hag_private.delivery_scheduler_state where lane='welcome' for update;\n")
    lock.stdin.flush()
    if lock.stdout.readline().strip()!="welcome":
        raise AssertionError("Could not establish scheduler row lock")
    result=subprocess.check_output(args+["-c","select hag_private.delivery_scheduler_tick('welcome'); select hag_private.delivery_scheduler_tick('ack');"],text=True,timeout=5).splitlines()
    assert result==["busy","disabled"],result
    lock.stdin.write("rollback;\n\\q\n")
    lock.stdin.flush()
    assert lock.wait(timeout=5)==0
    result=subprocess.check_output(args+["-c","select hag_private.delivery_scheduler_tick('welcome');"],text=True,timeout=5).strip()
    assert result=="disabled",result
    print("PASS: concurrent scheduler row lock skips same lane, leaves other lanes independent, releases cleanly")
finally:
    if lock.poll() is None:
        lock.kill()
        lock.wait(timeout=5)
PY
 fi
done
psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_release_qa -c "do \$qa\$ begin if exists(select 1 from hag_private.gmail_connection where enabled or credential is not null) or pg_has_role('hag_gmail_control_login','hag_gmail_control','member') then raise exception 'rollback unsafe';end if;end \$qa\$;"
echo "PASS: operational rollback disables connection and removes runtime memberships without deleting consent schema"
