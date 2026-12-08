"""Disposable PostgreSQL catalog and fake pg_net, no external requests."""
import pathlib, subprocess, json
DB="hag_sms_practical_review"
base=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def q(s):return subprocess.check_output(base+["-c",s],text=True,timeout=15).strip()
def run(s):subprocess.run(base,input=s,text=True,check=True,timeout=20)
def read(p):return pathlib.Path(p).read_text()
subprocess.run(["sudo","-u","postgres","createdb","-h","/var/run/postgresql","-T","hag_sms_catalog_review",DB],check=True,timeout=15)
try:
    run(read("release/sms/legacy-provider-block-candidate.sql"))
    run(read("release/sms/practical-ack-worker-candidate.sql"))
    run("""
create schema net;
create table net.fixture_requests(id bigint generated always as identity,url text,body jsonb,headers jsonb,timeout_milliseconds integer);
create function net.http_post(url text,body jsonb,headers jsonb,timeout_milliseconds integer) returns bigint language sql as $$insert into net.fixture_requests(url,body,headers,timeout_milliseconds) values($1,$2,$3,$4) returning id$$;
""")
    run(read("release/sms/practical-scheduler-candidate.sql"))
    assert q("select hag_private.sms_practical_scheduler_tick()")=="" 
    assert q("select count(*) from net.fixture_requests")=="0"
    assert q("select has_function_privilege('hag_sms_dispatch','hag_private.sms_practical_take(uuid,text)','EXECUTE')")=="f"
    assert q("select has_table_privilege('hag_sms_dispatch','hag_private.sms_practical_wakes','SELECT')")=="f"
    if q("select count(*) from pg_roles where rolname='hag_sms_dispatch_login'")=="0":q("create role hag_sms_dispatch_login nologin noinherit valid until '2000-01-01 UTC'")
    q("grant hag_sms_dispatch to hag_sms_dispatch_login; grant execute on function hag_private.sms_practical_take(uuid,text),hag_private.sms_practical_finish(uuid,text,text,text) to hag_sms_dispatch")
    q("update hag_private.sms_enrollment_gate set enabled=true")
    q("select hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000101','Fixture',true,'+12025550131',array['basketball'],array['general'],true,'hag-sports-v1',encode(extensions.digest('1234567890abcdef12345678','sha256'),'hex'))")
    q("select hag_private.sms_inbound_event('SM'||repeat('2',32),'+12025550131','join','1234567890abcdef12345678',null)")
    q("insert into hag_private.sms_jurisdiction_policy values('IL',time '08:00',time '19:00',array[1,2,3,4,5,6,7],now()+interval '1 day')")
    q("insert into hag_private.sms_recipient_timezone select id,z.name,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000111' from hag_private.hag_contact_methods cross join lateral (select name from pg_timezone_names where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00' order by name limit 1) z")
    q("update hag_private.sms_practical_gate set enabled=true; update hag_private.sms_release_gate set enabled=true; update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2")
    assert q("select hag_private.sms_practical_scheduler_tick()")=="1"
    assert q("select hag_private.sms_practical_scheduler_tick()")==""
    h=json.loads(q("select headers from net.fixture_requests"))
    assert q("select url from net.fixture_requests").endswith("/hag-sms-ack-worker")
    def call(s):return q("set session authorization hag_sms_dispatch_login; set role hag_sms_dispatch; "+s)
    take="select hag_private.sms_practical_take('"+h["x-hag-sms-wake"]+"','"+h["x-hag-sms-proof"]+"')"
    assert call("select hag_private.sms_practical_take('"+h["x-hag-sms-wake"]+"','"+("0"*64)+"')")==""
    j=json.loads(call(take));assert j["lane"]=="legacy" and j["destination"]=="+12025550131"
    assert call(take)==""
    assert q("select sum(segments) from hag_private.sms_budget_reservations")=="2"
    ticket=j["ticket"]
    assert call("select hag_private.sms_practical_finish('"+ticket+"','provider-blocked',null,'30630')")=="t"
    assert q("select error_code from hag_private.sms_practical_attempts")=="30630"
    assert q("select count(*) from hag_private.hag_suppressions where active and reason='stop'")=="1"
    assert q("select count(*) from hag_private.hag_subscriptions where status='active'")=="0"
    assert q("select sum(segments) from hag_private.sms_budget_reservations")=="2"
    q("update hag_private.sms_practical_gate set enabled=false")
    assert q("select hag_private.sms_practical_scheduler_tick()")==""
    print("PASS: native scheduler gate, hashed one-use wake, exact restricted role, actual legacy claim/start/budget, raw 30630 suppression and durable reservation; fake pg_net only")
finally:
    q("revoke execute on function hag_private.sms_practical_take(uuid,text),hag_private.sms_practical_finish(uuid,text,text,text) from hag_sms_dispatch")
    subprocess.run(["sudo","-u","postgres","dropdb","-h","/var/run/postgresql",DB],check=True,timeout=15)
