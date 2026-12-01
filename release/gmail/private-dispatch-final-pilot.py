#!/usr/bin/env python3
"""Final isolated dispatch pilot candidate. All hosted write paths source-locked.
Only --check-gateway may contact the locked diagnostic, read-only.
Never handles a database password, management token, or new project secret.
"""
import argparse
import base64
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
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("diagnostic",ROOT/"private-dispatch-diagnostic.py")
d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
p=d.load_pilot()
PROJECT="unrqbfngcgvqnytxbtgj"
SLUG=d.SLUG
DIAGNOSTIC_ID="9ec16b18-fe39-42b4-89b7-191512f359b6"
ISSUER="https://"+PROJECT+".supabase.co/auth/v1"
LIVE_PILOT_UNLOCKED=False
# Exact existing ten functions, IDs, versions, JWT policy; no prune or bulk deployment.
EXISTING={
 "hag-subscriptions":("77437e30-94e3-43d8-9fe7-ba5f38e493cb",12,False),
 "hag-twilio-status":("886fae3e-6934-4a9c-93a7-0586f0baf79b",2,True),
 "hag-campaign-email":("5a7f6881-89f0-4254-b55f-587ba5e12cd2",2,True),
 "hag-campaign-sms":("fa34f2ea-1f97-40f3-879e-7d96c02c2dbf",2,True),
 "hag-campaign-status-review":("de8a47df-e760-4bb0-9112-3c1cf45e6dd7",2,True),
 "hag-twilio-inbound":("701fe21b-17b0-49ee-9a13-15108fd0c45c",2,True),
 "hag-admin-passkey":("810672db-2d97-43c1-b3d5-2ea44a064dad",12,False),
 "hag-gmail-control":("8f68ca5a-40ca-44dd-ac31-3a7a859ed624",14,False),
 "hag-gmail-sender-test":("8a5efb06-d506-4213-b7a2-ec9b5e826317",4,False),
 "hag-gmail-worker":("2fea6b9e-d6e4-4a2a-80f5-f30e39341455",14,False)}
class Stop(Exception):pass
def stop(message):raise Stop(message)
def ms():return int(time.time()*1000)
def user_claims(jwt,now,minimum=360):
    # Local screening only, NOT signature validation. The actual locked gateway
    # must accept this bearer alone. Refuse anon, service_role, expired and other projects.
    try:
        if not isinstance(jwt,str) or len(jwt)>8192 or not re.fullmatch(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+",jwt):raise ValueError()
        payload=jwt.split(".")[1]
        claims=json.loads(base64.urlsafe_b64decode(payload+"="*(-len(payload)%4)))
        if claims["iss"]!=ISSUER or claims["role"]!="authenticated" or claims["aud"]!="authenticated" or not re.fullmatch(r"[a-f0-9-]{36}",claims["sub"]) or type(claims["exp"]) is not int or claims["exp"]<now+minimum:raise ValueError()
        return claims
    except Exception:stop("Use a fresh existing H.A.G. signed-in user token, not an API key.")
def make_opener():
    return urllib.request.build_opener(urllib.request.ProxyHandler({}),d.NoRedirect(),urllib.request.HTTPSHandler(context=ssl.create_default_context()))
def http_once(body,jwt=None,opener=None):
    # Fixed route, no redirect, no API key fallback. No response/error text logged.
    if opener is None:opener=make_opener()
    headers={"Content-Type":"application/octet-stream","Accept":"application/json"}
    if jwt is not None:headers["Authorization"]="Bearer "+jwt
    req=urllib.request.Request(d.URL,data=body,headers=headers,method="POST")
    def call():
        try:r=opener.open(req,timeout=15)
        except urllib.error.HTTPError as e:r=e
        with r:
            if r.geturl()!=d.URL:stop("Unexpected response route.")
            data=r.read(129)
            if len(data)>128 and r.status!=401:stop("Unexpected response size.")
            return r.status,data
    try:return d.bounded(call,20)
    except Exception:stop("Diagnostic transport unavailable; do not retry automatically.")
def exact_response(response,status,outcome):
    try:return response[0]==status and len(response[1])<=128 and json.loads(response[1])=={"outcome":outcome}
    except Exception:return False
def gateway_check(jwt,request=http_once,clock=time.time,minimum=360):
    user_claims(jwt,int(clock()),minimum)
    if request(b"",None)[0]!=401:stop("No-authorization request was not denied; keep diagnostic locked.")
    if not exact_response(request(b"",jwt),503,"disabled"):stop("Existing user JWT did not reach the locked diagnostic; stop.")
    print("PASS: unauthenticated denial and existing H.A.G. user JWT locked response.")
def approval_window(proof,now):
    # 120s for deployment/readback; then absolute <=180s authorization.
    # No automatic extension or retry. Only synthetic proof in tests.
    return {"digest":d.proof_digest(proof),"notBefore":now+120000,"expires":now+300000}
def arm_local(folder,approval):
    # Modifies only temporary review files, not repository or hosted state.
    if set(approval)!={"digest","notBefore","expires"} or type(approval.get("notBefore")) is not int or type(approval.get("expires")) is not int or not re.fullmatch("[a-f0-9]{64}",approval.get("digest","")) or approval["expires"]-approval["notBefore"]!=180000:stop("Invalid approval window.")
    fn=folder/"supabase"/"functions"/SLUG
    for name in d.FILES:
        if (fn/name).read_bytes()!=(ROOT/name).read_bytes():stop("Local package drift.")
    entry=fn/d.FILES[0]
    original=entry.read_text()
    if original.count("DISPATCH_DIAGNOSTIC_UNLOCKED=false;")!=1 or original.count("const APPROVAL=null;")!=1:stop("Unexpected source lock.")
    armed=original.replace("DISPATCH_DIAGNOSTIC_UNLOCKED=false;","DISPATCH_DIAGNOSTIC_UNLOCKED=true;").replace("const APPROVAL=null;","const APPROVAL="+json.dumps(approval,separators=(",",":"))+";")
    entry.write_text(armed)
    return {name:hashlib.sha256((fn/name).read_bytes()).hexdigest() for name in d.FILES}
def inventory(rows,version=None):
    if not isinstance(rows,list) or len({x.get("slug") for x in rows})!=len(rows):stop("Unrecognized function inventory.")
    actual={x["slug"]:(x["id"],x["version"],x["verify_jwt"]) for x in rows}
    diagnostic=actual.pop(SLUG,None)
    if actual!=EXISTING:stop("Existing function inventory drift.")
    if version is None:
        if diagnostic is not None:stop("Diagnostic removal unconfirmed.")
    elif diagnostic!=(DIAGNOSTIC_ID,version,True):stop("Unexpected diagnostic identity/version/JWT.")
def cli(args,cwd,timeout=35,write=False):
    if write and not LIVE_PILOT_UNLOCKED:stop("Hosted mutation source-locked.")
    env={k:v for k,v in os.environ.items() if not k.startswith("PG") and k not in ("SUPABASE_DB_PASSWORD","SUPABASE_DEBUG","DEBUG","SUPABASE_YES")}
    try:r=subprocess.run(["supabase",*args],cwd=cwd,env=env,text=True,capture_output=True,timeout=timeout,check=False)
    except (OSError,subprocess.TimeoutExpired):stop("Management CLI unavailable or result uncertain.")
    if r.returncode:stop("Management CLI failed; raw output withheld.")
    return r.stdout
def verify_cli(folder):
    for verb,flags in {"list":("--remote","--output"),"download":("--remote","--use-api"),"deploy":("--remote","--use-api","--yes"),"delete":("--remote","--yes")}.items():
        help_text=cli(["functions",verb,"--help"],folder)
        if not all(flag in help_text for flag in flags):stop("Expected current CLI interface unavailable; do not guess flags.")
def list_functions(folder):
    try:return json.loads(cli(["functions","list","--remote="+PROJECT,"--output","json","--agent=no"],folder))
    except ValueError:stop("Unexpected function inventory format.")
def verify_download(target,expected):
    # The CLI may rebase the source tree around the function entrypoint.
    # Accept exactly one complete known layout, never search by basename.
    root=target/"supabase"/"functions"
    nested={name:SLUG+"/"+name for name in d.FILES}
    rebased={
        "dispatch-diagnostic/index.mjs":SLUG+"/index.mjs",
        "dispatch-diagnostic/core.mjs":SLUG+"/core.mjs",
        "runtime/driver.mjs":"runtime/driver.mjs",
        "deno.json":"deno.json",
        "deno.lock":"deno.lock"}
    if set(expected)!=set(d.FILES) or not root.is_dir():stop("Diagnostic source readback mismatch.")
    if any(x.is_symlink() for x in (target/"supabase",root)) or any(x.is_symlink() for x in root.rglob("*")):stop("Unexpected diagnostic source link.")
    actual={x.relative_to(root).as_posix() for x in root.rglob("*") if x.is_file()}
    matches=[]
    for label,layout in (("nested",nested),("CLI rebased",rebased)):
        required={v for k,v in layout.items() if k!="deno.lock"}
        if required<=actual<=set(layout.values()):
            matches.append((label,layout))
    if len(matches)!=1:stop("Diagnostic source readback layout mismatch.")
    label,layout=matches[0]
    for name,path in layout.items():
        if path not in actual:continue  # only the optional lock can be absent
        if hashlib.sha256((root/path).read_bytes()).hexdigest()!=expected[name]:
            stop("Diagnostic source bytes differ: "+name+".")
    print("PASS: "+label+" diagnostic source byte comparison; "+("lockfile matched." if layout["deno.lock"] in actual else "lockfile not returned."))
def readback(folder,expected,version):
    inventory(list_functions(folder),version)
    # Disposable source inspection, not a database or credential backup.
    with tempfile.TemporaryDirectory(prefix="hag-diagnostic-readback-") as tmp:
        target=Path(tmp)
        cli(["functions","download",SLUG,"--remote="+PROJECT,"--use-api","--agent=no"],target)
        verify_download(target,expected)
    inventory(list_functions(folder),version)
def deploy_armed(folder,manifest):
    inventory(list_functions(folder),1)
    cli(["functions","deploy",SLUG,"--remote="+PROJECT,"--use-api","--agent=no","--yes"],folder,timeout=55,write=True)
    readback(folder,manifest,2)
def remove_only_diagnostic(folder):
    rows=list_functions(folder)
    # Only exact diagnostic identity, v1 or v2; never delete another function.
    matches=[x for x in rows if x.get("slug")==SLUG]
    if not matches:
        inventory(rows,None);return
    version=matches[0]["version"]
    if version not in (1,2):stop("Unexpected diagnostic version; manual cleanup required.")
    inventory(rows,version)
    cli(["functions","delete",SLUG,"--remote="+PROJECT,"--agent=no","--yes"],folder,write=True)
    inventory(list_functions(folder),None)
def bounded_login(owner,probe,approval,clock=ms):
    # Exact existing owner SQL, with database expiry no later than the
    # challenge expiry. Require enough time for preflight, one request, cleanup.
    if owner(p.CHECK)!="PASS":stop("Dormant baseline changed.")
    now=clock()
    if not approval["notBefore"]<=now<=approval["expires"]-100000:stop("Insufficient approved window; do not extend.")
    deadline=dt.datetime.fromtimestamp(approval["expires"]/1000,dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    confirmed=False
    try:
        owner(p.enable_sql(deadline),True);confirmed=True
        if clock()>=approval["expires"]-25000:stop("Insufficient time for one probe.")
        if probe(p.PROBE)!="PASS":stop("Credential acceptance failed.")
    finally:
        try:
            owner(p.restore_sql(deadline),True)
            if owner(p.TERMINATE)!="PASS" or owner(p.CHECK)!="PASS" or not confirmed:stop("Uncertain restoration.")
        except (Exception,KeyboardInterrupt):
            stop("CLEANUP UNCONFIRMED: emergency SQL and after-deadline verification required; no retry.")
    print("PASS: private dispatch credential accepted; original NOLOGIN and expiry restored.")
def orchestrate(folder,jwt,proof,approval,owner,deploy,remove,request=http_once,clock=ms,sleep=time.sleep):
    if approval.get("digest")!=d.proof_digest(proof):stop("Challenge digest mismatch.")
    manifest=arm_local(folder,approval)
    deployed=False
    try:
        deploy(folder,manifest)
        deployed=True
        delay=max(0,(approval["notBefore"]-clock())/1000)
        if delay>120:stop("Clock or window drift.")
        if delay:sleep(delay)
        # Recheck claims before any temporary LOGIN, no refresh or fallback.
        user_claims(jwt,clock()//1000,180)
        used=False
        def probe(sql):
            nonlocal used
            if used or sql!=p.PROBE:stop("Unexpected probe.")
            used=True
            if not exact_response(request(proof.encode("ascii"),jwt),200,"accepted"):stop("Diagnostic unavailable; no retry.")
            return "PASS"
        bounded_login(owner,probe,approval,clock)
    finally:
        # Even if the deployment or response is ambiguous, attempt deletion
        # only by confirmed fixed identity. Independent final baseline check.
        cleanup=True
        try:remove(folder)
        except (Exception,KeyboardInterrupt):cleanup=False
        try:
            if owner(p.CHECK)!="PASS":cleanup=False
        except (Exception,KeyboardInterrupt):cleanup=False
        if not cleanup or not deployed:stop("CLEANUP UNCONFIRMED: verify exact diagnostic absence and dispatch role after the original deadline; no retry.")
    print("PASS: temporary diagnostic removed; dormant baseline verified.")
def main():
    ap=argparse.ArgumentParser(description=__doc__)
    modes=ap.add_mutually_exclusive_group(required=True)
    modes.add_argument("--check-gateway",action="store_true")
    modes.add_argument("--check-cli",action="store_true")
    modes.add_argument("--approved-pilot",action="store_true")
    args=ap.parse_args()
    if not sys.stdin.isatty():stop("Interactive owner Terminal required.")
    if args.approved_pilot and not LIVE_PILOT_UNLOCKED:stop("Pilot source-locked; separate exact approval required.")
    if args.check_cli:
        with tempfile.TemporaryDirectory(prefix="hag-diagnostic-cli-review-") as tmp:
            folder=Path(tmp);verify_cli(folder)
            expected={n:hashlib.sha256((ROOT/n).read_bytes()).hexdigest() for n in d.FILES}
            readback(folder,expected,1)
        print("PASS: fixed project CLI readback and exact v1 JWT/source inventory.");return
    jwt=p.h.private_input("Existing H.A.G. user access token (hidden; never paste into chat): ",trim=True)
    gateway_check(jwt)
    if args.check_gateway:return
    if input("Type HAG APPROVED PRIVATE DIAGNOSTIC PILOT: ")!="HAG APPROVED PRIVATE DIAGNOSTIC PILOT":stop("Pilot not confirmed.")
    # Never invoked while source-locked. Exact owner-approved source diff only.
    d.check_preflight()
    folder=d.locked_package()
    try:
        verify_cli(folder)
        readback(folder,{n:hashlib.sha256((ROOT/n).read_bytes()).hexdigest() for n in d.FILES},1)
        user_claims(jwt,int(time.time()),360)
        proof=secrets.token_hex(32)
        approval=approval_window(proof,ms())
        def interrupted(signum,frame):raise KeyboardInterrupt()
        signal.signal(signal.SIGTERM,interrupted)
        orchestrate(folder,jwt,proof,approval,p.management,deploy_armed,remove_only_diagnostic)
    finally:
        shutil.rmtree(folder)
if __name__=="__main__":
    try:main()
    except Stop as exc:
        print("STOP: "+str(exc),file=sys.stderr);sys.exit(1)
    except (Exception,KeyboardInterrupt):
        print("STOP: private pilot unavailable/interrupted; verify cleanup if attempted. No raw output.",file=sys.stderr);sys.exit(1)
