#!/usr/bin/env python3
"""One bounded hosted email-only acceptance; no provider or enrollment access."""
import argparse
import datetime as dt
import importlib.util
import json
import os
from pathlib import Path
import re
import signal
import sys
import time
import urllib.request
import urllib.error

spec=importlib.util.spec_from_file_location("handoff",Path(__file__).with_name("private-scheduler-key-handoff.py"))
k=importlib.util.module_from_spec(spec)
spec.loader.exec_module(k)
h=k.h;d=k.d;r=k.r
MAIN="b66106342ee4011297473c76936b5e6e4d927de8"
WORKFLOW="email-signed-acceptance.yml"
EXPIRY=k.EXPIRY
GATEWAY="hag_subscription_gateway_login"
CHECK=k.CHECK
API="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/"
ORIGIN="https://heartlandathleticsgroup.com"

def enable_sql(deadline):
    end=d.valid_deadline(deadline)
    guard=d.BASE+" and exists(select 1 from pg_roles where rolname='"+d.LOGIN+"' and not rolcanlogin and rolvaliduntil='"+EXPIRY+"'::timestamptz and rolvaliduntil>clock_timestamp()) and exists(select 1 from pg_roles where rolname='"+GATEWAY+"' and not rolcanlogin and rolvaliduntil='infinity')"
    return ("do $accept$ begin if not ("+guard+") or '"+end+"'::timestamptz <= clock_timestamp()+interval '60 seconds' or '"+end+"'::timestamptz > clock_timestamp()+interval '300 seconds' then raise exception 'Unsafe acceptance baseline'; end if; "
            "alter role "+d.LOGIN+" login valid until '"+end+"'; alter role "+GATEWAY+" login valid until '"+end+"'; end $accept$;")
def restore_sql(deadline):
    end=d.valid_deadline(deadline)
    return ("do $restore$ begin if current_user<>'postgres' or not exists(select 1 from pg_roles where rolname='"+d.LOGIN+"' and (rolvaliduntil='"+end+"'::timestamptz or (not rolcanlogin and rolvaliduntil='"+EXPIRY+"'::timestamptz))) or not exists(select 1 from pg_roles where rolname='"+GATEWAY+"' and (rolvaliduntil='"+end+"'::timestamptz or (not rolcanlogin and rolvaliduntil='infinity'))) then raise exception 'Acceptance restoration drift';end if; "
            "alter role "+d.LOGIN+" nologin valid until '"+EXPIRY+"'; alter role "+GATEWAY+" nologin valid until 'infinity';end $restore$;")
TERMINATE="select case when not exists(select 1 from pg_roles where rolname in ('"+d.LOGIN+"','"+GATEWAY+"') and rolcanlogin) and coalesce(bool_and(pg_terminate_backend(pid,5000)),true) then 'PASS' else 'FAIL' end as result from pg_stat_activity where usename in ('"+d.LOGIN+"','"+GATEWAY+"') and pid<>pg_backend_pid() and not exists(select 1 from pg_roles where rolname in ('"+d.LOGIN+"','"+GATEWAY+"') and rolcanlogin);"

def check_main():
    b=k.gh_json(k.API+"/branches/main")
    env=k.gh_json(k.API+"/environments/"+k.ENV)
    rules=k.gh_json(k.API+"/environments/"+k.ENV+"/deployment-branch-policies")
    if b.get("commit",{}).get("sha")!=MAIN:h.fail("Main changed; stop before acceptance.")
    # Reuse exact already-approved environment policy predicate, substituting
    # only the independently verified main revision for its previous value.
    if not k.policy_ok({**b,"commit":{"sha":k.MAIN}},env,rules) or k.KEY not in k.gh_meta():
        h.fail("Scheduler environment policy or key slot differs.")
def runs():
    raw=k.gh(["run","list","--repo",k.REPO,"--workflow",WORKFLOW,"--branch","main","--event","workflow_dispatch","--limit","20","--json","databaseId,headSha,status,conclusion"])
    try:
        rows=json.loads(raw)
        if not isinstance(rows,list) or any(not isinstance(v.get("databaseId"),int) or not isinstance(v.get("headSha"),str) for v in rows):raise ValueError()
        return rows
    except (ValueError,TypeError,AttributeError):h.fail("Run metadata unrecognized.")
def workflow(deadline):
    old=runs()
    if any(v.get("status")!="completed" for v in old):h.fail("Existing acceptance run is active.")
    ids={v["databaseId"] for v in old}
    k.gh(["workflow","run",WORKFLOW,"--repo",k.REPO,"--ref","main"])
    # No retries, no logs, no request header or secret output.
    chosen=None
    while dt.datetime.now(dt.timezone.utc)<deadline-dt.timedelta(seconds=30):
        fresh=[v for v in runs() if v["databaseId"] not in ids]
        if len(fresh)>1 or any(v["headSha"]!=MAIN for v in fresh):h.fail("Acceptance run identity ambiguous.")
        if fresh:
            if chosen is not None and fresh[0]["databaseId"]!=chosen:h.fail("Acceptance run identity changed.")
            chosen=fresh[0]["databaseId"]
            if fresh[0].get("status")=="completed":
                if fresh[0].get("conclusion")!="success":h.fail("Signed hosted workflow failed; no retry.")
                try:
                    view=json.loads(k.gh(["run","view",str(chosen),"--repo",k.REPO,"--json","jobs,headSha,event,conclusion"]))
                    jobs=view["jobs"]
                    if view["headSha"]!=MAIN or view["event"]!="workflow_dispatch" or view["conclusion"]!="success" or len(jobs)!=1 or jobs[0]["name"]!="acceptance" or jobs[0]["conclusion"]!="success" or not any(step.get("name")=="Verify signed disabled admission" and step.get("conclusion")=="success" for step in jobs[0]["steps"]):raise ValueError()
                except (ValueError,TypeError,KeyError):h.fail("Signed acceptance step was not independently confirmed.")
                return chosen
        time.sleep(5)
    h.fail("Signed hosted workflow not confirmed before deadline; do not retry.")

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):return None
def catalog():
    opener=urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect())
    def call(action,origin=ORIGIN,suffix=""):
        req=urllib.request.Request(API+"hag-subscriptions"+suffix,data=json.dumps({"action":action}).encode("ascii"),method="POST",headers={"Content-Type":"application/json","Origin":origin})
        try:
            with opener.open(req,timeout=10) as resp:
                data=resp.read(8193)
                if len(data)>8192:h.fail("Catalog response too large.")
                return resp.status,data,resp.headers.get("Access-Control-Allow-Origin")
        except urllib.error.HTTPError as e:return e.code,b"",None
        except (OSError,ValueError):h.fail("Hosted gateway request failed.")
    for action,origin,suffix,expected in (("sport-subscribe",ORIGIN,"",400),("access",ORIGIN,"",400),("unsubscribe",ORIGIN,"/unsubscribe",403),("sport-catalog","https://example.invalid","",403)):
        if call(action,origin,suffix)[0]!=expected:h.fail("Acceptance route denial differs.")
    status,raw,cors=call("sport-catalog")
    try:
        v=json.loads(raw);rows=v["catalog"]
        if status!=200 or cors!=ORIGIN or not isinstance(rows,list) or not 1<=len(rows)<=40 or any(not isinstance(x,dict) or set(x)!={"code","label"} or not re.fullmatch("[a-z][a-z0-9-]{0,39}",x["code"]) or x["code"]=="all-sports" or not isinstance(x["label"],str) or not x["label"].strip() for x in rows) or len({x["code"] for x in rows})!=len(rows):raise ValueError()
    except (ValueError,TypeError,KeyError):h.fail("Hosted catalog response not accepted.")
    print("PASS: hosted gateway restricted identity, catalog and denial of enrollment/access/opt-out mutation.",flush=True)
def perform(owner,policy,probe,run,now=lambda:dt.datetime.now(dt.timezone.utc)):
    if owner(CHECK)!="PASS":h.fail("Dormant baseline differs.")
    policy()
    deadline=now()+dt.timedelta(seconds=300)
    end=deadline.strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    try:
        owner(enable_sql(end),True)
        probe()
        run_id=run(deadline)
    finally:
        try:
            owner(restore_sql(end),True)
            if owner(TERMINATE)!="PASS" or owner(CHECK)!="PASS":h.fail("Restoration verification failed.")
        except (Exception,KeyboardInterrupt):
            h.fail("CLEANUP UNCONFIRMED; restore exact two identities to NOLOGIN and original expiry, terminate only their sessions, and verify. No retry.")
    print("PASS: signed hosted admission denial and invalid-signature denial, GitHub run "+str(run_id)+".")
    print("PASS: both restricted logins restored to NOLOGIN, original validity, zero sessions; Gmail, scheduler and enrollment remain disabled.")
def self_test():
    fixed=dt.datetime(2026,12,1,12,tzinfo=dt.timezone.utc)
    end=(fixed+dt.timedelta(seconds=300)).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    for fault in ("none","baseline","enable","catalog","workflow","restore"):
        state={"active":False,"probe":0,"run":0}
        def owner(sql,write=False):
            if sql==CHECK:return "PASS" if not state["active"] and fault!="baseline" else "FAIL"
            if sql==TERMINATE:return "PASS" if not state["active"] else "FAIL"
            assert write
            if sql==enable_sql(end):
                state["active"]=True
                if fault=="enable":h.fail("fixture")
            elif sql==restore_sql(end):
                if fault=="restore":h.fail("fixture")
                state["active"]=False
            else:raise AssertionError("Unexpected SQL")
        def probe():
            assert state["active"]
            state["probe"]+=1
            if fault=="catalog":h.fail("fixture")
        def run(deadline):
            assert state["active"] and deadline>fixed
            state["run"]+=1
            if fault=="workflow":h.fail("fixture")
            return 123
        try:perform(owner,lambda:None,probe,run,lambda:fixed)
        except h.SetupError:assert fault!="none"
        else:assert fault=="none"
        if fault!="restore":assert not state["active"]
        assert state["run"]<=1
    print("PASS: bounded acceptance orchestration and failure cleanup (synthetic only).")
def main():
    p=argparse.ArgumentParser(description=__doc__)
    a=p.add_mutually_exclusive_group(required=True)
    a.add_argument("--self-test",action="store_true")
    a.add_argument("--approved-hosted",action="store_true")
    args=p.parse_args()
    if args.self_test:self_test();return
    if not sys.stdin.isatty():h.fail("Owner Terminal required.")
    for name in list(os.environ):
        if name.startswith("PG") or "DEBUG" in name.upper() or name in ("GH_HOST","SUPABASE_DB_PASSWORD"):os.environ.pop(name,None)
    signal.signal(signal.SIGTERM,lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
    perform(d.management,check_main,catalog,workflow)
if __name__=="__main__":
    try:main()
    except (h.SetupError,OSError,UnicodeError,KeyboardInterrupt) as e:
        print("STOP: "+(str(e) if isinstance(e,h.SetupError) else "Local interruption; reconcile exact dormant state.")+" Do not retry.",file=sys.stderr)
        sys.exit(1)
