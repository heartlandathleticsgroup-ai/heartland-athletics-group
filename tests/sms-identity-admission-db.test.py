"""Disposable local catalog only. Synthetic auth context, not hosted JWT proof."""
import pathlib, subprocess, time
DB="hag_sms_identity_admission_review"
base=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def q(s):return subprocess.check_output(base+["-c",s],text=True,timeout=15).strip()
def run(s):subprocess.run(base,input=s,text=True,check=True,timeout=20)
subprocess.run(["sudo","-u","postgres","createdb","-h","/var/run/postgresql","-T","hag_sms_catalog_review",DB],check=True,timeout=15)
user="00000000-0000-4000-8000-000000000111"
sid="00000000-0000-4000-8000-000000000112"
ticket="00000000-0000-4000-8000-000000000113"
# Simulated Auth SQL boundary only; the real existing administrator RPC is inspected read-only.
try:
    run(pathlib.Path("tests/sms-identity-admin-auth-fixture.sql").read_text())
    run(pathlib.Path("release/sms/identity-admission-candidate.sql").read_text())
    assert q("select has_function_privilege('authenticated','public.hag_sms_identity_consume(uuid)','execute')")=="f"
    assert q("select has_table_privilege('authenticated','hag_private.sms_identity_admission','SELECT,INSERT,UPDATE,DELETE')")=="f"
    q("grant execute on function public.hag_sms_identity_consume(uuid),hag_private.consume_sms_identity_admission(uuid) to authenticated")
    # Role names are CI-only and never connected to production.
    for lane in ["intake","dispatch"]:
        if q("select count(*) from pg_roles where rolname='hag_sms_"+lane+"_login'")=="0":
            q("create role hag_sms_"+lane+"_login nologin noinherit valid until '2000-01-01 UTC'")
    # Earlier concurrency suite intentionally leaves synthetic gates and quotas open.
    q("update hag_private.sms_enrollment_gate set enabled=false; update hag_private.sms_release_gate set enabled=false; update hag_private.campaign_channel_gate set enabled=false,provider_reviewed=false where channel='sms'; update hag_private.sms_budget_limits set daily_segments=0,monthly_segments=0")
    q("alter role hag_sms_inbound_login login valid until '"+q("select clock_timestamp()+interval '100 seconds'")+"'")
    q("insert into hag_private.sms_identity_admission(id,user_id,session_id,expires_at) values('"+ticket+"','"+user+"','"+sid+"',clock_timestamp()+interval '100 seconds')")
    def call(u=user,s=sid,aal="aal2"):
        return "set role authenticated; set fixture.uid='"+u+"'; set fixture.sid='"+s+"'; set fixture.aal='"+aal+"'; select public.hag_sms_identity_consume('"+ticket+"')"
    assert q(call(aal="aal1"))=="f"
    # Exact existing approved passkey path is allowed by the existing auth gate;
    # no new interpretation of AAL1 is introduced by this diagnostic.
    credential="00000000-0000-4000-8000-000000000114"
    q("insert into auth.webauthn_credentials values('"+credential+"','"+user+"'); insert into hag_private.hag_approved_passkeys values('"+credential+"','"+user+"',null); insert into hag_private.hag_verified_passkey_sessions values('"+sid+"','"+user+"','"+credential+"',clock_timestamp()); insert into auth.mfa_amr_claims values('"+sid+"','passkey')")
    def access(aal):
        return q(call(aal=aal).split("select public.hag_sms_identity_consume",1)[0]+"select hag_private.admin_session_state()")
    assert access("aal1")=="authorized"
    q("update hag_private.hag_approved_passkeys set revoked_at=clock_timestamp()")
    assert access("aal1")=="challenge"
    assert q(call(aal="aal1"))=="f"
    assert q(call(s=user))=="f"
    assert q(call(u=sid))=="f"
    q("update hag_private.hag_staff set active=false")
    assert q(call())=="f"
    q("update hag_private.hag_staff set active=true; update auth.mfa_factors set status='unverified'")
    assert q(call())=="f"
    q("update auth.mfa_factors set status='verified'; update auth.sessions set not_after=clock_timestamp()-interval '1 second'")
    assert q(call())=="f"
    q("update auth.sessions set not_after=clock_timestamp()+interval '1 hour'")
    q("update hag_private.sms_release_gate set enabled=true")
    assert q(call())=="f"
    q("update hag_private.sms_release_gate set enabled=false")
    q("update hag_private.sms_identity_admission set revoked_at=clock_timestamp()")
    assert q(call())=="f"
    q("update hag_private.sms_identity_admission set revoked_at=null,expires_at=clock_timestamp()+interval '1 second'")
    assert q(call())=="f"
    q("update hag_private.sms_identity_admission set expires_at=clock_timestamp()+interval '75 seconds'")
    a=subprocess.Popen(base+["-c","begin; set local application_name='identity_admission_race'; "+call()+"; select pg_sleep(1); commit;"],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    for _ in range(100):
        if q("select count(*) from pg_stat_activity where application_name='identity_admission_race' and wait_event='PgSleep'")=="1":break
        time.sleep(.03)
    else:raise AssertionError("admission race barrier not reached")
    assert q(call())=="f"
    out,err=a.communicate(timeout=10)
    assert a.returncode==0,err
    assert out.strip().splitlines()[0]=="t",repr(out)
    assert q("select count(*) from hag_private.sms_identity_admission where consumed_at is not null")=="1"
    assert q(call())=="f"
    print("PASS: disposable SQL admission denies unauthorized/session mismatch/expired/revoked/unsafe gate, concurrent replay single consumption, no raw grants")
finally:
    q("alter role hag_sms_inbound_login nologin valid until '2000-01-01 UTC'")
    subprocess.run(["sudo","-u","postgres","dropdb","-h","/var/run/postgresql",DB],check=True,timeout=15)
