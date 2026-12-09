#!/usr/bin/env bash
set -euo pipefail
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
export PATH="$(pg_config --bindir):$PATH"
dir="$(mktemp -d /tmp/hag-inquiry-XXXXXX)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
initdb -D "$dir/data" --auth=trust --no-locale >/dev/null
pg_ctl -D "$dir/data" -l "$dir/server.log" -o "-k $dir -c listen_addresses='' -c log_statement=none" -w start >/dev/null
createdb -h "$dir" hag_inquiry_qa
for f in tests/native-inquiry-fixture.sql release/inquiries/native-inquiry-candidate.sql tests/native-inquiry-db.sql release/inquiries/operations-candidate.sql tests/native-inquiry-operations-db.sql release/inquiries/runtime-identities-candidate.sql tests/native-inquiry-runtime-db.sql tests/native-inquiry-scheduler-fixture.sql release/inquiries/scheduler-candidate.sql tests/native-inquiry-scheduler-db.sql; do
 psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_inquiry_qa -f "$f"
done
