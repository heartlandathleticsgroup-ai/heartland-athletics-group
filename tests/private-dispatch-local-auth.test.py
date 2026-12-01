import base64
import importlib.util
import json
from pathlib import Path
spec=importlib.util.spec_from_file_location("a",Path("release/gmail/private-dispatch-local-auth.py"))
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
now=1796136000
subject="aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
session="bbbbbbbb-cccc-4ddd-8eee-ffffffffffff"
factor="cccccccc-dddd-4eee-8fff-aaaaaaaaaaaa"
challenge="dddddddd-eeee-4fff-8aaa-bbbbbbbbbbbb"
def token(aal,**extra):
    claims={"iss":a.AUTH,"role":"authenticated","aud":"authenticated","sub":subject,"session_id":session,"exp":now+3600,"aal":aal,**extra}
    return "fixture."+base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")+".signature"
first=token("aal1");second=token("aal2")
def denied(fn):
    try:fn()
    except a.f.Stop:return
    raise AssertionError("Unexpected success")
denied(lambda:a.auth_request("/signup",{},None))
denied(lambda:a.auth_request("/logout?scope=global",{},first))
denied(lambda:a.auth_request("/user",None))
for failure in ("none","factor","code","verify","aal","session","probe","logout"):
    inputs=iter(["fixture@example.invalid","fixture-password","123456" if failure!="code" else "bad"])
    calls=[]
    def prompt(*args,**kwargs):return next(inputs)
    def request(path,body,jwt=None):
        calls.append(path)
        if path=="/token?grant_type=password":
            assert body=={"email":"fixture@example.invalid","password":"fixture-password"} and jwt is None
            return {"access_token":first,"refresh_token":"fixture-refresh"}
        if path=="/user":
            assert jwt==first and body is None
            return {"id":subject,"factors":[] if failure=="factor" else [{"id":factor,"factor_type":"totp","status":"verified"}]}
        if path=="/factors/"+factor+"/challenge":
            assert jwt==first and body=={}
            return {"id":challenge}
        if path=="/factors/"+factor+"/verify":
            assert jwt==first and body=={"challenge_id":challenge,"code":"123456"}
            if failure=="verify":a.f.stop("fixture rejection")
            return {"access_token":first if failure=="aal" else token("aal2",session_id=challenge) if failure=="session" else second}
        if path=="/logout?scope=local":
            assert jwt in (first,second)
            if failure=="logout":a.f.stop("fixture cleanup failure")
            return {}
        raise AssertionError("Unexpected endpoint")
    def run():
        with a.signed_in(request,prompt,lambda:now) as jwt:
            assert jwt==second
            if failure=="probe":a.f.stop("fixture probe failure")
    if failure=="none":run()
    else:denied(run)
    assert calls.count("/token?grant_type=password")==1
    assert calls.count("/logout?scope=local")==1
    assert calls[-1]=="/logout?scope=local"
print("PASS: synthetic existing-account password/TOTP, AAL2/same-session screening, failure and local-only logout; no hosted I/O")
