#!/usr/bin/env bash
# Synthetic only. No production credentials, links, mounts, or network in the running database.
set -euo pipefail
unset PGHOST PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE
image="postgres:17.12"
docker pull "$image" >/dev/null
image_id="$(docker image inspect "$image" --format '{{.Id}}')"
[[ "$image_id" =~ ^sha256:[0-9a-f]{64}$ ]]
container="$(docker run -d --network none --no-healthcheck -e POSTGRES_HOST_AUTH_METHOD=trust "$image_id" -c listen_addresses='' -c log_statement=none)"
trap 'docker rm -f -v "$container" >/dev/null 2>&1 || true' EXIT
test "$(docker inspect --format '{{.HostConfig.NetworkMode}}' "$container")" = none
for i in $(seq 1 30); do if docker exec "$container" pg_isready -U postgres >/dev/null 2>&1; then break; fi; sleep 1; done
pg(){ docker exec -i "$container" psql -X -q -v ON_ERROR_STOP=1 -U postgres "$@"; }
test "$(pg -At -d postgres -c 'select current_setting('\''server_version_num'\'')::integer/10000')" = 17
pg -d postgres -c 'create database fixture_source' 
pg -d postgres -c 'create database fixture_restore'
pg -d fixture_source <<'SQL'
create schema hag_private;
create role hag_fixture_reader nologin;
create table hag_private.fixture(id integer primary key, amount numeric(12,2) not null);
insert into hag_private.fixture values(1,12.34),(2,5.67);
alter table hag_private.fixture enable row level security;
alter table hag_private.fixture force row level security;
create policy fixture_read on hag_private.fixture for select to hag_fixture_reader using (false);
create function hag_private.fixture_guard() returns boolean language sql stable set search_path='' as $$select false$$;
SQL
# SQL never leaves the isolated synthetic container. No production capture or restore.
docker exec "$container" pg_dump -U postgres -d fixture_source --format=custom -f /tmp/hag-fixture.dump
docker exec "$container" pg_restore -U postgres -d fixture_restore --single-transaction --exit-on-error /tmp/hag-fixture.dump
snapshot(){ pg -At -d "$1" -c "select jsonb_build_object('rows',(select jsonb_agg(to_jsonb(t) order by id) from hag_private.fixture t),'rls',(select relrowsecurity and relforcerowsecurity from pg_class where oid='hag_private.fixture'::regclass),'function',pg_get_functiondef('hag_private.fixture_guard()'::regprocedure),'policy',(select qual from pg_policies where schemaname='hag_private' and tablename='fixture'))"; }
test "$(snapshot fixture_source)" = "$(snapshot fixture_restore)"
test "$(pg -At -d fixture_restore -c 'select hag_private.fixture_guard()')" = f
echo 'PASS: PostgreSQL 17 isolated synthetic database dump/restore with matching rows, forced RLS, policy and function; network none'
