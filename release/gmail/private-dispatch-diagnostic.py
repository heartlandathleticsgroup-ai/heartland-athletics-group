#!/usr/bin/env python3
"""Review-only owner-local diagnostic HTTP adapter and locked package builder.
No hosted deployment or activation entrypoint. Never receives a DB password.
"""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import ssl
import tempfile
import urllib.request
import urllib.error

ROOT=Path(__file__).resolve().parent
URL="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-gmail-dispatch-diagnostic"
SLUG="hag-gmail-dispatch-diagnostic"
FILES=("dispatch-diagnostic/index.mjs","dispatch-diagnostic/core.mjs","runtime/driver.mjs","deno.json","deno.lock")
RELEASE_UNLOCKED=False
class DiagnosticError(Exception):pass
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None
def fail():
    raise DiagnosticError("Diagnostic unavailable; do not retry.")
def proof_digest(proof):
    if not isinstance(proof,str) or not re.fullmatch("[a-f0-9]{64}",proof):fail()
    return hashlib.sha256(proof.encode("ascii")).hexdigest()
def make_probe(proof,jwt,opener=None):
    # Real callers cannot use this review-only adapter to send requests.
    if opener is None and not RELEASE_UNLOCKED:fail()
    proof_digest(proof)
    if not isinstance(jwt,str) or len(jwt)>8192 or not re.fullmatch(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+",jwt):fail()
    if opener is None:
        opener=urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect(),urllib.request.HTTPSHandler(context=ssl.create_default_context()))
    spec=importlib.util.spec_from_file_location("dispatch_pilot",ROOT/"private-dispatch-acceptance.py")
    pilot=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pilot)
    used=False
    def probe(sql):
        nonlocal used
        if used or sql!=pilot.PROBE:fail()
        used=True
        try:
            req=urllib.request.Request(URL,data=proof.encode("ascii"),headers={"Content-Type":"application/octet-stream","Authorization":"Bearer "+jwt,"Accept":"application/json"},method="POST")
            with opener.open(req,timeout=15) as result:
                if result.status!=200 or result.geturl()!=URL:fail()
                body=result.read(129)
                if len(body)>128 or json.loads(body)!= {"outcome":"accepted"}:fail()
            return "PASS"
        except Exception:
            # Do not expose urllib errors, headers, proof, JWT or body.
            fail()
    return probe
def locked_package():
    # Private local review artifact, never deploys. No credential inputs.
    out=Path(tempfile.mkdtemp(prefix="hag-dispatch-diagnostic-review-"))
    os.chmod(out,0o700)
    fn=out/"supabase"/"functions"/SLUG
    for name in FILES:
        target=fn/name
        target.parent.mkdir(parents=True,exist_ok=True)
        target.write_bytes((ROOT/name).read_bytes())
        os.chmod(target,0o600)
    entry=(fn/FILES[0]).read_text()
    if "DISPATCH_DIAGNOSTIC_UNLOCKED=false;" not in entry or "const APPROVAL=null;" not in entry:fail()
    (out/"supabase"/"config.toml").write_text('project_id = "hag-dispatch-diagnostic-review"\n[functions.'+SLUG+']\nverify_jwt = true\nentrypoint = "./functions/'+SLUG+'/dispatch-diagnostic/index.mjs"\n')
    return out
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare-locked",action="store_true",required=True)
    parser.parse_args()
    print(locked_package())
if __name__=="__main__":
    try:main()
    except (DiagnosticError,OSError):
        raise SystemExit("STOP: local locked package unavailable.")
