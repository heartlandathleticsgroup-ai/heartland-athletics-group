#!/usr/bin/env bash
# Invoked only with the isolated test socket, never a hosted URL.
set -euo pipefail
sock="${1:?isolated socket required}"
if [[ "$sock" != /tmp/hag-release-pg-* ]] || ! test -S "$sock/.s.PGSQL.5432"; then exit 1; fi
db=hag_release_qa
tmp="$(mktemp -d /tmp/hag-atomic-qa-XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
python3 release/gmail/assemble-sms-upgrade.py > "$tmp/upgrade.sql"
python3 release/gmail/assemble-sms-upgrade.py > "$tmp/repeat.sql"
cmp "$tmp/upgrade.sql" "$tmp/repeat.sql"
# A dry-run executes all DDL and postflight checks, but rolls back.
sed '$s/^commit;$/rollback;/' "$tmp/upgrade.sql" > "$tmp/dry.sql"
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f "$tmp/dry.sql"
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f release/gmail/sms-hosted-preflight.sql
# Deliberately fail at the final statement; all preceding DDL must roll back.
sed '$s/^commit;$/select 1\/0;\ncommit;/' "$tmp/upgrade.sql" > "$tmp/fail.sql"
if psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f "$tmp/fail.sql" > "$tmp/fail.log" 2>&1; then
 echo "Expected transaction failure"; exit 1
fi
grep -q 'division by zero' "$tmp/fail.log"
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f release/gmail/sms-hosted-preflight.sql
psql -X -q -v ON_ERROR_STOP=1 -h "$sock" -d "$db" -f release/gmail/sms-hosted-dependencies.sql
echo 'PASS: deterministic atomic migration, complete dry-run and rollback on late injected failure'
