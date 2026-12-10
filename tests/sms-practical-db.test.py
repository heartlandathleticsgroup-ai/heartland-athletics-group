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
create table net.http_request_queue(id bigint generated always as identity,url text,body jsonb,headers jsonb,timeout_milliseconds integer);
create table net._http_response(id bigint);
create function net.http_post(url text,body jsonb,headers jsonb,timeout_milliseconds integer) returns bigint language sql as $$insert into net.http_request_queue(url,body,headers,timeout_milliseconds) values($1,$2,$3,$4) returning id$$;
""")
    run(read("release/sms/practical-scheduler-candidate.sql"))
    assert q("select hag_private.sms_practical_scheduler_tick()")=="" 
    assert q("select count(*) from net.http_request_queue")=="0"
    assert q("select has_function_privilege('hag_sms_dispatch','hag_private.sms_practical_take(uuid,text)','EXECUTE')")=="f"
    assert q("select has_table_privilege('hag_sms_dispatch','hag_private.sms_practical_wakes','SELECT')")=="f"
    if q("select count(*) from pg_roles where rolname='hag_sms_dispatch_login'")=="0":q("create role hag_sms_dispatch_login nologin noinherit valid until '2000-01-01 UTC'")
    q("grant hag_sms_dispatch to hag_sms_dispatch_login; grant execute on function hag_private.sms_practical_take(uuid,text),hag_private.sms_practical_finish(uuid,text,text,text) to hag_sms_dispatch")
    q("update hag_private.sms_enrollment_gate set enabled=true")
    q("select hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000101','Fixture',true,'+12025550131',array['basketball'],array['general'],true,'hag-sports-v1',encode(extensions.digest('1234567890abcdef12345678','sha256'),'hex'))")
    q("select hag_private.sms_inbound_event('SM'||repeat('2',32),'+12025550131','join','1234567890abcdef12345678',null)")
    q("insert into hag_private.sms_jurisdiction_policy values('IL',time '08:00',time '19:00',array[1,2,3,4,5,6,7],now()+interval '1 day')")
    q("insert into hag_private.sms_recipient_timezone select id,z.name,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000111' from hag_private.hag_contact_methods cross join lateral (select name from pg_timezone_names where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:10' and time '18:50' order by abs(extract(epoch from ((clock_timestamp() at time zone name)::time-time '13:00'))),name limit 1) z")
    q("update hag_private.sms_practical_gate set enabled=true; update hag_private.sms_release_gate set enabled=true; update hag_private.sms_budget_limits set daily_segments=2,monthly_segments=2")
    # Provider-managed PUBLIC queue ACLs must prevent any network wake.
    q("grant usage on schema net to public; grant select,insert on net.http_request_queue to public")
    assert q("select hag_private.sms_practical_scheduler_transport_safe()")=="f"
    assert q("select hag_private.sms_practical_scheduler_tick()")==""
    assert q("select count(*) from hag_private.sms_practical_wakes")=="0"
    q("revoke select,insert on net.http_request_queue from public; revoke usage on schema net from public")
    assert q("select hag_private.sms_practical_scheduler_transport_safe()")=="t"
    assert q("select hag_private.sms_practical_scheduler_tick()")=="1"
    assert q("select hag_private.sms_practical_scheduler_tick()")==""
    h=json.loads(q("select headers from net.http_request_queue"))
    assert q("select url from net.http_request_queue").endswith("/hag-sms-ack-worker")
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
    # Separate synthetic subscriber and SMS campaign; same shared ledger.
    q("select hag_private.sms_intake_stage('00000000-0000-4000-8000-000000000102','Fixture Two',true,'+12025550132',array['basketball'],array['general'],true,'hag-sports-v1',encode(extensions.digest('abcdef1234567890abcdef12','sha256'),'hex'))")
    q("select hag_private.sms_inbound_event('SM'||repeat('3',32),'+12025550132','join','abcdef1234567890abcdef12',null)")
    q("insert into hag_private.sms_recipient_timezone select id,z.name,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000111' from hag_private.hag_contact_methods cross join lateral (select name from pg_timezone_names where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:10' and time '18:50' order by abs(extract(epoch from ((clock_timestamp() at time zone name)::time-time '13:00'))),name limit 1) z where destination='+12025550132'")
    if q("select count(*) from pg_roles where rolname='hag_campaign_sms'")=="0":q("create role hag_campaign_sms nologin")
    if q("select count(*) from pg_roles where rolname='hag_campaign_sms_login'")=="0":q("create role hag_campaign_sms_login nologin noinherit valid until '2000-01-01 UTC'")
    q("grant hag_campaign_sms to hag_campaign_sms_login; grant usage on schema hag_private to hag_campaign_sms")
    run(read("tests/sms-practical-campaign-fixture.sql"))
    run(read("release/sms/practical-campaign-worker-candidate.sql"))
    assert q("select has_function_privilege('hag_campaign_sms','hag_private.sms_practical_campaign_start(uuid)','execute')")=="f"
    q("grant execute on function hag_private.sms_practical_campaign_take(uuid,text),hag_private.sms_practical_campaign_start(uuid),hag_private.sms_practical_campaign_finish(uuid,text,text,text) to hag_campaign_sms")
    q("update hag_private.sms_budget_limits set daily_segments=12,monthly_segments=12; update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='sms'")
    draft="00000000-0000-4000-8000-000000000201"
    plan="00000000-0000-4000-8000-000000000202"
    owner="00000000-0000-4000-8000-000000000211"
    body="Synthetic approved announcement."
    target='[{"sport":null,"update":"general"}]'
    q("insert into hag_private.sport_announcement_drafts(id,channel,subject,body,targets,created_by,updated_by) values('"+draft+"','sms','Fixture campaign','"+body+"','"+target+"','"+owner+"','"+owner+"')")
    q("insert into hag_private.sport_campaign_plans(id,channel,targets) values('"+plan+"','sms','"+target+"')")
    q("insert into hag_private.sport_campaign_reviews(id,draft_id,draft_revision,reviewed_by,approved_by,approved_at,state) values('"+plan+"','"+draft+"',1,'"+owner+"','"+owner+"',clock_timestamp(),'approved')")
    q("insert into hag_private.sport_campaign_plan_recipients select '"+plan+"',p.method_id,p.revision from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id where m.destination='+12025550132'")
    q("insert into hag_private.campaign_send_authorization values('"+plan+"','sms',true,clock_timestamp()+interval '1 hour',10)")
    ct=q("insert into hag_private.campaign_delivery_queue(review_id,method_id,revision,channel,subject,body,expires_at) select '"+plan+"',p.method_id,p.revision,'sms','','"+body+"',clock_timestamp()+interval '1 hour' from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id where m.destination='+12025550132' returning ticket")
    q("grant usage on schema net to public; grant select on net._http_response to public")
    assert q("select hag_private.sms_practical_campaign_tick()")==""
    q("revoke select on net._http_response from public; revoke usage on schema net from public")
    assert q("select hag_private.sms_practical_campaign_tick()")=="2"
    ch=json.loads(q("select headers from net.http_request_queue where id=2"))
    def ccall(s):return q("set session authorization hag_campaign_sms_login; set role hag_campaign_sms; "+s)
    ctake="select hag_private.sms_practical_campaign_take('"+ch["x-hag-sms-wake"]+"','"+ch["x-hag-sms-proof"]+"')"
    assert ccall("select hag_private.sms_practical_campaign_take('"+h["x-hag-sms-wake"]+"','"+h["x-hag-sms-proof"]+"')")==""
    assert ccall(ctake)==ct
    assert ccall(ctake)==""
    assert ccall("select hag_private.sms_practical_campaign_finish('"+ct+"','accepted','SM"+("b"*32)+"',null)")=="f"
    # A revoked approval is denied without spending the budget, then fixture
    # reapproval tests exact start. No production authorization is reset.
    start="select hag_private.sms_practical_campaign_start('"+ct+"')"
    # Roll back only this independent denial scenario in disposable CI.
    assert q("begin; update hag_private.campaign_send_authorization set authorized=false; set session authorization hag_campaign_sms_login; set role hag_campaign_sms; "+start+"; rollback;")==""
    rendered=json.loads(ccall(start))
    assert rendered["body"]=="Heartland Athletics Group: "+body+" Reply STOP to opt out. HELP for help."
    assert ccall(start)==""
    assert q("select sum(units) from hag_private.campaign_unit_reservations where channel='sms'")=="10"
    assert ccall("select hag_private.sms_practical_campaign_finish('"+ct+"','provider-blocked',null,'21610')")=="t"
    assert q("select error_code from hag_private.sms_practical_campaign_attempts")=="21610"
    assert q("select count(*) from hag_private.hag_subscriptions where status='active'")=="0"
    assert q("select sum(units) from hag_private.campaign_unit_reservations where channel='sms'")=="10"
    print("PASS: actual hosted SMS campaign claim/start/final authorization functions; separate wake, revoked approval denial, rendered body, shared quota and raw provider block")
    q("update hag_private.sms_practical_gate set enabled=false")
    assert q("select hag_private.sms_practical_scheduler_tick()")==""
    print("PASS: native scheduler gate, hashed one-use wake, exact restricted role, actual legacy claim/start/budget, raw 30630 suppression and durable reservation; fake pg_net only")
finally:
    q("revoke execute on function hag_private.sms_practical_take(uuid,text),hag_private.sms_practical_finish(uuid,text,text,text) from hag_sms_dispatch")
    subprocess.run(["sudo","-u","postgres","dropdb","-h","/var/run/postgresql",DB],check=True,timeout=15)
