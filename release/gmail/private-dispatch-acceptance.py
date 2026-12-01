#!/usr/bin/env python3
"""Draft owner-local dispatch-only TLS acceptance. No passwords replaced or uploaded."""
import argparse
import datetime as dt
import importlib.util
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile

ROOT=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("hag_helpers",ROOT/"private-runtime-setup.py")
h=importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
HOST="aws-1-us-east-2.pooler.supabase.com"
LOGIN="hag_gmail_dispatch_login"
CAP="hag_gmail_dispatch"
ORIGINAL="2026-11-28T04:24:53.830637Z"
EXPECTED=("gmail_external_admit(uuid,bigint)","gmail_external_allowed(uuid,uuid,bigint,text,text,text)","gmail_external_claim(uuid)","gmail_external_reserve(uuid,uuid,uuid,text,text)","gmail_finish(uuid,text)","gmail_sender_test_claim(uuid)","gmail_sender_test_finish(uuid,text)","gmail_sender_test_start(uuid,bigint)")
# Exact membership and effective ACL check. Catalog inspection only: no
# private function calls, table contents, credentials, or delivery operations.
ACL="""(select count(*) from pg_roles where rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and not (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))=2
 and (select count(*) from pg_auth_members where member in ('hag_gmail_dispatch_login'::regrole,'hag_gmail_dispatch'::regrole))=1
 and exists(select 1 from pg_auth_members where member='hag_gmail_dispatch_login'::regrole and roleid='hag_gmail_dispatch'::regrole and set_option and not inherit_option and not admin_option)
 and has_schema_privilege('hag_gmail_dispatch','hag_private','usage')
 and not has_schema_privilege('hag_gmail_dispatch_login','hag_private','usage')
 and (select count(*) from pg_proc p where p.pronamespace='hag_private'::regnamespace and has_function_privilege('hag_gmail_dispatch',p.oid,'execute'))=8
 and not exists(select 1 from unnest(array["""+",".join("'hag_private."+x+"'" for x in EXPECTED)+"""]) s where not has_function_privilege('hag_gmail_dispatch',s,'execute'))
 and not exists(select 1 from pg_proc p where p.pronamespace='hag_private'::regnamespace and has_function_privilege('hag_gmail_dispatch_login',p.oid,'execute'))
 and not exists(select 1 from pg_roles r cross join pg_class c where r.rolname in ('hag_gmail_dispatch','hag_gmail_dispatch_login') and c.relnamespace='hag_private'::regnamespace and case when c.relkind in ('r','p','v','m','f') then has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') when c.relkind='S' then has_sequence_privilege(r.oid,c.oid,'USAGE,SELECT,UPDATE') else false end)"""
PROBE="begin read only; set local role "+CAP+"; select case when current_user='"+CAP+"' and session_user='"+LOGIN+"' and current_database()='postgres' and "+ACL+" then 'PASS' else 'FAIL' end as result; rollback;"
# A disposable fixture tests the same catalog predicate with its own database
# name; the actual hosted probe above cannot be retargeted.
BASE="""current_user='postgres' and current_database()='postgres'
 and (select count(*) from supabase_migrations.schema_migrations)=20
 and (select count(*) from supabase_migrations.schema_migrations where version in ('20261130104317','20261130141221','20261130220110'))=3
 and exists(select 1 from hag_private.gmail_connection where singleton and generation=1 and credential is not null and not enabled)
 and exists(select 1 from hag_private.gmail_scheduler_state where singleton and not enabled and last_attempt_at is null and last_request_id is null)
 and exists(select 1 from hag_private.gmail_external_admission where singleton and nonce is null and not claimed and ticket is null)
 and not exists(select 1 from hag_private.gmail_worker_nonces)
 and not exists(select 1 from hag_private.subscription_email_outbox)
 and not exists(select 1 from hag_private.sms_confirmation_outbox)
 and not exists(select 1 from hag_private.campaign_delivery_queue)
 and not exists(select 1 from hag_private.gmail_sender_test where state in ('approved','claimed'))
 and exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 and exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 and exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 and (select count(*) from hag_private.campaign_channel_gate where not enabled and not provider_reviewed and daily_units=0 and monthly_units=0)=2
 and not exists(select 1 from pg_extension where extname in ('pg_cron','pg_net'))
 and not exists(select 1 from pg_roles where left(rolname,8) in ('hag_sms_','hag_camp') and rolcanlogin)
 and not exists(select 1 from pg_roles where rolname in ('hag_subscription_gateway_login','hag_gmail_scheduler_job','hag_gmail_dispatch') and rolcanlogin)
 and not exists(select 1 from pg_stat_activity where usename like 'hag_%')
 and """+ACL
ORIGINAL_STATE="exists(select 1 from pg_roles where rolname='"+LOGIN+"' and not rolcanlogin and rolvaliduntil='"+ORIGINAL+"'::timestamptz and rolvaliduntil<clock_timestamp())"
CHECK="select case when "+BASE+" and "+ORIGINAL_STATE+" then 'PASS' else 'FAIL' end as result;"
# No SQL is accepted from CLI input; fixed statements only. Server-side
# expiration is bounded by a locally computed absolute deadline, not extended
# by a delayed Management API request. No password DDL.
def deadline_value(now):
    return (now+dt.timedelta(seconds=180)).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
def valid_deadline(value):
    if not isinstance(value,str) or not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z",value):
        h.fail("Invalid pilot deadline.")
    try: dt.datetime.strptime(value,"%Y-%m-%dT%H:%M:%S.%fZ")
    except ValueError: h.fail("Invalid pilot deadline.")
    return value
def enable_sql(deadline):
    end=valid_deadline(deadline)
    return "do $pilot$ begin if not ("+BASE+" and "+ORIGINAL_STATE+") or '"+end+"'::timestamptz<=clock_timestamp()+interval '30 seconds' or '"+end+"'::timestamptz>clock_timestamp()+interval '180 seconds' then raise exception 'Unsafe pilot baseline or deadline';end if; alter role "+LOGIN+" login valid until '"+end+"'; end $pilot$;"
def restore_sql(deadline):
    end=valid_deadline(deadline)
    # Only restore the original state or the exact state created by this pilot.
    # Do not overwrite an unrelated concurrent role change.
    return "do $restore$ begin if current_user<>'postgres' or not exists(select 1 from pg_roles where rolname='"+LOGIN+"' and (rolvaliduntil='"+ORIGINAL+"'::timestamptz and not rolcanlogin or rolvaliduntil='"+end+"'::timestamptz)) then raise exception 'Pilot restoration state drift';end if; alter role "+LOGIN+" nologin valid until '"+ORIGINAL+"';end $restore$;"
TERMINATE="select case when not exists(select 1 from pg_roles where rolname='"+LOGIN+"' and rolcanlogin) and coalesce(bool_and(pg_terminate_backend(pid,5000)),true) then 'PASS' else 'FAIL' end as result from pg_stat_activity where usename='"+LOGIN+"' and pid<>pg_backend_pid() and not exists(select 1 from pg_roles where rolname='"+LOGIN+"' and rolcanlogin);"
def parse_scalar(raw):
    try:
        data=json.loads(raw)
        if isinstance(data,dict) and "rows" in data:data=data["rows"]
        if not isinstance(data,list) or len(data)!=1 or set(data[0])!={"result"} or data[0]["result"] not in ("PASS","FAIL"):raise ValueError()
        return data[0]["result"]
    except (ValueError,TypeError,KeyError):h.fail("Unrecognized Management CLI output.")
def management(sql,write=False):
    with tempfile.TemporaryDirectory(prefix="hag-dispatch-pilot-") as directory:
        path=Path(directory)/"query.sql"
        fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,"w",encoding="utf-8") as file:file.write(sql)
        args=["supabase","db","query","--remote="+h.REF,"--file",str(path),"--output","json","--agent=no","--yes"]
        env={k:v for k,v in os.environ.items() if not k.startswith("PG") and k not in ("SUPABASE_DB_PASSWORD","SUPABASE_DEBUG","DEBUG")}
        try:r=subprocess.run(args,env=env,text=True,capture_output=True,timeout=35,check=False)
        except (OSError,subprocess.TimeoutExpired):h.fail("Management operation unavailable or uncertain.")
        if r.returncode:h.fail("Management operation failed; raw output withheld.")
        return "" if write else parse_scalar(r.stdout)
def run_pilot(owner,probe,now=lambda:dt.datetime.now(dt.timezone.utc)):
    if owner(CHECK)!="PASS":h.fail("Dormant baseline did not pass.")
    deadline=deadline_value(now())
    # Always attempt restoration after attempting the write, even if its result
    # is uncertain. A hard process kill or unavailable management plane cannot
    # be made safe by finally; use the documented emergency procedure.
    enabled_confirmed=False
    try:
        owner(enable_sql(deadline),True)
        enabled_confirmed=True
        if probe(PROBE)!="PASS":h.fail("Restricted connection or ACL acceptance failed.")
    finally:
        try:
            owner(restore_sql(deadline),True)
            if owner(TERMINATE)!="PASS" or owner(CHECK)!="PASS":h.fail("Restoration not verified.")
            if not enabled_confirmed:h.fail("Activation result uncertain; independently recheck after the original three-minute deadline.")
        except (Exception,KeyboardInterrupt):
            h.fail("CLEANUP UNCONFIRMED: use reviewed emergency recovery. Do not retry.")
    print("PASS: dispatch TLS/identity/ACL; original expiry and NOLOGIN restored; zero HAG sessions.")
def self_test():
    fixed=dt.datetime(2026,12,1,12,tzinfo=dt.timezone.utc)
    end=deadline_value(fixed)
    for failure in ("none","baseline","enable","probe","restore","terminate"):
        state={"active":False,"calls":[]}
        def owner(sql,write=False):
            state["calls"].append(sql)
            if sql==CHECK:return "FAIL" if failure=="baseline" or state["active"] else "PASS"
            if sql==enable_sql(end):
                assert write and not state["active"]
                state["active"]=True
                if failure=="enable":h.fail("Fixture uncertain commit.")
            elif sql==restore_sql(end):
                assert write
                if failure=="restore":h.fail("Fixture cleanup error.")
                state["active"]=False
            elif sql==TERMINATE:
                assert not state["active"] and not write
                return "FAIL" if failure=="terminate" else "PASS"
            else:raise AssertionError("Unexpected SQL")
        def probe(sql):
            assert sql==PROBE and state["active"]
            state["calls"].append("probe")
            if failure=="probe":h.fail("Fixture authentication denied.")
            return "PASS"
        try:run_pilot(owner,probe,lambda:fixed)
        except h.SetupError:assert failure!="none"
        else:assert failure=="none"
        assert state["calls"].count("probe")<=1
        if failure=="baseline":assert state["calls"]==[CHECK]
        elif failure!="restore":assert not state["active"]
        assert all(" password " not in sql.lower() for sql in state["calls"])
    print("PASS: offline dispatch-only orchestration, exact expiry, single probe, uncertain-write restoration and fail-closed cleanup.")
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--self-test",action="store_true")
    p.add_argument("--check",action="store_true")
    p.add_argument("--approved-pilot",action="store_true")
    a=p.parse_args()
    if sum((a.self_test,a.check,a.approved_pilot))!=1:h.fail("Select exactly one mode.")
    if a.self_test:self_test();return
    if not sys.stdin.isatty():h.fail("Interactive owner Terminal required.")
    # Confirm the existing CLI supports the fixed project-bound Management API.
    help_text=h.run(["supabase","db","query","--help"],label="Supabase CLI help")
    if not all(x in help_text for x in ("--remote","--file","--output","--agent","--yes")):h.fail("Expected Management CLI interface unavailable.")
    if a.check:
        if management(CHECK)!="PASS":h.fail("Dormant baseline not verified.")
        print("PASS: read-only dormant dispatch baseline and exact ACL.");return
    if input("Type HAG APPROVED DISPATCH PILOT: ")!="HAG APPROVED DISPATCH PILOT":h.fail("Pilot not confirmed.")
    if input("Exact Ohio transaction pooler hostname from Connect: ").strip()!=HOST:h.fail("Unexpected pooler host.")
    ca=Path(input("Official database CA PEM path: ").strip().strip("'\"")).expanduser().resolve()
    pem=ca.read_text(encoding="utf-8")
    if len(pem)>16384 or not re.fullmatch(r"-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----\s*",pem):h.fail("Invalid CA file.")
    password=h.private_input("EXISTING Gmail dispatch database password (hidden; not owner password): ",trim=False)
    if not password:h.fail("Existing credential unavailable; stop.")
    # Inventory compares names only. Never retrieve or display secret values.
    expected=h.INITIAL|h.NEW|{"HAG_"+name+"_DATABASE_URL" for name in ("SMS_INTAKE","SMS_INBOUND","SMS_DISPATCH","SMS_RECEIPTS","CAMPAIGN_EMAIL","CAMPAIGN_SMS","CAMPAIGN_BROKER","CAMPAIGN_RECEIPTS")}
    if len(expected)!=26 or h.secret_names()!=expected:h.fail("Existing secret-name inventory differs; stop before mutation.")
    def interrupt(signum,frame):raise KeyboardInterrupt()
    signal.signal(signal.SIGTERM,interrupt)
    run_pilot(management,lambda sql:h.psql(HOST,6543,LOGIN,password,ca,sql))
if __name__=="__main__":
    try:main()
    except (h.SetupError,OSError,UnicodeError,KeyboardInterrupt) as exc:
        print("STOP: "+(str(exc) if isinstance(exc,h.SetupError) else "Local interruption or input error; verify dormant role and sessions."),file=sys.stderr)
        sys.exit(1)
