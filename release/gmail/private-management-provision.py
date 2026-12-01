#!/usr/bin/env python3
"""Owner-local dormant provisioning via the already-authenticated CLI Management API."""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("dormant",ROOT/"private-dormant-provision.py")
p=importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
h=p.h
HOST="aws-1-us-east-2.pooler.supabase.com"
IDENTITY="select current_user::text as result;"
def fixed_audits():
    out={}
    for path,expected in p.pilot.AUDITS.items():
        sql=(ROOT/path).read_text()
        out[sql]=expected
        if path=="campaign-final-send-postflight.sql":
            if sql.count(p.OLD)!=1:h.fail("Unexpected audit source.")
            out[sql.replace(p.OLD,p.NEW)]=expected
    return out
def classify(sql):
    if sql in (p.check(False),p.check(True),IDENTITY):return "scalar",sql
    if sql in fixed_audits():
        # Existing reviewed audit is read-only, ends in ROLLBACK. Preserve it.
        return "scalar",sql
    # The only allowed write is the exact generated dormant-role transaction.
    prefix="begin;\n"+p.guard(False)+"\n"
    suffix="\n"+p.guard(True)+"\ncommit;\n"
    if not sql.startswith(prefix) or not sql.endswith(suffix):h.fail("Unapproved SQL shape.")
    lines=sql[len(prefix):-len(suffix)].splitlines()
    if len(lines)!=len(p.NAMES):h.fail("Unapproved role count.")
    for login,line in zip(p.NAMES,lines):
        pattern=re.escape("alter role "+login+" nologin password '")+r"SCRAM-SHA-256\$4096:[A-Za-z0-9+/=]+\$[A-Za-z0-9+/=]+:[A-Za-z0-9+/=]+"+re.escape("' valid until '"+p.EXPIRY+"';")
        if not re.fullmatch(pattern,line):h.fail("Unapproved credential statement.")
    # A single DO statement is atomic, even if the Management API executes each
    # supplied query in its own transaction. No explicit transaction splitting.
    body="do $dormant$ begin\nif not ("+p.predicate(False)+") then raise exception 'Unsafe baseline';end if;\n"
    body+="\n".join(lines)+"\nif not ("+p.predicate(True)+") then raise exception 'Unsafe dormant result';end if;\nend $dormant$;"
    return "write",body
def parse_scalar(raw):
    try:
        data=json.loads(raw)
        if isinstance(data,dict) and "rows" in data:data=data["rows"]
        if not isinstance(data,list) or len(data)!=1 or not isinstance(data[0],dict) or len(data[0])!=1:raise ValueError()
        val=next(iter(data[0].values()))
        if not isinstance(val,str):raise ValueError()
        return val
    except (ValueError,TypeError):
        h.fail("Unrecognized CLI result format; stop without printing raw output.")
def cli_owner(sql,allow_write=False,runner=subprocess.run):
    kind,body=classify(sql)
    if kind=="write" and not allow_write:h.fail("Read-only acceptance cannot write.")
    with tempfile.TemporaryDirectory(prefix="hag-management-") as directory:
        path=Path(directory)/"query.sql"
        fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,"w",encoding="utf-8") as f:f.write(body)
        # Do not pass the SQL or a password in argv. Target a fixed project ref,
        # not a linked repo or database URL. Use the owner's existing CLI login.
        args=["supabase","db","query","--remote="+h.REF,"--file",str(path),"--output","json","--agent=no","--yes"]
        env={k:v for k,v in os.environ.items() if not k.startswith("PG") and k not in ("SUPABASE_DB_PASSWORD","SUPABASE_DEBUG","DEBUG")}
        try:r=runner(args,env=env,text=True,capture_output=True,timeout=60,check=False)
        except (OSError,subprocess.TimeoutExpired):h.fail("Management CLI unavailable or timed out.")
        if r.returncode:
            err=r.stderr.lower()
            if "403" in err or "permission denied" in err or "forbidden" in err:h.fail("Management CLI permission denied.")
            if "401" in err or "unauthorized" in err:h.fail("Management CLI authentication required.")
            if "429" in err or "rate limit" in err:h.fail("Management CLI rate limited.")
            h.fail("Management SQL operation failed; raw output withheld.")
        if kind=="write":return ""
        return parse_scalar(r.stdout)
def preflight(owner,inventory):
    names=inventory()
    if names!=p.PRESERVE:h.fail("Expected exactly the original 18 secret names.")
    if owner(IDENTITY)!="postgres":h.fail("Unexpected Management SQL execution identity.")
    print("PASS: management SQL owner identity",flush=True)
    p.audits(owner,False)
    print("PASS: all disabled database preflight and permission audits",flush=True)
    print("PASS: original 18 secret names, no new runtime URLs",flush=True)
def self_test():
    from types import SimpleNamespace
    passwords={login:"a"*64 for login in p.NAMES}
    sql=p.transaction(passwords)
    kind,body=classify(sql)
    assert kind=="write" and body.startswith("do $dormant$ begin") and body.endswith("end $dormant$;")
    assert body.count(" nologin password 'SCRAM-SHA-256$")==8 and " login password " not in body
    for bad in (sql.replace(" nologin "," login ",1),sql+"select 1;",sql.replace(next(iter(p.NAMES)),"postgres",1),"select 1;"):
        try:classify(bad)
        except h.SetupError:pass
        else:raise AssertionError("unsafe query accepted")
    calls=[]
    def fake(args,**kwargs):
        assert "--remote="+h.REF in args and "--agent=no" in args and "--yes" in args
        path=Path(args[args.index("--file")+1]);assert path.stat().st_mode&0o777==0o600
        assert path.read_text() in (body,IDENTITY,p.check(False))
        assert "SUPABASE_DB_PASSWORD" not in kwargs["env"]
        calls.append(path)
        return SimpleNamespace(returncode=0,stdout='[{"result":"postgres"}]' if path.read_text()==IDENTITY else '[{"result":"PASS"}]',stderr="")
    assert cli_owner(IDENTITY,runner=fake)=="postgres"
    assert cli_owner(p.check(False),runner=fake)=="PASS"
    try:cli_owner(sql,runner=fake)
    except h.SetupError:pass
    else:raise AssertionError("write in check mode")
    assert cli_owner(sql,True,fake)==""
    assert len(calls)==3 and all(not x.exists() for x in calls)
    assert parse_scalar('{"rows":[{"result":"PASS"}]}')=="PASS"
    for raw in ("not JSON","[]",'[{"result":"PASS","other":"x"}]'):
        try:parse_scalar(raw)
        except h.SetupError:pass
        else:raise AssertionError("unexpected result accepted")
    p.self_test()
    print("PASS: Management CLI adapter, fixed target, private files, atomic dormant SQL, read-only mode and strict output parser")
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    a=parser.add_mutually_exclusive_group(required=True)
    a.add_argument("--self-test",action="store_true")
    a.add_argument("--check",action="store_true")
    a.add_argument("--approved-provision",action="store_true")
    args=parser.parse_args()
    if args.self_test:self_test();return
    helptext=h.run(["supabase","db","query","--help"],label="CLI query help")
    if not all(x in helptext for x in ("--remote","--file","--output","--yes","--agent")):h.fail("Installed CLI does not advertise required hosted query options.")
    h.cli_args("set")
    preflight(cli_owner,h.secret_names)
    if args.check:
        print("COMPLETE: Management API preflight only; no credential or database writes.")
        return
    if not sys.stdin.isatty() or input("Type HAG APPROVED MANAGEMENT PROVISIONING: ")!="HAG APPROVED MANAGEMENT PROVISIONING":h.fail("Not authorized.")
    p.provision(lambda sql:cli_owner(sql,True),h.secret_names,h.upload,HOST)
if __name__=="__main__":
    try:main()
    except h.SetupError as e:
        # All emitted messages come from fixed helper categories, not raw SQL/CLI output.
        print("STOP: "+str(e)+" Do not retry or delete secrets.",file=sys.stderr)
        sys.exit(1)
    except (OSError,KeyboardInterrupt):
        print("STOP: interrupted or unavailable; independently reconcile before retry.",file=sys.stderr)
        sys.exit(1)
