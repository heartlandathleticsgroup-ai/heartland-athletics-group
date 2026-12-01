#!/usr/bin/env python3
"""Owner-local scheduler signing-key handoff, with no active workflow or send."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import secrets
import shutil
import sys

spec=importlib.util.spec_from_file_location("replacement",Path(__file__).with_name("private-dispatch-replace.py"))
r=importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)
h=r.h
d=r.d
KEY="HAG_GMAIL_WORKER_KEY"
REPO="heartlandathleticsgroup-ai/heartland-athletics-group"
ENV="hag-gmail-scheduler"
API="repos/"+REPO
MAIN="82b480391b85e811689d5e7b84de2b7373d55757"
EXPIRY="2026-12-31T17:08:53.762012Z"
CHECK=r.check(EXPIRY)

def gh(args,data=None):
    return h.run(["gh",*args],data=data,timeout=45,label="GitHub authenticated CLI operation")

def gh_json(path):
    try:return json.loads(gh(["api","--hostname","github.com",path]))
    except (ValueError,TypeError):h.fail("GitHub metadata response invalid.")

def policy_ok(branch,env,rules):
    return (isinstance(branch,dict) and branch.get("protected") is True
        and branch.get("commit",{}).get("sha")==MAIN
        and isinstance(env,dict) and env.get("name")==ENV
        and env.get("deployment_branch_policy")=={"protected_branches":False,"custom_branch_policies":True}
        and env.get("can_admins_bypass") is not True
        and isinstance(rules,dict) and rules.get("total_count")==1
        and isinstance(rules.get("branch_policies"),list) and len(rules["branch_policies"])==1
        and rules["branch_policies"][0].get("name")=="main"
        and rules["branch_policies"][0].get("type")=="branch")

def check_policy():
    if not policy_ok(gh_json(API+"/branches/main"),gh_json(API+"/environments/"+ENV),
                     gh_json(API+"/environments/"+ENV+"/deployment-branch-policies")):
        h.fail("Protected main or scheduler environment policy differs; no key changes.")

def gh_meta():
    data=gh_json(API+"/environments/"+ENV+"/secrets?per_page=100")
    try:
        rows=data["secrets"]
        if not isinstance(rows,list) or data["total_count"]!=len(rows):raise ValueError()
        result={}
        for item in rows:
            name=item["name"]; updated=item["updated_at"]
            if not isinstance(name,str) or not isinstance(updated,str) or name in result:raise ValueError()
            result[name]=updated
        return result
    except (ValueError,KeyError,TypeError):h.fail("GitHub environment secret metadata differs.")

def gh_upload(key):
    # stdin, not argv or shell interpolation. Never print secret or subprocess output.
    gh(["secret","set",KEY,"--repo",REPO,"--env",ENV],data=key)

def perform(owner,metadata,github_metadata,policy,upload_sb,upload_gh):
    if owner(CHECK)!="PASS":h.fail("Dormant runtime baseline differs.")
    policy()
    sb=metadata(); git=github_metadata()
    if KEY not in sb or KEY in git:h.fail("Expected existing Supabase key and empty target GitHub key slot.")
    key=secrets.token_hex(32)
    digest=hashlib.sha256(key.encode("ascii")).hexdigest()
    if digest in sb.values():h.fail("Signing key independence check failed.")
    if metadata()!=sb or github_metadata()!=git or owner(CHECK)!="PASS":h.fail("Preflight changed.")
    policy()
    # GitHub first, while existing Supabase key and all source locks remain untouched.
    # If one side fails, stop with both runtimes disabled; do not blindly rotate again.
    upload_gh(key)
    g_after=github_metadata()
    if KEY not in g_after or {k:v for k,v in g_after.items() if k!=KEY}!=git:h.fail("GitHub key metadata not verified; reconcile partial handoff.")
    if metadata()!=sb or owner(CHECK)!="PASS":h.fail("Baseline changed after GitHub upload.")
    policy()
    upload_sb({KEY:key})
    expected=dict(sb);expected[KEY]=digest
    if metadata()!=expected or github_metadata()!=g_after or owner(CHECK)!="PASS":h.fail("Handoff not verified; reconcile partial state.")
    policy()
    print("PASS: single Supabase signing key replaced; digest matches locally generated key; every other Supabase digest unchanged.")
    print("PASS: matching key submitted to main-only GitHub environment; other environment secret metadata unchanged.")
    print("PASS: Gmail connection preserved; enrollment, scheduler and sending remain disabled. Signed hosted acceptance still required.")

def self_test():
    b={"protected":True,"commit":{"sha":MAIN}}
    e={"name":ENV,"deployment_branch_policy":{"protected_branches":False,"custom_branch_policies":True}}
    z={"total_count":1,"branch_policies":[{"name":"main","type":"branch"}]}
    assert policy_ok(b,e,z)
    assert not policy_ok(b,{**e,"can_admins_bypass":True},z)
    assert not policy_ok(b,e,{"total_count":1,"branch_policies":[{"name":"*","type":"branch"}]})
    for fault in ("none","baseline","gh","sb","drift"):
        sb={KEY:"a"*64,"HAG_OTHER":"b"*64};g={};keys=[]
        def owner(q):
            assert q==CHECK
            return "FAIL" if fault=="baseline" else "PASS"
        def ug(k):
            assert len(k)==64
            if fault=="gh":h.fail("fixture")
            keys.append(k);g[KEY]="fixture-timestamp"
        def us(v):
            assert set(v)=={KEY} and v[KEY]==keys[0]
            if fault=="sb":h.fail("fixture")
            sb[KEY]=hashlib.sha256(v[KEY].encode()).hexdigest()
            if fault=="drift":sb["HAG_OTHER"]="c"*64
        try:perform(owner,lambda:dict(sb),lambda:dict(g),lambda:None,us,ug)
        except h.SetupError:assert fault!="none"
        else:assert fault=="none"
        if fault in ("baseline","gh"):assert not keys and sb[KEY]=="a"*64
    print("PASS: synthetic matching-key handoff, exact policy and partial-failure stop checks.")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    a=p.add_mutually_exclusive_group(required=True)
    a.add_argument("--self-test",action="store_true")
    a.add_argument("--approved-handoff",action="store_true")
    args=p.parse_args()
    if args.self_test:self_test();return
    if not sys.stdin.isatty():h.fail("Owner Terminal required.")
    for k in list(os.environ):
        if "DEBUG" in k.upper() or k.startswith("PG") or k in ("GH_HOST","SUPABASE_DB_PASSWORD"):os.environ.pop(k,None)
    if not shutil.which("gh"):h.fail("GitHub CLI not installed; no key changes.")
    gh(["auth","status","--hostname","github.com"])
    h.cli_args("set")
    perform(d.management,r.inventory,gh_meta,check_policy,h.upload,gh_upload)
if __name__=="__main__":
    try:main()
    except (h.SetupError,OSError,UnicodeError,KeyboardInterrupt) as e:
        print("STOP: "+(str(e) if isinstance(e,h.SetupError) else "Local interruption; reconcile partial state.")+" Do not retry.",file=sys.stderr)
        sys.exit(1)
