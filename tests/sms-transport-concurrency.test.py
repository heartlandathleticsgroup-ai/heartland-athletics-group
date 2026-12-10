"""Local synthetic DB only, actual concurrent PostgreSQL connections."""
import pathlib, subprocess, time
base=["sudo","-u","postgres","psql","-X","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d","hag_sms_handoff_review"]
def read(p): return pathlib.Path(p).read_text()
def run(s): subprocess.run(base,input=s,text=True,check=True,timeout=20)
def query(s): return subprocess.check_output(base+["-qAt","-c",s],text=True,timeout=10).strip()
source=read("tests/sms-cycle-dispatch.test.sql").split("savepoint dispatch_baseline;",1)[0]
source=source.replace("where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00'","where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:15' and time '18:45'")
setup=read("tests/sms-final-transport.test.sql").split(" if not hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body)",1)[0]
run(source+setup+"\nend$test$;\ncommit;\n")
consume="select hag_private.sms_transport_consume('cycle',(select ticket from hag_private.sms_cycle_ack),'+12025550141','Synthetic cycle acknowledgment')"
def spawn(name,sql):
    return subprocess.Popen(base+["-qAt","-c","set application_name='"+name+"'; set lock_timeout='8s'; "+sql],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
def wait(name,event):
    for _ in range(100):
        if query("select count(*) from pg_stat_activity where application_name='"+name+"' and "+event)=="1": return
        time.sleep(.03)
    raise AssertionError("barrier not reached: "+name)
def finish(p):
    out,err=p.communicate(timeout=12)
    assert p.returncode==0,err
    return out.strip().splitlines()
def refresh():
    # Only synthetic fixture reset; never a production rollback or retry.
    query("delete from hag_private.sms_transport_handoffs; update hag_private.sms_cycle_ack set started_at=clock_timestamp(); update hag_private.sms_coverage_review set covered_through=clock_timestamp()-interval '1 second', observed_at=clock_timestamp(), recorded_at=clock_timestamp()")
refresh()
a=spawn("handoff_first","begin; "+consume+"; select pg_sleep(0.7); commit;")
wait("handoff_first","wait_event='PgSleep'")
b=spawn("handoff_second",consume)
assert finish(a)[0]=="t"
assert finish(b)==["f"]
assert query("select count(*) from hag_private.sms_transport_handoffs")=="1"
# Expiry during a blocked payload-review row lock must be checked after wait.
refresh()
query("update hag_private.sms_cycle_ack set started_at=clock_timestamp()-interval '4 seconds'")
a=spawn("payload_lock","begin; select 1 from hag_private.sms_transport_payload_review for update; select pg_sleep(1.6); commit;")
wait("payload_lock","wait_event='PgSleep'")
b=spawn("expiry_waiter",consume)
wait("expiry_waiter","wait_event_type='Lock'")
finish(a)
assert finish(b)==["f"]
assert query("select count(*) from hag_private.sms_transport_handoffs")=="0"
# STOP committed under the destination lock before the handoff obtains it.
refresh()
a=spawn("stop_first","begin; select hag_private.sms_cycle_inbound('SM'||repeat('8',32),'+12025550141','stop',null,null); select pg_sleep(0.7); commit;")
wait("stop_first","wait_event='PgSleep'")
b=spawn("stop_waiter",consume)
assert finish(a)[0]=="t"
assert finish(b)==["f"]
assert query("select count(*) from hag_private.sms_transport_handoffs")=="0"
assert query("select count(*) from hag_private.sms_cycle_budget_reservations")=="1"
print("PASS: concurrent single-use handoff, expiry during lock wait, STOP-before-handoff denial, reservation preserved")
