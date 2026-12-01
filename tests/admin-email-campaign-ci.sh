#!/usr/bin/env bash
set -euo pipefail
# Same disposable UNIX-only CI isolation as the existing Phase 3 DB suite.
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
export PATH="$(pg_config --bindir):$PATH"
dir="$(mktemp -d /tmp/hag-email-plan-XXXXXX)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
initdb -D "$dir/data" --auth=trust --no-locale >/dev/null
pg_ctl -D "$dir/data" -l "$dir/server.log" -o "-k $dir -c listen_addresses='' -c log_statement=none" -w start >/dev/null
createdb -h "$dir" hag_plan_qa
for f in tests/admin-email-campaign-fixture.sql release/gmail/admin-email-campaign-schedule.sql tests/admin-email-campaign-db.sql; do
 psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_plan_qa -f "$f"
done
