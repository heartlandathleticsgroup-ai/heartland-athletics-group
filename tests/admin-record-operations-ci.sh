#!/usr/bin/env bash
set -euo pipefail
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
export PATH="$(pg_config --bindir):$PATH"
dir="$(mktemp -d /tmp/hag-records-XXXXXX)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
initdb -D "$dir/data" --auth=trust --no-locale >/dev/null
pg_ctl -D "$dir/data" -l "$dir/server.log" -o "-k $dir -c listen_addresses='' -c log_statement=none" -w start >/dev/null
createdb -h "$dir" hag_record_qa
for f in tests/admin-email-campaign-fixture.sql tests/admin-record-operations-fixture.sql release/admin-record-operations.sql tests/admin-record-operations-db.sql tests/admin-sport-catalog-fixture.sql release/admin-sport-catalog.sql tests/admin-sport-catalog-db.sql tests/admin-workspace-db.sql tests/admin-workspace-queue-db.sql tests/admin-workspace-governance-db.sql tests/admin-workspace-release-db.sql; do
 psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_record_qa -f "$f"
done
