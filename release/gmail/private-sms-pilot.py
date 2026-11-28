#!/usr/bin/env python3
"""Review-only owner-local SMS connectivity pilot. Default is offline self-test."""
import argparse
import contextlib
import datetime as dt
import importlib.util
import io
from pathlib import Path
import secrets
import sys
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("hag_private_helpers",ROOT/"private-runtime-setup.py")
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)
LOGIN = "hag_sms_intake_login"
ROLE = "hag_sms_intake"
AUDIT = (ROOT/"sms-disabled-postflight.sql").read_text()
CHECK = """begin read only;
set local role hag_sms_intake;
select case when current_user='hag_sms_intake' and session_user='hag_sms_intake_login'
 and not exists(select 1 from pg_roles where rolname=session_user and
 (rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolinherit or rolreplication))
 and has_function_privilege(current_user,'hag_private.sms_intake_stage(uuid,text,boolean,text,text[],text[],boolean,text,text)','execute')
 and not has_function_privilege(current_user,'hag_private.sms_worker_claim(uuid,bigint)','execute')
 then 'PASS' else 'FAIL' end;
rollback;"""
CLEANUP = "alter role "+LOGIN+" nologin password null;"

def pilot(owner,probe):
    # No upload or retained password. Only after disabled DB migration and owner approval.
    if owner(AUDIT)!="PASS: disabled SMS gates, zero budget, exact private capabilities, NOLOGIN identities and forced RLS":
        helper.fail("Disabled release postflight not confirmed.")
    password=secrets.token_hex(32)
    expires=(dt.datetime.now(dt.timezone.utc)+dt.timedelta(minutes=5)).strftime("%Y-%m-%d %H:%M:%S+00")
    try:
        owner("alter role "+LOGIN+" login password '"+helper.scram(password)+"' valid until '"+expires+"';")
        if probe(password,CHECK)!="PASS":
            helper.fail("Restricted SMS identity verification failed.")
    finally:
        try:
            owner(CLEANUP)
            owner("select pg_terminate_backend(pid) from pg_stat_activity where usename='"+LOGIN+"' and pid<>pg_backend_pid();")
            if owner("select count(*) from pg_roles where rolname='"+LOGIN+"' and rolcanlogin;")!="0":
                helper.fail("NOLOGIN not confirmed.")
        except Exception:
            helper.fail("STOP: pilot shutdown unconfirmed; use the documented owner recovery SQL.")
    if owner(AUDIT)!="PASS: disabled SMS gates, zero budget, exact private capabilities, NOLOGIN identities and forced RLS":
        helper.fail("STOP: final disabled release audit failed.")
    print("PASS: single-role TLS connectivity pilot; login disabled and temporary password cleared.")
    print("No credentials stored, no provider requests, no SMS or enrollment.")

def self_test():
    for reject in (False, True):
        state={"login":False,"cleaned":False,"terminated":False}
        def owner(sql):
            if sql==AUDIT:
                assert not state["login"]
                return "PASS: disabled SMS gates, zero budget, exact private capabilities, NOLOGIN identities and forced RLS"
            if " login password " in sql:
                assert "SCRAM-SHA-256$4096:" in sql and "valid until" in sql
                assert not state["login"];state["login"]=True
            elif sql==CLEANUP:
                state["login"]=False;state["cleaned"]=True
            elif "pg_terminate_backend" in sql: state["terminated"]=True
            elif sql.startswith("select count(*)"): return str(int(state["login"]))
            else: raise AssertionError("Unexpected SQL")
            return ""
        def probe(password,sql):
            assert state["login"] and len(password)==64 and password not in sql and sql==CHECK
            if reject: raise helper.SetupError("Fixture TLS failure")
            return "PASS"
        with contextlib.redirect_stdout(io.StringIO()) as captured:
            try: pilot(owner,probe)
            except helper.SetupError: assert reject
            else: assert not reject
        assert state=={"login":False,"cleaned":True,"terminated":True}
        assert "postgresql://" not in captured.getvalue()
    print("PASS: offline SMS pilot, private SCRAM, temporary single role, cleanup on failure, no persisted credential")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--self-test",action="store_true")
    p.add_argument("--approved-pilot",action="store_true")
    args=p.parse_args()
    if not args.approved_pilot or args.self_test: self_test();return
    if not sys.stdin.isatty(): helper.fail("Interactive owner Terminal required.")
    if input("Type HAG APPROVED DISABLED PILOT only after explicit release approval: ")!="HAG APPROVED DISABLED PILOT":
        helper.fail("Pilot not authorized.")
    host=input("Existing H.A.G. shared pooler hostname (Ohio): ").strip()
    if not helper.HOST.fullmatch(host): helper.fail("Invalid pooler hostname.")
    ca=Path(input("Official database CA PEM file path: ").strip()).expanduser()
    pem=ca.read_text()
    if not pem.startswith("-----BEGIN CERTIFICATE-----") or len(pem)>16384: helper.fail("Invalid CA file.")
    password=helper.private_input("Existing database owner password (hidden): ",trim=False)
    owner=lambda sql:helper.psql(host,5432,"postgres",password,ca,sql)
    probe=lambda pw,sql:helper.verify_restricted(host,LOGIN,pw,ca,sql)
    pilot(owner,probe)

if __name__=="__main__":
    try: main()
    except (helper.SetupError, OSError, KeyboardInterrupt):
        # No traceback or raw provider error; recovery instructions are in SMS-PRIVATE-CONFIGURATION.md.
        print("STOP: pilot unavailable or interrupted; verify NOLOGIN and password cleanup before any retry.",file=sys.stderr)
        sys.exit(1)
