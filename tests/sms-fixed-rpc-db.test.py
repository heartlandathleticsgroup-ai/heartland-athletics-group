"""Disposable local catalog; synthetic Data API identity, fixture HMAC keys and fake net queue only."""
import pathlib, subprocess, json, hashlib, hmac, time, uuid, sys
NATIVE='--native' in sys.argv
MACHINE_USER='00000000-0000-4000-8000-000000000151'
MACHINE_SESSION='00000000-0000-4000-8000-000000000152'
MACHINE_SIG='public.hag_sms_native_machine(text,text,uuid,bigint,text)' if NATIVE else 'public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'
DB="hag_sms_native_machine_review" if NATIVE else "hag_sms_fixed_rpc_review"
base=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def q(s):return subprocess.check_output(base+["-c",s],text=True,timeout=15).strip()
def run(s):subprocess.run(base,input=s,text=True,check=True,timeout=30)
def read(p):return pathlib.Path(p).read_text()
def lit(s):return "'"+str(s).replace("'","''")+"'"
def as_api(s,role="anon"):
    if NATIVE and "hag_sms_native_machine(" in s and role=="anon":
        role="authenticated"
        s="set fixture.uid="+lit(MACHINE_USER)+"; set fixture.sid="+lit(MACHINE_SESSION)+"; "+s
    return q("set session authorization authenticator; set role "+role+"; "+s)
subprocess.run(["sudo","-u","postgres","createdb","-h","/var/run/postgresql","-T","hag_sms_catalog_review",DB],check=True,timeout=15)
try:
    for role in ["authenticator","hag_campaign_sms","hag_campaign_sms_login","hag_sms_intake_login","hag_sms_dispatch_login"]:
        if q("select count(*) from pg_roles where rolname="+lit(role))=="0":
            q("create role "+role+" nologin noinherit"+(" valid until '2000-01-01 UTC'" if role.endswith("_login") else ""))
    q("grant anon,authenticated to authenticator")
    run(read("tests/sms-identity-admin-auth-fixture.sql"))
    run(read("release/sms/legacy-provider-block-candidate.sql"))
    run(read("release/sms/practical-ack-worker-candidate.sql"))
    run("""
create schema net;
create table net.http_request_queue(id bigint generated always as identity,url text,body jsonb,headers jsonb,timeout_milliseconds integer);
create table net._http_response(id bigint);
create function net.http_post(url text,body jsonb,headers jsonb,timeout_milliseconds integer) returns bigint language sql as $$insert into net.http_request_queue(url,body,headers,timeout_milliseconds) values($1,$2,$3,$4) returning id$$;
grant usage on schema net to public;
grant all on net.http_request_queue,net._http_response to public;
""")
    run(read("release/sms/practical-scheduler-candidate.sql"))
    run(read("tests/sms-practical-campaign-fixture.sql"))
    run(read("release/sms/practical-campaign-worker-candidate.sql"))
    run(read("release/sms/fixed-rpc-intake-acceptance.sql"))
    # Disposable stand-in for the managed Vault view, no real encryption proof.
    run("create schema vault; create table vault.decrypted_secrets(id uuid primary key,name text unique,decrypted_secret text); revoke all on schema vault from public,anon,authenticated; revoke all on vault.decrypted_secrets from public,anon,authenticated")
    run(read("release/sms/native-machine-candidate.sql" if NATIVE else "release/sms/fixed-rpc-machine-candidate.sql"))
    # All candidate runtime grants closed by default.
    for role in ["anon","authenticated","service_role"]:
        for f in ["public.hag_sms_fixed_intake(uuid,text,boolean,text,text[],text[],boolean,text,text)",MACHINE_SIG,"public.hag_sms_fixed_acceptance()","hag_private.sms_practical_take_rpc_core(uuid,text)","hag_private.sms_fixed_tick(text)"]:
            assert q("select has_function_privilege("+lit(role)+","+lit(f)+",'EXECUTE')")=="f",(role,f)
        assert q("select has_table_privilege("+lit(role)+","+lit('hag_private.sms_native_machine_lanes' if NATIVE else 'hag_private.sms_fixed_rpc_verifiers')+",'SELECT,INSERT,UPDATE,DELETE')")=="f"
    assert q("select hag_private.sms_fixed_tick('ack')")==""
    # Exact authenticated admin session only; simulate existing role lock state
    # within a rollback transaction so older disposable tests keep their fixture flags.
    q("grant execute on function public.hag_sms_fixed_acceptance(),hag_private.sms_fixed_acceptance() to authenticated")
    admin_context="set session authorization authenticator; set role authenticated; set fixture.uid='00000000-0000-4000-8000-000000000111'; set fixture.sid='00000000-0000-4000-8000-000000000112';"
    local_locks=";".join("alter role "+x+" nologin valid until '2000-01-01 UTC'" for x in ["hag_sms_intake_login","hag_sms_inbound_login","hag_sms_receipts_login","hag_sms_dispatch_login","hag_campaign_sms_login"])+";"
    def acceptance(aal,extra=""):return q("begin; "+local_locks+extra+admin_context+"set fixture.aal="+lit(aal)+"; select public.hag_sms_fixed_acceptance(); rollback;")
    assert acceptance("aal1")=="f"
    assert acceptance("aal2")=="t"
    assert acceptance("aal2","update hag_private.hag_staff set active=false;")=="f"
    assert acceptance("aal2","update hag_private.sms_budget_limits set daily_segments=1;")=="f"
    assert q("select count(*) from hag_private.hag_contact_methods")=="0"
    assert q("select count(*) from net.http_request_queue")=="0"
    # Activate only synthetic RPC grants and keys in the disposable DB.
    q("grant execute on function public.hag_sms_fixed_intake(uuid,text,boolean,text,text[],text[],boolean,text,text) to anon")
    q("grant execute on function "+MACHINE_SIG+" to "+("authenticated" if NATIVE else "anon"))
    def stage(id,dest,code,consent=True,adult=True):
        return "select public.hag_sms_fixed_intake("+",".join([lit(id),lit("Fixture"),str(adult).lower(),lit(dest),"array['basketball']","array['general']",str(consent).lower(),lit("hag-sports-v1"),lit(hashlib.sha256(code.encode()).hexdigest())])+")"
    i="00000000-0000-4000-8000-000000000101";d="+12025550131";code="abcdef1234567890abcdef12"
    assert as_api(stage(i,d,code))==""
    q("update hag_private.sms_fixed_rpc_gate set intake_enabled=true")
    assert as_api(stage(i,d,code))==""
    q("update hag_private.sms_enrollment_gate set enabled=true")
    assert as_api(stage(i,d,code,consent=False))==""
    assert as_api(stage(i,d,code,adult=False))==""
    expiry=as_api(stage(i,d,code));assert json.loads(expiry)["expiresAt"]
    assert as_api(stage(i,d,code))==expiry
    assert as_api(stage(i,d,"f"*24))==""
    assert q("select count(*) from hag_private.hag_contact_methods")=="0"
    assert q("select count(*) from hag_private.sms_join_pending")=="1"
    # Derive independent keys from synthetic provider secrets; no actual secret provisioning.
    keys={lane:hmac.new((("a" if lane in ("inbound","receipts") else "b")*32).encode(),("HAG fixed SMS RPC v1:"+lane).encode(),hashlib.sha256).digest() for lane in ("inbound","receipts","ack","campaign")}
    def machine_sql(lane,op,args,nonce=None,epoch=None,key=None,mac=None):
        nonce=nonce or str(uuid.uuid4());epoch=int(time.time()) if epoch is None else epoch
        payload=json.dumps(args,separators=(",",":"),ensure_ascii=False)
        if NATIVE:return "select public.hag_sms_native_machine("+",".join([lit(lane),lit(op),lit(nonce),str(epoch),lit(payload)])+")"
        proof=hmac.new(key or keys[lane],("\n".join(["hag-sms-rpc-v1",lane,op,nonce,str(epoch),payload])).encode(),hashlib.sha256).hexdigest() if mac is None else mac
        return "select public.hag_sms_fixed_machine("+",".join([lit(lane),lit(op),lit(nonce),str(epoch),lit(payload),lit(proof)])+")"
    join=["SM"+"1"*32,d,"join",code,None]
    assert as_api(machine_sql("inbound","inbound",join))==""
    if NATIVE:
        q("insert into auth.users values("+lit(MACHINE_USER)+",clock_timestamp(),false,null); insert into auth.sessions values("+lit(MACHINE_SESSION)+","+lit(MACHINE_USER)+",clock_timestamp(),clock_timestamp()+interval '1 hour')")
        for lane in keys:q("insert into hag_private.sms_native_machine_lanes values("+lit(lane)+","+lit(MACHINE_USER)+",true)")
        q("update hag_private.sms_fixed_rpc_gate set machine_enabled=true")
        call=machine_sql("inbound","inbound",join)
        assert q("set session authorization authenticator; set role authenticated; "+call)==""
        assert q("set session authorization authenticator; set role authenticated; set fixture.uid="+lit(MACHINE_USER)+"; set fixture.sid="+lit(str(uuid.uuid4()))+"; "+call)==""
        q("update hag_private.sms_native_machine_lanes set enabled=false where lane='inbound'");assert as_api(call)=="";q("update hag_private.sms_native_machine_lanes set enabled=true where lane='inbound'")
        q("insert into hag_private.hag_staff values("+lit(MACHINE_USER)+",true,'admin')");assert as_api(call)=="";q("delete from hag_private.hag_staff where user_id="+lit(MACHINE_USER))
        q("update auth.users set banned_until=now()+interval '1 day' where id="+lit(MACHINE_USER));assert as_api(call)=="";q("update auth.users set banned_until=null where id="+lit(MACHINE_USER))
        assert as_api(machine_sql("inbound","inbound",join,epoch=int(time.time())-60))==""
        assert as_api(machine_sql("receipts","inbound",join))==""
        assert q("select count(*) from hag_private.sms_native_machine_nonces")=="0"
        assert q("set session authorization authenticator; set role authenticated; set fixture.uid="+lit(MACHINE_USER)+"; set fixture.sid="+lit(MACHINE_SESSION)+"; select hag_private.admin_session_state()")=="denied"
    else:
        for lane,k in keys.items():
            ref=str(uuid.uuid4())
            q("insert into vault.decrypted_secrets values("+lit(ref)+","+lit("hag_sms_fixed_rpc_v1_"+lane)+","+lit(k.hex())+"); insert into hag_private.sms_fixed_rpc_verifiers values("+lit(lane)+","+lit(ref)+")")
        assert q("select has_schema_privilege('anon','vault','USAGE')")=="f"
        assert q("select has_table_privilege('anon','vault.decrypted_secrets','SELECT')")=="f"
        q("update hag_private.sms_fixed_rpc_gate set machine_enabled=true")
        q("update vault.decrypted_secrets set name='wrong-lane' where name='hag_sms_fixed_rpc_v1_inbound'")
        assert as_api(machine_sql("inbound","inbound",join))==""
        q("update vault.decrypted_secrets set name='hag_sms_fixed_rpc_v1_inbound' where name='wrong-lane'")
        assert as_api(machine_sql("inbound","inbound",join,mac="0"*64))==""
        assert as_api(machine_sql("inbound","inbound",join,epoch=int(time.time())-60))==""
        assert as_api(machine_sql("inbound","inbound",join,key=keys["receipts"]))==""
        assert as_api(machine_sql("receipts","inbound",join))==""
        assert q("select count(*) from hag_private.sms_fixed_rpc_nonces")=="0"
    replay=machine_sql("inbound","inbound",join)
    assert as_api(replay)=="true";assert as_api(replay)==""
    assert q("select count(*) from hag_private.hag_subscriptions where status='active'")=="1"
    assert q("select count(*) from hag_private.sms_confirmation_outbox where state='queued'")=="1"
    assert as_api(machine_sql("ack","ack-take",[]))==""
    if NATIVE:
        run(read("release/sms/manual-join-review-candidate.sql"))
        run(read("release/sms/owner-reconsent-candidate.sql"))
        assert q("select has_function_privilege('authenticated','public.hag_sms_owner_reconsent(text,uuid,bigint,uuid,text,text[],text[],boolean,boolean)','EXECUTE')")=="f"
        run(read("tests/sms-hosted-timezone-fixture.sql"))
        run(read("tests/sms-owner-reconsent-db.sql"))
    q("insert into hag_private.sms_jurisdiction_policy values('IL',time '08:00',time '19:00',array[1,2,3,4,5,6,7],now()+interval '1 day')")
    q("insert into hag_private.sms_recipient_timezone select id,z.name,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000111' from hag_private.hag_contact_methods cross join lateral (select name from pg_timezone_names where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:10' and time '18:50' order by abs(extract(epoch from ((clock_timestamp() at time zone name)::time-time '13:00'))),name limit 1) z")
    q("update hag_private.sms_practical_gate set enabled=true; update hag_private.sms_release_gate set enabled=true; update hag_private.sms_budget_limits set daily_segments=12,monthly_segments=12")
    assert q("select hag_private.sms_practical_scheduler_transport_safe()")=="f"
    assert q("select hag_private.sms_practical_scheduler_tick()")==""
    assert q("select hag_private.sms_fixed_tick('ack')")=="1"
    assert q("select hag_private.sms_fixed_tick('ack')")==""
    assert json.loads(q("select headers from net.http_request_queue"))=={"Content-Type":"application/json"}
    assert json.loads(q("select body from net.http_request_queue"))=={}
    assert q("select count(*) from hag_private.sms_practical_wakes")=="0"
    attempt=json.loads(as_api(machine_sql("ack","ack-take",[])))
    assert attempt["destination"]==d and attempt["lane"]=="legacy"
    assert as_api(machine_sql("ack","ack-take",[]))==""
    assert q("select sum(segments) from hag_private.sms_budget_reservations")=="2"
    sid="SM"+"2"*32
    assert as_api(machine_sql("ack","ack-finish",[attempt["ticket"],"accepted",sid,None]))=="true"
    assert as_api(machine_sql("receipts","receipt",[sid,d,"delivered",None]))=="true"
    assert q("select count(*) from hag_private.sms_delivery_state where status='delivered'")=="1"
    assert as_api(machine_sql("inbound","inbound",["SM"+"3"*32,d,"stop",None,None]))=="true"
    assert q("select count(*) from hag_private.hag_subscriptions where status='active'")=="0"
    # Independent approved marketing recipient, exact existing campaign plan and budget.
    d2="+12025550132";i2="00000000-0000-4000-8000-000000000102";c2="1234567890abcdef12345678"
    assert json.loads(as_api(stage(i2,d2,c2)))["expiresAt"]
    assert as_api(machine_sql("inbound","inbound",["SM"+"4"*32,d2,"join",c2,None]))=="true"
    q("insert into hag_private.sms_recipient_timezone select id,z.name,clock_timestamp(),'IL','00000000-0000-4000-8000-000000000111' from hag_private.hag_contact_methods cross join lateral (select name from pg_timezone_names where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:10' and time '18:50' order by abs(extract(epoch from ((clock_timestamp() at time zone name)::time-time '13:00'))),name limit 1) z where destination="+lit(d2))
    draft="00000000-0000-4000-8000-000000000201";plan="00000000-0000-4000-8000-000000000202";owner="00000000-0000-4000-8000-000000000211";body="Synthetic approved announcement.";target='[{"sport":null,"update":"general"}]'
    q("insert into hag_private.sport_announcement_drafts(id,channel,subject,body,targets,created_by,updated_by) values("+",".join(map(lit,[draft,"sms","Fixture campaign",body,target,owner,owner]))+")")
    q("insert into hag_private.sport_campaign_plans(id,channel,targets) values("+",".join(map(lit,[plan,"sms",target]))+")")
    q("insert into hag_private.sport_campaign_reviews(id,draft_id,draft_revision,reviewed_by,approved_by,approved_at,state) values("+",".join([lit(plan),lit(draft),"1",lit(owner),lit(owner),"clock_timestamp()","'approved'"])+")")
    q("insert into hag_private.sport_campaign_plan_recipients select "+lit(plan)+",p.method_id,p.revision from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id where m.destination="+lit(d2))
    q("insert into hag_private.campaign_send_authorization values("+lit(plan)+",'sms',true,clock_timestamp()+interval '1 hour',10)")
    ct=q("insert into hag_private.campaign_delivery_queue(review_id,method_id,revision,channel,subject,body,expires_at) select "+lit(plan)+",p.method_id,p.revision,'sms','',"+lit(body)+",clock_timestamp()+interval '1 hour' from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id where m.destination="+lit(d2)+" returning ticket")
    q("update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='sms'")
    assert q("select hag_private.sms_fixed_tick('campaign')")=="2"
    assert json.loads(q("select headers from net.http_request_queue where id=2"))=={"Content-Type":"application/json"}
    assert json.loads(as_api(machine_sql("campaign","campaign-take",[])))==ct
    assert as_api(machine_sql("campaign","campaign-take",[]))==""
    assert as_api(machine_sql("ack","ack-finish",[ct,"accepted",sid,None]))=="false"
    # Rollback only the independent synthetic revoked-approval denial.
    blocked=machine_sql("campaign","campaign-start",[ct])
    assert q("begin; update hag_private.campaign_send_authorization set authorized=false; set session authorization authenticator; set role "+("authenticated; set fixture.uid="+lit(MACHINE_USER)+"; set fixture.sid="+lit(MACHINE_SESSION) if NATIVE else "anon")+"; "+blocked+"; rollback;")==""
    rendered=json.loads(as_api(machine_sql("campaign","campaign-start",[ct])))
    assert rendered["body"]=="Heartland Athletics Group: "+body+" Reply STOP to opt out. HELP for help."
    assert as_api(machine_sql("campaign","campaign-start",[ct]))==""
    assert q("select sum(units) from hag_private.campaign_unit_reservations where channel='sms'")=="10"
    assert as_api(machine_sql("campaign","campaign-finish",[ct,"provider-blocked",None,"30630"]))=="true"
    assert q("select error_code from hag_private.sms_practical_campaign_attempts")=="30630"
    assert q("select count(*) from hag_private.hag_subscriptions where status='active'")=="0"
    assert q("select sum(segments) from hag_private.sms_budget_reservations")=="2"
    assert q("select sum(units) from hag_private.campaign_unit_reservations where channel='sms'")=="10"
    q("update hag_private.sms_fixed_rpc_gate set machine_enabled=false,intake_enabled=false")
    assert q("select hag_private.sms_fixed_tick('ack')")==""
    assert as_api(machine_sql("inbound","inbound",["SM"+"5"*32,d,"stop",None,None]))==""
    print("PASS: "+("native Auth allowlist/session/revocation" if NATIVE else "fixed HMAC identity")+", admin-only acceptance, hashed JOIN, replay/lane denial, empty wake, ack/receipt/STOP, campaign quota and provider-block handling")
finally:
    subprocess.run(["sudo","-u","postgres","dropdb","-h","/var/run/postgresql",DB],check=True,timeout=15)
