#!/usr/bin/env python3
"""Disposable local catalog and readiness replay, no DSN or hosted credentials."""
import pathlib, subprocess, sys
db=sys.argv[1]
assert db in ("hag_sms_carrier_review",)
base=["sudo","-u","postgres","psql","-X","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",db]
def read(p): return pathlib.Path(p).read_text()
def run(s): subprocess.run(base,input=s,text=True,check=True,timeout=45)
run(read("release/sms/carrier-suppression-candidate.sql"))
run(read("release/sms/legacy-provider-block-candidate.sql"))
# Reuse baseline setup, then execute new suite in same transaction and roll back.
source=read("tests/sms-cycle-dispatch.test.sql").split("savepoint dispatch_baseline;",1)[0]
source=source.replace("where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00'","where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:15' and time '18:45'")
run(source+read("tests/sms-carrier-suppression.test.sql").replace("begin;\n-- Same","-- Same",1))
# These roles are absent from the catalog-only fixture; create NOLOGIN test roles only.
run("do $fixture$ begin if not exists(select 1 from pg_roles where rolname='hag_campaign_sms') then create role hag_campaign_sms nologin;end if;if not exists(select 1 from pg_roles where rolname='hag_campaign_receipts') then create role hag_campaign_receipts nologin;end if;end $fixture$;")
run(read("release/sms/final-transport-fence-candidate.sql"))
run(source+read("tests/sms-final-transport.test.sql"))
# Clone only the disposable empty catalog; no production DSN or data.
subprocess.run(["sudo","-u","postgres","createdb","-h","/var/run/postgresql","-T",db,"hag_sms_handoff_review"],check=True,timeout=15)
try:
    subprocess.run(["python3","tests/sms-transport-concurrency.test.py"],check=True,timeout=60)
finally:
    subprocess.run(["sudo","-u","postgres","dropdb","-h","/var/run/postgresql","hag_sms_handoff_review"],check=True,timeout=15)

# Separate actual connections: real driver adapter, then concurrency.
run(source+"\nupdate hag_private.sms_release_gate set enabled=true;\nupdate hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10;\ncommit;\n")
def query(sql): return subprocess.check_output(base+["-qAt","-c",sql],text=True,timeout=15).strip()
try:
    # These are CI-local synthetic roles, not any hosted credentials.
    query("grant execute on function hag_private.sms_carrier_stop_entry(text,text,text,timestamptz),hag_private.sms_cycle_inbound_event(text,text,text,text,text) to hag_sms_inbound; alter role hag_sms_inbound_login login valid until 'infinity'")
    subprocess.run(["node","tests/sms-carrier-real-driver.test.mjs"],check=True,timeout=25)
finally:
    query("alter role hag_sms_inbound_login nologin valid until '2000-01-01 UTC'; revoke execute on function hag_private.sms_carrier_stop_entry(text,text,text,timestamptz),hag_private.sms_cycle_inbound_event(text,text,text,text,text) from hag_sms_inbound")
assert query("select count(*) from hag_private.sms_carrier_stop_evidence")=="1"
assert query("select count(*) from hag_private.sms_provider_events where lower(message_sid)=lower('SM'||repeat('f',32))")=="1"
assert query("select held from hag_private.sms_carrier_health")=="t"
assert query("select count(*) from pg_stat_activity where usename='hag_sms_inbound_login'")=="0"
# Repeated event and ordinary inbound race, using a new destination without consent.
import time
event_sql="select hag_private.sms_carrier_record_stop('NO'||repeat('a',32),'SM'||repeat('c',32),'+12025550171','2026-01-01T00:00:00Z')"
first=subprocess.Popen(base+["-qAt","-c","begin; set local application_name='carrier_race'; "+event_sql+"; select pg_sleep(1.5); commit;"],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
for _ in range(50):
    if query("select count(*) from pg_stat_activity where application_name='carrier_race' and wait_event='PgSleep'")=="1":break
    time.sleep(.05)
else: raise AssertionError("carrier race barrier not reached")
assert query("select hag_private.sms_cycle_inbound('SM'||repeat('C',32),'+12025550171','stop',null,null)")=="t"
out,err=first.communicate(timeout=10)
assert first.returncode==0,err
assert out.strip().splitlines()[0]=="t"
assert query(event_sql)=="t"
assert query("select count(*) from hag_private.sms_provider_events where lower(message_sid)=lower('SM'||repeat('c',32))")=="1"
assert query("select count(*) from hag_private.sms_carrier_stop_evidence where event_id='NO'||repeat('a',32)")=="1"
print("PASS: real restricted HTTP recorder and concurrent Event Streams/webhook STOP cross-route replay")
