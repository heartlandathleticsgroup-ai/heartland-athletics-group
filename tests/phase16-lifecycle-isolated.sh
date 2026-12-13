#!/usr/bin/env bash
# Isolated synthetic-only runner. No hosted clients, credentials or production mounts.
set -euo pipefail
cd "$(dirname "$0")/.."
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
image=postgres:17.12
docker pull "$image" >/dev/null
image_id="$(docker image inspect "$image" --format '{{.Id}}')"
[[ "$image_id" =~ ^sha256:[0-9a-f]{64}$ ]]
container="$(docker run -d --network none --no-healthcheck -e POSTGRES_HOST_AUTH_METHOD=trust "$image_id" -c listen_addresses='' -c log_statement=none)"
trap 'docker rm -f -v "$container" >/dev/null 2>&1 || true' EXIT
test "$(docker inspect --format '{{.HostConfig.NetworkMode}}' "$container")" = none
for i in $(seq 1 30); do if docker exec "$container" pg_isready -U postgres >/dev/null 2>&1; then break; fi; sleep 1; done
pg(){ docker exec -i "$container" psql -X -q -v ON_ERROR_STOP=1 -U postgres "$@"; }
test "$(pg -At -d postgres -c "select current_setting('server_version_num')::integer/10000")" = 17
pg -d postgres -c 'create database hag_lifecycle_disposable'
for f in tests/admin-email-campaign-fixture.sql release/gus-macker-management-candidate.sql release/gus-macker-management-finance-candidate.sql release/gus-macker-operations-candidate.sql tests/staff-access-fixture.sql release/gus-macker-volunteer-candidate.sql release/staff-access-candidate.sql tests/phase16-lifecycle-isolated.sql; do
 pg -d hag_lifecycle_disposable < "$f"
done
test "$(pg -At -d hag_lifecycle_disposable -c "select count(*) from hag_private.staff_control where not released and not enrollment and lockdown")" = 1
test "$(pg -At -d hag_lifecycle_disposable -c "select (select count(*) from hag_private.staff_accounts)+(select count(*) from hag_private.staff_invitations)+(select count(*) from hag_private.staff_activity)")" = 0
echo 'PASS: transaction rollback restored dormant synthetic state, network none; no actual provider acceptance'
