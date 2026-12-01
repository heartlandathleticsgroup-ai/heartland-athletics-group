#!/usr/bin/env python3
"""Owner-local single credential replacement; no provider or enrollment activation."""
import argparse
import datetime as dt
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import sys

spec=importlib.util.spec_from_file_location("dispatch",Path(__file__).with_name("private-dispatch-acceptance.py"))
d=importlib.util.module_from_spec(spec)
spec.loader.exec_module(d)
h=d.h
NAME="HAG_GMAIL_DISPATCH_DATABASE_URL"
NAMES=h.INITIAL|h.NEW|{"HAG_"+n+"_DATABASE_URL" for n in ("SMS_INTAKE","SMS_INBOUND","SMS_DISPATCH","SMS_RECEIPTS","CAMPAIGN_EMAIL","CAMPAIGN_SMS","CAMPAIGN_BROKER","CAMPAIGN_RECEIPTS")}

def check(expiry):
    return "select case when "+d.BASE+" and exists(select 1 from pg_roles where rolname='"+d.LOGIN+"' and not rolcanlogin and rolvaliduntil='"+expiry+"'::timestamptz) then 'PASS' else 'FAIL' end as result;"

def inventory():
    # Only digest metadata, never secret values, leaves the CLI subprocess.
    raw=h.run(h.cli_args("list")+["--output","json"],label="Secret metadata inventory")
    try:
        rows=json.loads(raw)
        if isinstance(rows,dict):rows=rows.get("secrets")
        if not isinstance(rows,list):raise ValueError()
        values={}
        for row in rows:
            name=row["name"]; digest=row.get("digest",row.get("value"))
            if not isinstance(name,str) or name in values or not isinstance(digest,str) or not re.fullmatch(r"[a-fA-F0-9]{64}",digest):raise ValueError()
            values[name]=digest.lower()
        if {n for n in values if n.startswith("HAG_")}!=NAMES or len(NAMES)!=26:raise ValueError()
        return values
    except (ValueError,TypeError,KeyError):
        h.fail("Secret digest inventory format or names differ; no raw output.")

def rotate_sql(verifier):
    if not re.fullmatch(r"SCRAM-SHA-256\$4096:[A-Za-z0-9+/=]+\$[A-Za-z0-9+/=]+:[A-Za-z0-9+/=]+",verifier):h.fail("Invalid verifier.")
    return ("do $rotate$ begin if not ("+d.BASE+" and "+d.ORIGINAL_STATE+") then raise exception 'Unsafe rotation baseline'; end if; "
            "alter role "+d.LOGIN+" nologin password '"+verifier+"' valid until '"+d.ORIGINAL+"'; end $rotate$;")

def dormant_sql(deadline,expiry):
    d.valid_deadline(deadline)
    if expiry!=d.ORIGINAL:d.valid_deadline(expiry)
    # Never replace any role except the exact temporary pilot state.
    return ("do $finish$ begin if current_user<>'postgres' or not exists(select 1 from pg_roles where rolname='"+d.LOGIN+"' and "
            "(rolvaliduntil='"+deadline+"'::timestamptz or (not rolcanlogin and rolvaliduntil in ('"+d.ORIGINAL+"'::timestamptz,'"+expiry+"'::timestamptz)))) "
            "then raise exception 'Unexpected dispatch state';end if; alter role "+d.LOGIN+" nologin valid until '"+expiry+"';end $finish$;")

def perform(owner,meta,upload,probe,now=lambda:dt.datetime.now(dt.timezone.utc)):
    if owner(d.CHECK)!="PASS":h.fail("Existing dormant baseline differs.")
    before=meta()
    if {n for n in before if n.startswith("HAG_")}!=NAMES:h.fail("Unexpected secret names.")
    password=secrets.token_hex(32)
    url="postgresql://"+d.LOGIN+"."+h.REF+":"+password+"@"+d.HOST+":6543/postgres"
    target=hashlib.sha256(url.encode("ascii")).hexdigest()
    # Start with the original expired NOLOGIN state; a partial rotation is inert.
    if meta()!=before:h.fail("Secret metadata changed before rotation.")
    owner(rotate_sql(h.scram(password)),True)
    if owner(d.CHECK)!="PASS" or meta()!=before:h.fail("Dormant rotation reconciliation required.")
    upload({NAME:url})
    after=meta()
    expected=dict(before);expected[NAME]=target
    if after!=expected:h.fail("Secret digest mismatch or unrelated secret drift; stop.")
    if owner(d.CHECK)!="PASS":h.fail("Dormant baseline changed after secret upload.")
    print("PASS: one secret digest matches replacement; all other secret digests unchanged.",flush=True)
    start=now()
    deadline=d.deadline_value(start)
    future=(start+dt.timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    success=False
    try:
        owner(d.enable_sql(deadline),True)
        if probe(password,d.PROBE)!="PASS":h.fail("Restricted TLS identity or ACL verification failed.")
        success=True
    finally:
        # On any uncertain probe/enable, restore the original expired state.
        # On success, keep a 30-day validity window, but always NOLOGIN.
        expiry=future if success else d.ORIGINAL
        try:
            owner(dormant_sql(deadline,expiry),True)
            if owner(d.TERMINATE)!="PASS" or owner(check(expiry))!="PASS":h.fail("Dormant state not verified.")
        except (Exception,KeyboardInterrupt):
            h.fail("CLEANUP UNCONFIRMED; independently restore exact dispatch NOLOGIN and original expiry. Do not retry.")
    if meta()!=expected:h.fail("Secret digest changed after TLS verification.")
    print("PASS: replacement dispatch TLS/identity/ACL verified; NOLOGIN, 30-day validity, zero HAG sessions; other secret digests unchanged.")

def self_test():
    fixed=dt.datetime(2026,12,1,12,tzinfo=dt.timezone.utc)
    deadline=d.deadline_value(fixed)
    future=(fixed+dt.timedelta(days=30)).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    for fault in ("none","baseline","rotate","upload","drift","enable","probe","cleanup"):
        data={n:"a"*64 for n in NAMES}
        state={"expiry":d.ORIGINAL,"active":False,"writes":0,"probes":0,"uploads":0}
        def owner(sql,write=False):
            if sql in (d.CHECK,check(d.ORIGINAL),check(future)):
                return "FAIL" if fault=="baseline" or state["active"] or sql!=check(state["expiry"]) else "PASS"
            if sql==d.TERMINATE:return "PASS" if not state["active"] else "FAIL"
            assert write
            if sql.startswith("do $rotate$"):
                assert "alter role "+d.LOGIN+" nologin password 'SCRAM-SHA-256$" in sql
                assert sql.count("alter role ")==1
                state["writes"]+=1
                if fault=="rotate":h.fail("fixture")
            elif sql==d.enable_sql(deadline):
                state["active"]=True;state["expiry"]=deadline
                if fault=="enable":h.fail("fixture")
            elif sql in (dormant_sql(deadline,future),dormant_sql(deadline,d.ORIGINAL)):
                if fault=="cleanup":h.fail("fixture")
                state["active"]=False
                state["expiry"]=future if sql==dormant_sql(deadline,future) else d.ORIGINAL
            else:raise AssertionError("unexpected SQL")
        def upload(values):
            assert set(values)=={NAME} and not state["active"]
            state["uploads"]+=1
            if fault=="upload":h.fail("fixture")
            data[NAME]=hashlib.sha256(values[NAME].encode()).hexdigest()
            if fault=="drift":data[next(n for n in data if n!=NAME)]="b"*64
        def probe(password,sql):
            assert re.fullmatch("[a-f0-9]{64}",password) and sql==d.PROBE and state["active"]
            state["probes"]+=1
            if fault=="probe":h.fail("fixture")
            return "PASS"
        # d.CHECK also includes the original expired predicate; the fixture
        # recognizes it independently of the equivalent final-state check.
        def wrapped(sql,write=False):
            if sql==d.CHECK:return "PASS" if fault!="baseline" and not state["active"] and state["expiry"]==d.ORIGINAL else "FAIL"
            return owner(sql,write)
        try:perform(wrapped,lambda:dict(data),upload,probe,lambda:fixed)
        except h.SetupError:assert fault!="none"
        else:assert fault=="none" and state["expiry"]==future
        assert state["writes"]<=1 and state["probes"]<=1 and state["uploads"]<=1
        if fault!="cleanup":assert not state["active"]
        if fault in ("baseline","rotate","upload","drift"):assert state["probes"]==0
    print("PASS: isolated single-secret replacement, digest comparison, bounded TLS and failure cleanup.")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    a=p.add_mutually_exclusive_group(required=True)
    a.add_argument("--self-test",action="store_true")
    a.add_argument("--approved-replace",action="store_true")
    args=p.parse_args()
    if args.self_test:self_test();return
    if not sys.stdin.isatty():h.fail("Owner Terminal required.")
    for k in list(os.environ):
        if k.startswith("PG") or "DEBUG" in k.upper() or k=="SUPABASE_DB_PASSWORD":os.environ.pop(k,None)
    if not shutil.which("psql"):h.fail("Existing psql CLI required; no installation performed.")
    helptext=h.run(["supabase","db","query","--help"],label="CLI query help")
    if not all(x in helptext for x in ("--remote","--file","--output","--yes","--agent")):h.fail("Expected Management CLI interface unavailable.")
    h.cli_args("set")
    if d.management(d.CHECK)!="PASS":h.fail("Dormant baseline differs.")
    inventory()
    if input("Official Ohio transaction pooler hostname (Connect panel): ").strip()!=d.HOST:h.fail("Unexpected pooler hostname.")
    ca=Path(input("Official database CA PEM file path (drag file here): ").strip().strip("'\"")).expanduser().resolve()
    pem=ca.read_text(encoding="utf-8")
    if len(pem)>16384 or not re.fullmatch(r"-----BEGIN CERTIFICATE-----[\s\S]+-----END CERTIFICATE-----\s*",pem):h.fail("Invalid CA file.")
    signal.signal(signal.SIGTERM,lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    perform(d.management,inventory,h.upload,lambda password,sql:h.psql(d.HOST,6543,d.LOGIN,password,ca,sql))

if __name__=="__main__":
    try:main()
    except (h.SetupError,OSError,UnicodeError,KeyboardInterrupt) as e:
        print("STOP: "+(str(e) if isinstance(e,h.SetupError) else "Local interruption or input error; reconcile dormant state.")+" Do not retry.",file=sys.stderr)
        sys.exit(1)
