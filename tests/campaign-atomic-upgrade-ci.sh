#!/usr/bin/env bash
set -euo pipefail
sock="${1:?isolated socket required}"
if [[ "$sock" != /tmp/hag-release-pg-* ]] || ! test -S "$sock/.s.PGSQL.5432"; then exit 1; fi
db=hag_release_qa
tmp="$(mktemp -d /tmp/hag-campaign-qa-XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
python3 release/gmail/assemble-campaign-upgrade.py > "$tmp/upgrade.sql"
python3 release/gmail/assemble-campaign-upgrade.py > "$tmp/repeat.sql"
cmp "$tmp/upgrade.sql" "$tmp/repeat.sql"
sed '$s/^commit;$/rollback;/' "$tmp/upgrade.sql" > "$tmp/dry.sql"
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f "$tmp/dry.sql"
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f release/gmail/campaign-hosted-preflight.sql
sed '$s/^commit;$/select 1\/0;\ncommit;/' "$tmp/upgrade.sql" > "$tmp/fail.sql"
if psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f "$tmp/fail.sql" > "$tmp/fail.log" 2>&1; then
 echo "Expected rollback"; exit 1
fi
grep -q 'division by zero' "$tmp/fail.log"
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f release/gmail/campaign-hosted-preflight.sql
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f release/gmail/sms-disabled-postflight.sql
echo 'PASS: deterministic campaign increment dry run, atomic late failure rollback and unchanged installed SMS baseline'
