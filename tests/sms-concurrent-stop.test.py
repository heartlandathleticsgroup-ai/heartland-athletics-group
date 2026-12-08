#!/usr/bin/env python3
"""Disposable local PostgreSQL concurrency validation; never accepts a DSN."""
import pathlib, subprocess, time
BASE=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d","hag_sms_readiness"]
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
