#!/usr/bin/env python3
"""Owner-local sequential restricted connectivity checks; no provisioning or secret upload."""
import argparse
import datetime as dt
import importlib.util
from pathlib import Path
import secrets
import sys

ROOT=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("hag_helpers",ROOT/"private-runtime-setup.py")
h=importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
ROLES={
 "hag_sms_inbound":["sms_inbound_event(text,text,text,text,text)"],
 "hag_sms_dispatch":["sms_finish_reconcile(uuid,text,text)","sms_quiet_start(uuid)","sms_worker_claim(uuid,bigint)"],
 "hag_sms_receipts":["sms_receive_receipt(text,text,text,text)"],
 "hag_campaign_email":["campaign_runtime_email_authorize(uuid,bigint,text,text,text)","campaign_runtime_email_claim(uuid,bigint)","campaign_runtime_email_finish(uuid,text,text)","campaign_runtime_email_generation()","campaign_runtime_email_prepare(uuid,uuid,bigint,uuid,text,bigint)","campaign_runtime_email_ready()"],
 "hag_campaign_sms":["campaign_runtime_sms_authorize(uuid,text,text)","campaign_runtime_sms_claim(uuid,bigint)","campaign_runtime_sms_finish(uuid,text,text)","campaign_runtime_sms_ready()","campaign_runtime_sms_start(uuid,uuid,bigint,uuid,text,text)"],
 "hag_campaign_receipts":["campaign_runtime_receipts_record(text,text,text,text)"],
 "hag_campaign_broker":["campaign_runtime_broker_read(uuid,bigint)"],
}
AUDITS={
 "sms-disabled-postflight.sql":"PASS: disabled SMS gates, zero budget, exact private capabilities, NOLOGIN identities and forced RLS",
 "campaign-disabled-postflight.sql":"PASS: campaign gates disabled, zero limits, empty queues and sender review, forced RLS, no runtime access",
 "campaign-final-send-postflight.sql":"PASS: final-send ledger empty, exact four campaign capability pairs, NOLOGIN, no extra grant, wrong-session denial",
}
BASELINE="""select case when
 (select count(*) from pg_authid where rolname like 'hag_sms_%' and not rolcanlogin and rolpassword is null)=8
 and (select count(*) from pg_authid where rolname like 'hag_campaign_%' and not rolcanlogin and rolpassword is null)=8
 and not exists(select 1 from pg_stat_activity where usename like 'hag_sms_%' or usename like 'hag_campaign_%')
 then 'PASS' else 'FAIL' end;"""
def baseline(owner):
    if owner(BASELINE)!="PASS": h.fail("Passwordless baseline or session check failed.")
    for path,expected in AUDITS.items():
        if owner((ROOT/path).read_text())!=expected: h.fail("Disabled release audit failed.")
def check(role):
    login=role+"_login"
    expected=",".join("'hag_private."+s+"'" for s in ROLES[role])
    # Compare exact function OIDs, not search_path-sensitive regprocedure strings.
    return f"""begin read only;
set local role {role};
select case when current_user='{role}' and session_user='{login}'
 and exists(select 1 from pg_roles where rolname=session_user and not(rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))
 and (select count(*) from pg_auth_members m join pg_roles u on u.oid=m.member where u.rolname=session_user)=1
 and exists(select 1 from pg_auth_members m join pg_roles u on u.oid=m.member join pg_roles g on g.oid=m.roleid where u.rolname=session_user and g.rolname=current_user and m.set_option and not m.inherit_option and not m.admin_option)
 and (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and has_function_privilege(current_user,p.oid,'EXECUTE'))={len(ROLES[role])}
 and not exists(select 1 from unnest(array[{expected}]) s where not has_function_privilege(current_user,s,'EXECUTE'))
 and not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relkind in ('r','p','v','m') and has_table_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
 then 'PASS' else 'FAIL' end;
rollback;"""
def run_pilots(owner,probe):
    baseline(owner)
    for role in ROLES:
        login=role+"_login"
        pw=secrets.token_hex(32)
        expires=(dt.datetime.now(dt.timezone.utc)+dt.timedelta(minutes=5)).strftime("%Y-%m-%d %H:%M:%S+00")
        try:
            owner("alter role "+login+" login password '"+h.scram(pw)+"' valid until '"+expires+"';")
            if probe(login,pw,check(role))!="PASS": h.fail("Restricted identity check failed.")
        finally:
            try:
                owner("alter role "+login+" nologin password null;")
                owner("select pg_terminate_backend(pid) from pg_stat_activity where usename='"+login+"' and pid<>pg_backend_pid();")
                if owner(BASELINE)!="PASS": h.fail("Cleanup not confirmed.")
            except (Exception,KeyboardInterrupt):
                h.fail("STOP: cleanup unconfirmed for "+login)
        print("PASS: "+role+" — TLS, exact identity and privileges, password cleared, no sessions.",flush=True)
    baseline(owner)
    print("PASS: all seven remaining SMS/campaign identities; disabled baseline restored.")
def self_test():
    for failure in (None,"hag_campaign_sms_login"):
        active=set(); seen=[]
        def owner(sql):
            if sql==BASELINE:return "FAIL" if active else "PASS"
            for path,result in AUDITS.items():
                if sql==(ROOT/path).read_text(): assert not active;return result
            if " login password " in sql:
                login=sql.split()[2];assert not active and "SCRAM-SHA-256$" in sql;active.add(login)
            elif " nologin password null;" in sql:active.discard(sql.split()[2])
            elif "pg_terminate_backend" in sql:assert not active
            else:raise AssertionError("unexpected SQL")
            return ""
        def probe(login,pw,sql):
            assert active=={login} and len(pw)==64 and pw not in sql
            assert sql==check(login[:-6])
            seen.append(login)
            if login==failure: raise h.SetupError("fixture denial")
            return "PASS"
        try:run_pilots(owner,probe)
        except h.SetupError:assert failure is not None and seen[-1]==failure
        else:assert failure is None and len(seen)==7
        assert not active
    print("PASS: offline sequential pilot, one role at a time, stop and cleanup on failure, no retained credentials")
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--self-test",action="store_true")
    p.add_argument("--approved-pilot",action="store_true")
    args=p.parse_args()
    if not args.approved_pilot or args.self_test:self_test();return
    if not sys.stdin.isatty():h.fail("Interactive owner Terminal required.")
    if input("Type HAG APPROVED SEQUENTIAL PILOT: ")!="HAG APPROVED SEQUENTIAL PILOT":h.fail("Pilot not authorized.")
    host=input("Existing Ohio pooler hostname: ").strip()
    if not h.HOST.fullmatch(host):h.fail("Invalid hostname.")
    ca=Path(input("Official database CA PEM path: ").strip()).expanduser()
    pem=ca.read_text()
    if not pem.startswith("-----BEGIN CERTIFICATE-----") or len(pem)>16384:h.fail("Invalid certificate.")
    password=h.private_input("Existing owner database password (hidden): ",trim=False)
    if not password:h.fail("Password required.")
    owner=lambda sql:h.psql(host,5432,"postgres",password,ca,sql)
    # No automatic retry. Preserve previous Gmail credentials; never test those identities here.
    probe=lambda login,pw,sql:h.psql(host,6543,login,pw,ca,sql)
    run_pilots(owner,probe)
if __name__=="__main__":
    try:main()
    except (h.SetupError,OSError,KeyboardInterrupt):
        print("STOP: sequential pilot halted. Verify all roles and sessions independently before retry. No raw errors shown.",file=sys.stderr)
        sys.exit(1)
