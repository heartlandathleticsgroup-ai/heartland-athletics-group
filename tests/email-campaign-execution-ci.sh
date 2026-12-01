#!/usr/bin/env bash
set -euo pipefail
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
export PATH="$(pg_config --bindir):$PATH"
dir="$(mktemp -d /tmp/hag-exec-XXXXXX)"
trap 'pg_ctl -D "$dir/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
initdb -D "$dir/data" --auth=trust --no-locale >/dev/null
pg_ctl -D "$dir/data" -l "$dir/server.log" -o "-k $dir -c listen_addresses='' -c log_statement=none" -w start >/dev/null
createdb -h "$dir" hag_exec_qa
for f in tests/admin-email-campaign-fixture.sql release/gmail/admin-email-campaign-schedule.sql tests/email-campaign-execution-fixture.sql release/gmail/email-campaign-execution.sql tests/email-campaign-execution-db.sql tests/email-campaign-native-fixture.sql release/gmail/email-campaign-native-wake.sql tests/email-campaign-operations-fixture.sql release/gmail/admin-email-campaign-operations.sql release/gmail/email-campaign-gateway-review.sql tests/email-campaign-native-db.sql tests/email-campaign-operations-db.sql release/gmail/email-campaign-identity-probe.sql tests/email-campaign-identity-probe-db.sql; do
 psql -X -q -v ON_ERROR_STOP=1 -h "$dir" -d hag_exec_qa -f "$f"
done
