#!/usr/bin/env python3
"""Owner-local normal sign-in for the locked diagnostic; no DevTools or token export.
Only the existing project's official Auth endpoints, password + existing TOTP,
and local-session logout. No new factors, keys, accounts, or settings.
"""
import importlib.util
import json
from pathlib import Path
import re
import sys
import time
import urllib.request
import uuid
from contextlib import contextmanager

ROOT=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("pilot",ROOT/"private-dispatch-final-pilot.py")
f=importlib.util.module_from_spec(spec);spec.loader.exec_module(f)
AUTH=f.ISSUER
# Same public key and project as the existing admin portal; never a secret key.
PUBLIC_KEY="sb_publishable_JeTzqF2gS0-pEHLs3VLOmg_GmK22bon"
UUID=r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
def exact_uuid(value):
    if not isinstance(value,str) or not re.fullmatch(UUID,value):f.stop("Unexpected Auth session or factor format.")
    return value
def auth_request(path,body,token=None,opener=None):
    # Fixed endpoint allowlist; no signup/reset/enrollment/refresh/email/SMS
    # endpoints, arbitrary URL, redirects, proxies, credentials in logs or argv.
    if path not in ("/token?grant_type=password","/logout?scope=local","/user") and not re.fullmatch(r"/factors/"+UUID+r"/(?:challenge|verify)",path):f.stop("Unexpected Auth route.")
    if path!="/token?grant_type=password" and not token:f.stop("Missing existing local session.")
    headers={"apikey":PUBLIC_KEY,"Accept":"application/json"}
    if token:headers["Authorization"]="Bearer "+token
    if path=="/user":
        if body is not None:f.stop("Unexpected Auth request body.")
        request=urllib.request.Request(AUTH+path,headers=headers,method="GET")
    else:
        headers["Content-Type"]="application/json"
        request=urllib.request.Request(AUTH+path,data=json.dumps(body,separators=(",",":")).encode(),headers=headers,method="POST")
    if opener is None:opener=f.make_opener()
    def operation():
        with opener.open(request,timeout=15) as response:
            if response.geturl()!=AUTH+path:f.stop("Unexpected Auth response route.")
            if path=="/logout?scope=local":
                if response.status!=204:f.stop("Local session logout not confirmed.")
                return {}
            if response.status!=200:f.stop("Auth request refused.")
            raw=response.read(65537)
            if len(raw)>65536:f.stop("Unexpected Auth response size.")
            result=json.loads(raw)
            if not isinstance(result,dict):f.stop("Unexpected Auth response.")
            return result
    try:return f.d.bounded(operation,20)
    except Exception:f.stop("Auth request failed; no retry or fallback. Raw details withheld.")
@contextmanager
def signed_in(request=auth_request,prompt=f.p.h.private_input,clock=time.time):
    # A fresh normal sign-in creates a separate Auth session. Existing browser
    # token is never inspected. Logout only this newly issued session in finally.
    email=prompt("Existing H.A.G. administrator email (hidden): ")
    password=prompt("Existing H.A.G. administrator password (hidden): ",trim=False)
    if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+",email) or not password:f.stop("Existing account sign-in input required.")
    token=None
    try:
        result=request("/token?grant_type=password",{"email":email,"password":password})
        password=None
        candidate=result.get("access_token")
        claims=f.user_claims(candidate,int(clock()))
        session=exact_uuid(claims.get("session_id"))
        subject=exact_uuid(claims.get("sub"))
        token=candidate
        result.clear()
        user=request("/user",None,token)
        if user.get("id")!=subject:f.stop("Unexpected authenticated user.")
        factors=[x for x in user.get("factors",[]) if x.get("factor_type")=="totp" and x.get("status")=="verified"]
        if len(factors)!=1:f.stop("Exactly one existing verified TOTP factor required; no enrollment.")
        factor=exact_uuid(factors[0].get("id"))
        challenge=exact_uuid(request("/factors/"+factor+"/challenge",{},token).get("id"))
        code=prompt("Current six-digit H.A.G. authenticator code (hidden): ")
        if not re.fullmatch(r"[0-9]{6}",code):f.stop("Invalid authenticator code format.")
        result=request("/factors/"+factor+"/verify",{"challenge_id":challenge,"code":code},token)
        code=None
        verified=result.get("access_token")
        claims=f.user_claims(verified,int(clock()))
        if claims.get("sub")!=subject or claims.get("session_id")!=session or claims.get("aal")!="aal2":f.stop("Existing MFA session not verified.")
        token=verified
        result.clear()
        yield token
    finally:
        password=None
        if token:
            try:request("/logout?scope=local",{},token)
            except Exception:f.stop("Temporary Auth session logout unconfirmed; no retry. Existing settings unchanged.")
            print("PASS: temporary local sign-in session signed out.")
def main():
    if sys.argv[1:]!=["--check-gateway"] or not sys.stdin.isatty():f.stop("Run only --check-gateway in your own interactive Terminal.")
    with signed_in() as token:
        f.gateway_check(token)
if __name__=="__main__":
    try:main()
    except f.Stop as exc:
        print("STOP: "+str(exc),file=sys.stderr);sys.exit(1)
    except (Exception,KeyboardInterrupt):
        print("STOP: local sign-in interrupted or unavailable. No raw output.",file=sys.stderr);sys.exit(1)
