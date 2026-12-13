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
create table hag_private.gm_events(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_events values(1,12.34);
create table hag_private.gm_sponsors(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_sponsors values(1,12.34);
create table hag_private.gm_invoices(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_invoices values(1,12.34);
create table hag_private.gm_payments(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_payments values(1,12.34);
create table hag_private.gm_budget_lines(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_budget_lines values(1,12.34);
create table hag_private.gm_audit(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_audit values(1,12.34);
create table hag_private.gm_documents(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_documents values(1,12.34);
create table hag_private.gm_document_audit(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_document_audit values(1,12.34);
create table hag_private.gm_tax_custody_audit(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_tax_custody_audit values(1,12.34);
create table hag_private.gm_document_gate(singleton boolean,general_enabled boolean,tax_enabled boolean);
insert into hag_private.gm_document_gate values(true,false,false);
create table hag_private.gm_document_reads(id integer);
create table hag_private.gm_tax_custodians(enabled boolean);
create table hag_private.gm_tax_custody_control(singleton boolean,assignment_enabled boolean);
insert into hag_private.gm_tax_custody_control values(true,false);
create table hag_private.staff_control(released boolean,enrollment boolean,lockdown boolean);
insert into hag_private.staff_control values(false,false,true);
create table hag_private.gm_volunteer_ingress_identity(enabled boolean);
create table hag_private.gm_volunteer_campaigns(enabled boolean);
create table hag_private.gm_import_gate(enabled boolean);

create table hag_private.gm_agreements(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_agreements values(1,12.34);
create table hag_private.gm_vendors(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_vendors values(1,12.34);
create table hag_private.gm_operations_audit(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_operations_audit values(1,12.34);
create table hag_private.gm_import_receipts(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_import_receipts values(1,12.34);
create table hag_private.gm_import_authorizations(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_import_authorizations values(1,12.34);
create table hag_private.gm_document_acceptance(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_document_acceptance values(1,12.34);
create table hag_private.gm_document_continuation(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_document_continuation values(1,12.34);
create table hag_private.gm_tax_test_lease(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_tax_test_lease values(1,12.34);
create table hag_private.gm_tax_test_link(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_tax_test_link values(1,12.34);
create table hag_private.gm_staffing_audit(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_staffing_audit values(1,12.34);
create table hag_private.staff_accounts(id integer primary key,amount numeric(12,2)); insert into hag_private.staff_accounts values(1,12.34);
create table hag_private.staff_activity(id integer primary key,amount numeric(12,2)); insert into hag_private.staff_activity values(1,12.34);
create table hag_private.gm_volunteer_audit(id integer primary key,amount numeric(12,2)); insert into hag_private.gm_volunteer_audit values(1,12.34);
create table hag_private.fixture(id integer primary key, amount numeric(12,2) not null);
insert into hag_private.fixture values(1,12.34),(2,5.67);
alter table hag_private.fixture enable row level security;
alter table hag_private.fixture force row level security;
create policy fixture_read on hag_private.fixture for select to hag_fixture_reader using (false);
create function hag_private.fixture_guard() returns boolean language sql stable set search_path='' as $$select false$$;
SQL
# Run the exact candidate selected-snapshot SQL against synthetic source/restore only.
# SQL never leaves the isolated synthetic container except count/hash-only synthetic snapshot.
umask 077
work="$(mktemp -d /tmp/hag-db-snapshot-XXXXXX)"
trap 'docker rm -f -v "$container" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
pg -At -d fixture_source < release/gm-db-recovery-snapshot.sql > "$work/before.json"
docker exec "$container" pg_dump -U postgres -d fixture_source --format=custom -f /tmp/hag-fixture.dump
docker exec "$container" pg_restore -U postgres -d fixture_restore --single-transaction --exit-on-error /tmp/hag-fixture.dump
snapshot(){ pg -At -d "$1" -c "select jsonb_build_object('rows',(select jsonb_agg(to_jsonb(t) order by id) from hag_private.fixture t),'rls',(select relrowsecurity and relforcerowsecurity from pg_class where oid='hag_private.fixture'::regclass),'function',pg_get_functiondef('hag_private.fixture_guard()'::regprocedure),'policy',(select qual from pg_policies where schemaname='hag_private' and tablename='fixture'))"; }
test "$(snapshot fixture_source)" = "$(snapshot fixture_restore)"
pg -At -d fixture_restore < release/gm-db-recovery-snapshot.sql > "$work/recovered.json"
node scripts/gm-database-archive.mjs compare-snapshots "$work/before.json" "$work/recovered.json"
pg -d fixture_restore -c 'update hag_private.gm_payments set amount=99 where id=1'
pg -At -d fixture_restore < release/gm-db-recovery-snapshot.sql > "$work/changed.json"
if node scripts/gm-database-archive.mjs compare-snapshots "$work/before.json" "$work/changed.json"; then echo 'FAIL: changed ledger accepted'; exit 1; fi
test "$(pg -At -d fixture_restore -c 'select hag_private.fixture_guard()')" = f
echo 'PASS: PostgreSQL 17 isolated synthetic database dump/restore with matching rows, forced RLS, policy and function; network none'
