#!/usr/bin/env bash
# Only called by the existing disposable PostgreSQL CI job. No provider or remote connection.
set -euo pipefail
sock="${1:?disposable Unix socket required}"
[[ "$sock" == /tmp/hag-launch-model-* && -d "$sock" ]] || exit 2
db() { psql -X -qAt -U postgres -v ON_ERROR_STOP=1 -h "$sock" -d "$1" "${@:2}"; }
setup() {
  createdb -U postgres -h "$sock" "$1"
  db "$1" -v concurrency_setup=1 -f tests/sms-bounded-pilot-integration-fixture.sql >/dev/null
}
claim() {
  db "$1" <<'SQL'
set session authorization authenticator;
set role authenticated;
set fixture.uid='00000000-0000-4000-8000-000000000011';
set fixture.sid='00000000-0000-4000-8000-000000000012';
select coalesce(public.hag_sms_native_machine('ack','ack-take',gen_random_uuid(),extract(epoch from clock_timestamp())::bigint,'[]')->>'ticket','DENIED');
SQL
}
setup launch_race
pids=()
for i in {1..8}; do
  claim launch_race >"$sock/claim-$i" & pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
[[ "$(grep -hEc '^[0-9a-f-]{36}$' "$sock"/claim-* | awk '{s+=$1} END{print s}')" == 1 ]]
[[ "$(grep -hEc '^DENIED$' "$sock"/claim-* | awk '{s+=$1} END{print s}')" == 7 ]]
[[ "$(db launch_race -c "select (select count(*) from hag_private.sms_practical_attempts)=1 and (select count(*) from hag_private.sms_cycle_budget_reservations where segments=2)=1 and (select count(*) from hag_private.sms_confirmation_outbox where state='queued')=2")" == t ]]
echo 'PASS: eight native-machine claims, one ticket and reservation, seven denials, competing queue untouched'
setup launch_stop_race
PGAPPNAME=hag-stop-holder db launch_stop_race >"$sock/stop-holder" <<'SQL' &
begin;
select pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:+12175550123',0));
update hag_private.hag_suppressions set active=true where reason='stop';
do $$declare deadline timestamptz:=clock_timestamp()+interval '15 seconds';begin
 loop
  perform pg_stat_clear_snapshot();
  exit when exists(select 1 from pg_locks l join pg_stat_activity a on a.pid=l.pid where a.application_name='hag-stop-claim' and l.locktype='advisory' and not l.granted);
  if clock_timestamp()>=deadline then raise exception 'No concurrent claimant observed waiting for recipient lock';end if;
  perform pg_sleep(0.05);
 end loop;
end$$;
commit;
SQL
holder=$!
ready=false
for i in {1..100}; do
  if [[ "$(db launch_stop_race -c "select exists(select 1 from pg_locks l join pg_stat_activity a on a.pid=l.pid where a.application_name='hag-stop-holder' and l.locktype='advisory' and l.granted)")" == t ]]; then ready=true;break;fi
  sleep 0.05
done
[[ "$ready" == true ]]
PGAPPNAME=hag-stop-claim claim launch_stop_race >"$sock/stop-claim" &
claimant=$!
wait "$holder"
wait "$claimant"
[[ "$(cat "$sock/stop-claim")" == DENIED ]]
[[ "$(db launch_stop_race -c "select exists(select 1 from hag_private.hag_suppressions where active and reason='stop') and not exists(select 1 from hag_private.sms_practical_attempts) and not exists(select 1 from hag_private.sms_cycle_budget_reservations)")" == t ]]
echo 'PASS: observed competing claim wait on recipient lock; committed STOP projection prevented ticket and reservation (synthetic projection, not full webhook)'

# Exercise status, cancellation and shared budget races in a separate temporary cluster.
python3 -I tests/sms-order-recovery-races.py
