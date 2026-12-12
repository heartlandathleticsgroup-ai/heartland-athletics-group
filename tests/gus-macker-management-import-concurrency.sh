#!/usr/bin/env bash
# Called only on the disposable local Unix-socket database created by CI.
set -euo pipefail
dir="$1"
[[ "$dir" == /tmp/hag-gm-* && -S "$dir/.s.PGSQL.5432" ]]
psqlq=(psql -X -Atq -v ON_ERROR_STOP=1 -h "$dir" -d hag_gm_qa)
# Use a separate synthetic event so existing regression fixtures are preserved.
e=20270000-0000-4000-8000-000000000099
u=00000000-0000-4000-8000-000000000111
b=00000000-0000-4000-8000-000000000991
s=00000000-0000-4000-8000-000000000992
"${psqlq[@]}" <<SQL
insert into hag_private.gm_events values('$e','Synthetic concurrency','2027-05-29','2027-05-30');
SQL
req=$("${psqlq[@]}" <<SQL
set role authenticated;
select set_config('hag.test.uid','$u',false) \gset
select set_config('hag.test.proof','yes',false) \gset
select jsonb_build_object('batch_id','$b','baseline',public.hag_admin_gus_macker('snapshot','$e'),'records',jsonb_build_object('sponsors',jsonb_build_array(jsonb_build_object('id','$s','event_id','$e','name','Synthetic concurrency sponsor','kind','sponsor','state','confirmed','cash_cents',100,'in_kind_cents',0,'revision',0)),'invoices','[]'::jsonb,'payments','[]'::jsonb,'budget','[]'::jsonb),'expected_totals',jsonb_build_object('cash',100,'inKind',0,'unallocated',0,'invoice',0,'receipt',0,'outstanding',0,'unbilled',100,'datedDeposits',0,'planned',0,'paid',0));
SQL
)
hash=$("${psqlq[@]}" -v req="$req" <<SQL
set role authenticated;
select set_config('hag.test.uid','$u',false) \gset
select set_config('hag.test.proof','yes',false) \gset
select public.hag_admin_gm_import('prepare','$e',:'req'::jsonb)->>'request_hash';
SQL
)
"${psqlq[@]}" -c "select hag_private.gm_import_authorize('$e','$u','$b','$hash',300)" >/dev/null
# First session commits the batch inside an open transaction, holds its event lock.
(
 PGAPPNAME=gm-import-first "${psqlq[@]}" -v req="$req" <<SQL
begin;
set local role authenticated;
select set_config('hag.test.uid','$u',true) \gset
select set_config('hag.test.proof','yes',true) \gset
select public.hag_admin_gm_import('commit','$e',:'req'::jsonb||jsonb_build_object('confirmation','IMPORT APPROVED FINANCIAL RECORDS'))->>'state';
\! touch "$dir/import-first-ready"
select pg_sleep(3);
commit;
SQL
) >"$dir/import-first.out" & first=$!
for n in {1..100}; do [[ -f "$dir/import-first-ready" ]] && break; sleep .05; done
test -f "$dir/import-first-ready"
(
 PGAPPNAME=gm-import-second "${psqlq[@]}" -v req="$req" <<SQL
set role authenticated;
select set_config('hag.test.uid','$u',false) \gset
select set_config('hag.test.proof','yes',false) \gset
select public.hag_admin_gm_import('commit','$e',:'req'::jsonb||jsonb_build_object('confirmation','IMPORT APPROVED FINANCIAL RECORDS'))->>'replayed';
SQL
) >"$dir/import-second.out" & second=$!
# Verify actual overlapping sessions and a database lock wait, not sequential calls.
blocked=0
for n in {1..40}; do
 if [[ "$("${psqlq[@]}" -c "select count(*) from pg_stat_activity where application_name='gm-import-second' and wait_event_type='Lock'")" == 1 ]]; then blocked=1; break; fi
 sleep .05
done
wait "$first"; wait "$second"
test "$blocked" = 1
grep -x committed "$dir/import-first.out"; grep -x true "$dir/import-second.out"
counts=$("${psqlq[@]}" -c "select concat((select count(*) from hag_private.gm_sponsors where event_id='$e'),':',(select count(*) from hag_private.gm_audit where event_id='$e'),':',(select count(*) from hag_private.gm_import_receipts where event_id='$e'),':',(select case when enabled then 'enabled' else 'closed' end from hag_private.gm_import_gate where event_id='$e'))")
echo "Concurrent fixture summary: $counts"
test "$counts" = '1:1:1:closed'
# A separate batch based on the pre-commit snapshot must fail, even with a new ID.
if "${psqlq[@]}" -v VERBOSITY=verbose -v req="$req" >"$dir/import-stale.out" 2>&1 <<SQL
set role authenticated;
select set_config('hag.test.uid','$u',false) \gset
select set_config('hag.test.proof','yes',false) \gset
select public.hag_admin_gm_import('prepare','$e',jsonb_set(:'req'::jsonb,'{batch_id}',to_jsonb('00000000-0000-4000-8000-000000000993'::text)));
SQL
then echo 'FAIL: stale competing batch accepted';exit 1;fi
grep -F '40001: Ledger changed; repeat review' "$dir/import-stale.out"

echo 'PASS: independent concurrent sessions serialized on event lock; exact replay, one record, audit and receipt; gate consumed'
