import base64
import datetime as dt
import importlib.util
import json
from pathlib import Path
import shutil
from unittest.mock import patch
spec=importlib.util.spec_from_file_location("f",Path("release/gmail/private-dispatch-final-pilot.py"))
f=importlib.util.module_from_spec(spec);spec.loader.exec_module(f)
now=1796136000000
proof="0123456789abcdef"*4
claims={"iss":f.ISSUER,"role":"authenticated","aud":"authenticated","sub":"aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee","exp":now//1000+3600}
def jwt(c=claims):
    b=base64.urlsafe_b64encode(json.dumps(c).encode()).decode().rstrip("=")
    return "fixture."+b+".signature"
def denied(operation):
    try:operation()
    except f.Stop:return
    else:raise AssertionError("Unexpected acceptance")
assert not f.LIVE_PILOT_UNLOCKED
denied(lambda:f.cli(["functions","delete",f.SLUG],Path("."),write=True))
for c in [{**claims,"role":"service_role"},{**claims,"role":"anon"},{**claims,"iss":"https://elsewhere.invalid/auth/v1"},{**claims,"exp":now//1000+10}]:
    denied(lambda:f.user_claims(jwt(c),now//1000))
calls=[]
def gateway(body,token):
    calls.append((body,token))
    return (401,b'{"message":"Missing authorization"}') if token is None else (503,b'{"outcome":"disabled"}')
f.gateway_check(jwt(),gateway,lambda:now/1000)
assert calls==[(b"",None),(b"",jwt())]
denied(lambda:f.gateway_check(jwt(),lambda body,token:(503,b'{"outcome":"disabled"}'),lambda:now/1000))
rows=[{"slug":name,"id":i,"version":v,"verify_jwt":j} for name,(i,v,j) in f.EXISTING.items()]
diag={"slug":f.SLUG,"id":f.DIAGNOSTIC_ID,"version":1,"verify_jwt":True}
f.inventory(rows+[diag],1);f.inventory(rows,None)
denied(lambda:f.inventory(rows+[{**diag,"verify_jwt":False}],1))
denied(lambda:f.inventory(rows+[{**diag,"id":"wrong"}],1))
denied(lambda:f.inventory(rows+[diag],None))
denied(lambda:f.inventory(rows[:-1]+[diag],1))
# Cleanup targets exactly one known diagnostic, never prune or other function.
with patch.object(f,"list_functions",side_effect=[rows+[diag],rows]),patch.object(f,"cli",return_value="") as cli:
    f.remove_only_diagnostic(Path("."))
    assert cli.call_count==1
    assert cli.call_args.args[0][:3]==["functions","delete",f.SLUG] and cli.call_args.kwargs["write"]
with patch.object(f,"list_functions",return_value=rows+[{**diag,"id":"wrong"}]),patch.object(f,"cli") as cli:
    denied(lambda:f.remove_only_diagnostic(Path(".")));cli.assert_not_called()
for failure in ("none","deploy","probe","restore","remove","expiry"):
    folder=f.d.locked_package()
    approval=f.approval_window(proof,now)
    assert approval["expires"]-approval["notBefore"]==180000
    clock=[now]
    state={"active":False,"removed":False,"calls":[]}
    deadline=dt.datetime.fromtimestamp(approval["expires"]/1000,dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
    def owner(sql,write=False):
        state["calls"].append(sql)
        if sql==f.p.CHECK:return "FAIL" if state["active"] else "PASS"
        if sql==f.p.enable_sql(deadline):
            assert write and not state["active"]
            state["active"]=True
        elif sql==f.p.restore_sql(deadline):
            assert write
            if failure=="restore":raise f.Stop("fixture restore failure")
            state["active"]=False
        elif sql==f.p.TERMINATE:
            assert not state["active"]
            return "PASS"
        else:raise AssertionError("Unexpected SQL")
    def deploy(path,manifest):
        assert path==folder and len(manifest)==5
        entry=(folder/"supabase"/"functions"/f.SLUG/f.d.FILES[0]).read_text()
        assert "DISPATCH_DIAGNOSTIC_UNLOCKED=true;" in entry and proof not in entry
        assert approval["digest"] in entry and str(approval["expires"]) in entry
        state["calls"].append("deploy")
        if failure=="deploy":raise f.Stop("uncertain deployment")
        if failure=="expiry":clock[0]=approval["expires"]-99000
    def remove(path):
        state["calls"].append("remove")
        if failure=="remove":raise f.Stop("fixture removal failure")
        state["removed"]=True
    def request(body,token):
        assert state["active"] and body==proof.encode() and token==jwt()
        state["calls"].append("probe")
        return (503,b'{"outcome":"unavailable"}') if failure=="probe" else (200,b'{"outcome":"accepted"}')
    def sleep(seconds):clock[0]+=int(seconds*1000)
    try:
        if failure=="none":f.orchestrate(folder,jwt(),proof,approval,owner,deploy,remove,request,lambda:clock[0],sleep)
        else:denied(lambda:f.orchestrate(folder,jwt(),proof,approval,owner,deploy,remove,request,lambda:clock[0],sleep))
        assert state["calls"].count("probe")<=1
        assert state["calls"].count("remove")==1
        assert state["calls"][-1]==f.p.CHECK
        if failure in ("deploy","expiry"):assert not any("alter role" in c for c in state["calls"])
        if failure!="restore":assert not state["active"]
        if failure!="remove":assert state["removed"]
    finally:shutil.rmtree(folder)
print("PASS: final pilot synthetic private package, exact JWT gate and identity inventory, deadline, one probe, restoration, uncertain deployment and isolated deletion")

# Reproduce the actual owner CLI download layout exactly. No hosted I/O.
import tempfile
import hashlib
expected={n:hashlib.sha256((f.ROOT/n).read_bytes()).hexdigest() for n in f.d.FILES}
layouts=[
    {n:f.SLUG+"/"+n for n in f.d.FILES},
    {"dispatch-diagnostic/index.mjs":f.SLUG+"/index.mjs",
     "dispatch-diagnostic/core.mjs":f.SLUG+"/core.mjs",
     "runtime/driver.mjs":"runtime/driver.mjs",
     "deno.json":"deno.json","deno.lock":"deno.lock"}]
for layout in layouts:
    for fault in ("none","with-lock","missing-config","changed-code","bad-lock","extra","mixed","symlink"):
        with tempfile.TemporaryDirectory() as tmp:
            target=Path(tmp)
            root=target/"supabase/functions"
            for name,relative in layout.items():
                if name=="deno.lock" and fault not in ("with-lock","bad-lock"):continue
                if name=="deno.json" and fault=="missing-config":continue
                file=root/relative
                file.parent.mkdir(parents=True,exist_ok=True)
                file.write_bytes((f.ROOT/name).read_bytes())
            # CLI management metadata is outside the source tree.
            metadata=target/"supabase/.temp/linked-project.json"
            metadata.parent.mkdir(parents=True)
            metadata.write_text("{}")
            if fault=="changed-code":
                (root/layout["runtime/driver.mjs"]).write_text("// changed")
            if fault=="bad-lock":(root/layout["deno.lock"]).write_text("{}")
            if fault=="extra":(root/"extra.mjs").write_text("// unexpected")
            if fault=="mixed":
                other=layouts[1] if layout==layouts[0] else layouts[0]
                file=root/other["dispatch-diagnostic/index.mjs"]
                file.parent.mkdir(parents=True,exist_ok=True)
                file.write_bytes((f.ROOT/"dispatch-diagnostic/index.mjs").read_bytes())
            if fault=="symlink":
                file=root/layout["runtime/driver.mjs"]
                file.unlink()
                file.symlink_to(f.ROOT/"runtime/driver.mjs")
            if fault in ("none","with-lock"):f.verify_download(target,expected)
            else:denied(lambda:f.verify_download(target,expected))
print("PASS: exact original and owner-observed rebased CLI layouts; missing, altered, mixed, extra, symlink and bad lock sources denied")
