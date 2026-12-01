#!/usr/bin/env python3
"""Provision only eight dormant database URLs. Never enable a login or a sending gate."""
import argparse
import importlib.util
from pathlib import Path
import secrets
import sys

ROOT=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("hag_pilot",ROOT/"private-sequential-pilot.py")
pilot=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pilot)
h=pilot.h
ROLES=("hag_sms_intake",*pilot.ROLES)
NAMES={r+"_login":"HAG_"+r[4:].upper()+"_DATABASE_URL" for r in ROLES}
EXPECTED=set(NAMES.values())
PRESERVE=h.INITIAL|h.NEW
assert len(EXPECTED)==8 and len(PRESERVE)==18 and not EXPECTED&PRESERVE
LOGINS=",".join("'"+r+"'" for r in NAMES)
CAPS=",".join("'"+r+"'" for r in ROLES)
# Expired at installation: separate later activation must intentionally set both LOGIN and expiry.
EXPIRY="2000-01-01 00:00:00+00"
SAFE="""not (rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)"""
def predicate(provisioned):
    return f"""(select count(*) from pg_authid where rolname in ({LOGINS}) and {SAFE} and rolpassword is {'not ' if provisioned else ''}null {'and rolvaliduntil<now()' if provisioned else ''})=8
 and (select count(*) from pg_authid where rolname in ({CAPS}) and {SAFE} and rolpassword is null)=8
 and (select count(*) from pg_roles where rolname like 'hag_sms_%' or rolname like 'hag_campaign_%')=16
 and not exists(select 1 from pg_stat_activity where usename like 'hag_sms_%' or usename like 'hag_campaign_%')
 and exists(select 1 from hag_private.gmail_connection where singleton and generation=1 and credential is not null and not enabled)
 and not exists(select 1 from hag_private.hag_subscriptions)
 and not exists(select 1 from hag_private.subscription_email_outbox)
 and not exists(select 1 from hag_private.sms_confirmation_outbox)
 and not exists(select 1 from hag_private.campaign_final_send_fence)
 and not exists(select 1 from hag_private.campaign_send_authorization)
 and not exists(select 1 from hag_private.campaign_delivery_queue)
 and (select count(*) from hag_private.campaign_channel_gate where not enabled and not provider_reviewed and daily_units=0 and monthly_units=0)=2
 and exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 and exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 and exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)"""
def check(provisioned):
    return "select case when "+predicate(provisioned)+" then 'PASS' else 'FAIL' end;"
def guard(provisioned):
    return "do $guard$ begin if not ("+predicate(provisioned)+") then raise exception 'Unsafe provisioning baseline'; end if; end $guard$;"
OLD="if (select count(*) from pg_authid where rolname like 'hag_campaign_%' and not rolcanlogin and rolpassword is null)<>8 then raise exception 'Passwordless campaign role invariant';end if;"
NEW="if not ("+predicate(True)+") then raise exception 'Dormant provisioned role invariant';end if;"
def audits(owner,provisioned):
    if owner(check(provisioned))!="PASS":h.fail("Credential state or disabled gate check failed.")
    for path,expected in pilot.AUDITS.items():
        sql=(ROOT/path).read_text()
        if provisioned and path=="campaign-final-send-postflight.sql":
            if sql.count(OLD)!=1:h.fail("Unexpected original audit; no substitution.")
            sql=sql.replace(OLD,NEW)
        if owner(sql)!=expected:h.fail("Release permissions audit failed.")
def make_values(host,passwords):
    return {name:"postgresql://"+login+"."+h.REF+":"+passwords[login]+"@"+host+":6543/postgres" for login,name in NAMES.items()}
def transaction(passwords):
    return "begin;\n"+guard(False)+"\n"+"\n".join("alter role "+login+" nologin password '"+h.scram(passwords[login])+"' valid until '"+EXPIRY+"';" for login in NAMES)+"\n"+guard(True)+"\ncommit;\n"
def provision(owner,inventory,upload,host):
    before=inventory()
    if not PRESERVE<=before or EXPECTED&before:h.fail("Existing secret names do not match the unprovisioned baseline. No overwrite.")
    audits(owner,False)
    passwords={login:secrets.token_hex(32) for login in NAMES}
    values=make_values(host,passwords)
    if len(set(passwords.values()))!=8 or set(values)!=EXPECTED:h.fail("Invalid credential bundle.")
    if inventory()!=before:h.fail("Secret inventory changed; stop before database writes.")
    # One database transaction; never temporarily enable any of these already-tested identities.
    # Database and secret store are separate systems. On uncertainty retain NOLOGIN/expired
    # credentials and stop for reconciliation; never delete or overwrite secrets automatically.
    owner(transaction(passwords))
    audits(owner,True)
    if inventory()!=before:h.fail("Secret inventory changed after database setup. Stop for reconciliation.")
    upload(values)
    after=inventory()
    if after!=before|EXPECTED:h.fail("Secret inventory incomplete or changed. Stop for reconciliation.")
    audits(owner,True)
    print("PASS: eight new database URL names present; original 18 preserved by name.")
    print("PASS: all eight new logins NOLOGIN with expired credentials; capability roles passwordless.")
    print("COMPLETE: no provider credentials, no login activation, no messaging or enrollment.")
def self_test():
    for mode in ("success","existing","sql_fail","upload_fail","partial","drift"):
        names=set(PRESERVE);state={"provisioned":False,"writes":0,"uploads":0}
        if mode=="existing":names.add(next(iter(EXPECTED)))
        def inventory():return set(names)
        def owner(sql):
            if sql==check(False):return "PASS" if not state["provisioned"] else "FAIL"
            if sql==check(True):return "PASS" if state["provisioned"] else "FAIL"
            for path,result in pilot.AUDITS.items():
                original=(ROOT/path).read_text()
                if sql==original or (path=="campaign-final-send-postflight.sql" and sql==original.replace(OLD,NEW)):return result
            assert sql.startswith("begin;") and sql.rstrip().endswith("commit;")
            assert sql.count(" nologin password 'SCRAM-SHA-256$")==8 and sql.count("valid until '"+EXPIRY+"'")==8
            assert " login password " not in sql and guard(False) in sql and guard(True) in sql
            assert all("alter role "+login+" nologin" in sql for login in NAMES)
            state["writes"]+=1
            if mode=="sql_fail":raise h.SetupError("fixture SQL failure")
            state["provisioned"]=True
            if mode=="drift":names.add("HAG_FIXTURE_DRIFT")
            return ""
        def upload(values):
            assert state["provisioned"] and set(values)==EXPECTED and not set(values)&names
            assert len(set(values.values()))==8 and all(v.endswith(":6543/postgres") for v in values.values())
            state["uploads"]+=1
            if mode=="upload_fail":raise h.SetupError("fixture upload failure")
            names.update(list(values)[:1] if mode=="partial" else values)
        import contextlib,io
        with contextlib.redirect_stdout(io.StringIO()) as out:
            try:provision(owner,inventory,upload,"aws-1-us-east-2.pooler.supabase.com")
            except h.SetupError:assert mode!="success"
            else:assert mode=="success"
        assert "postgresql://" not in out.getvalue()
        assert PRESERVE<=names
        assert state["writes"]==int(mode!="existing")
        assert state["uploads"]==int(mode in ("success","upload_fail","partial"))
        assert state["provisioned"]==(mode not in ("existing","sql_fail"))
    print("PASS: offline dormant provisioning; eight distinct URLs, no LOGIN, no overwrite, fail-closed SQL/upload/partial/drift checks")
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--self-test",action="store_true")
    p.add_argument("--approved-provision",action="store_true")
    a=p.parse_args()
    if not a.approved_provision or a.self_test:self_test();return
    if not sys.stdin.isatty():h.fail("Interactive owner Terminal required.")
    if input("Type HAG APPROVED DORMANT PROVISIONING: ")!="HAG APPROVED DORMANT PROVISIONING":h.fail("Not authorized.")
    host=input("Existing Ohio pooler hostname: ").strip()
    if host!="aws-1-us-east-2.pooler.supabase.com":h.fail("Unexpected verified project host.")
    ca=Path(input("Official database CA PEM path: ").strip()).expanduser()
    pem=ca.read_text()
    if not pem.startswith("-----BEGIN CERTIFICATE-----") or len(pem)>16384:h.fail("Invalid CA.")
    # Check CLI supports the targeted private env-file upload before touching roles.
    h.cli_args("set")
    password=h.private_input("Existing owner database password (hidden): ",trim=False)
    if not password:h.fail("Password required.")
    owner=lambda sql:h.psql(host,5432,"postgres",password,ca,sql)
    provision(owner,h.secret_names,h.upload,host)
if __name__=="__main__":
    try:main()
    except (h.SetupError,OSError,KeyboardInterrupt):
        print("STOP: dormant provisioning halted. Do not retry or delete secrets. Verify database state and secret names independently.",file=sys.stderr)
        sys.exit(1)
