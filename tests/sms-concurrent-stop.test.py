#!/usr/bin/env python3
"""Disposable local PostgreSQL concurrency validation; never accepts a DSN."""
import pathlib, subprocess, time, sys
DB=sys.argv[1] if len(sys.argv)==2 else "hag_sms_readiness"
assert DB in ("hag_sms_readiness","hag_sms_catalog_review")
BASE=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def query(sql):
    return subprocess.check_output(BASE+["-c",sql],text=True,timeout=12).strip()
def spawn(sql):
    return subprocess.Popen(BASE+["-c",sql],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
def result(p):
    out,err=p.communicate(timeout=15)
    if p.returncode: raise RuntimeError(err)
    return out.strip().splitlines()
# Reuse the same tested fixture setup, commit only in the disposable CI database.
source=pathlib.Path("tests/sms-cycle-dispatch.test.sql").read_text()
prefix=source.split("savepoint dispatch_baseline;",1)[0]
assert "savepoint dispatch_baseline;" in source
prefix=prefix.replace("where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00'", "where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:15' and time '18:45'")
subprocess.run(BASE,input=prefix+"\nupdate hag_private.sms_release_gate set enabled=true;\nupdate hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2;\ncommit;\n",text=True,check=True,timeout=15)
ticket=query("select hag_private.sms_cycle_claim(cycle_id) from hag_private.sms_cycle_ack")
assert len(ticket)==36
# First session holds the destination lock after STOP; second must wait and deny.
stop=spawn("begin; set local application_name='hag_sms_race_stop'; select hag_private.sms_cycle_inbound('SM'||repeat('8',32),'+12025550141','stop',null,null); select pg_sleep(2); commit;")
for _ in range(40):
    if query("select count(*) from pg_stat_activity where application_name='hag_sms_race_stop' and wait_event='PgSleep'")=="1": break
    time.sleep(.05)
else: raise AssertionError("STOP session never reached barrier")
start=spawn("select hag_private.sms_cycle_start('"+ticket+"')")
assert result(start)==["f"]
result(stop)
assert query("select state from hag_private.sms_cycle_ack where ticket='"+ticket+"'")=="cancelled"
assert query("select count(*) from hag_private.sms_cycle_budget_reservations")== "0"
print("PASS: two concurrent PostgreSQL transactions, committed STOP fences waiting dispatch start")

# Second reviewed consent cycle on the same synthetic destination; old cancelled
# acknowledgment and STOP evidence remain retained. No send occurs.
query("select hag_private.sms_cycle_inbound('SM'||repeat('9',32),'+12025550141','start',null,null)")
query("""insert into hag_private.sms_cycle_review(id,method_id,revision,blocked_at,unblocked_at,reviewer,expires_at,evidence_ref)
select '00000000-0000-4000-8000-000000000299',m.id,p.revision,b.blocked_at,b.provider_unblocked_at,'00000000-0000-4000-8000-000000000211',clock_timestamp()+interval '10 minutes','synthetic-concurrent-review'
from hag_private.hag_contact_methods m join hag_private.sport_preferences p on p.method_id=m.id join hag_private.sms_provider_blocks b on b.destination=m.destination where m.destination='+12025550141'""")
assert query("select hag_private.sms_cycle_stage('00000000-0000-4000-8000-000000000299','00000000-0000-4000-8000-000000000298','+12025550141',true,true,'hag-sports-v1',array['basketball'],array['general'],encode(extensions.digest('aabbccddeeff001122334455','sha256'),'hex'))")=="t"
assert query("select hag_private.sms_cycle_inbound('SM'||repeat('7',32),'+12025550141','join','aabbccddeeff001122334455',null)")=="t"
ticket=query("select hag_private.sms_cycle_claim(cycle_id) from hag_private.sms_cycle_ack where state='queued'")
assert len(ticket)==36
first=spawn("begin; set local application_name='hag_sms_race_start'; select hag_private.sms_cycle_start('"+ticket+"'); select pg_sleep(2); commit;")
for _ in range(40):
    if query("select count(*) from pg_stat_activity where application_name='hag_sms_race_start' and wait_event='PgSleep'")=="1": break
    time.sleep(.05)
else: raise AssertionError("start session never reached barrier")
second=spawn("select hag_private.sms_cycle_start('"+ticket+"')")
assert result(second)==["f"]
assert result(first)[0]=="t"
assert query("select count(*) from hag_private.sms_cycle_budget_reservations where ticket='"+ticket+"' and segments=2")=="1"
assert query("select hag_private.sms_cycle_finish('"+ticket+"','accepted','SM'||repeat('f',32))")=="t"
receipt_sql="select hag_private.sms_cycle_receipt_route('SM'||repeat('f',32),'+12025550141','delivered',null)"
first=spawn("begin; set local application_name='hag_sms_race_receipt'; "+receipt_sql+"; select pg_sleep(2); commit;")
for _ in range(40):
    if query("select count(*) from pg_stat_activity where application_name='hag_sms_race_receipt' and wait_event='PgSleep'")=="1": break
    time.sleep(.05)
else: raise AssertionError("receipt session never reached barrier")
second=spawn(receipt_sql)
assert result(second)==["t"]
assert result(first)[0]=="t"
assert query("select count(*) from hag_private.sms_cycle_ack_receipts where provider_sid='SM'||repeat('f',32) and status='delivered'")=="1"
assert query("select count(*) from hag_private.sms_cycle_ack")=="2"
print("PASS: concurrent duplicate start reserves one budget; concurrent duplicate receipt stores one event; prior cycle history retained")
