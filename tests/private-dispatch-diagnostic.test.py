import importlib.util
import json
from pathlib import Path
import shutil
import urllib.error
spec=importlib.util.spec_from_file_location("diag",Path("release/gmail/private-dispatch-diagnostic.py"))
d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
p_spec=importlib.util.spec_from_file_location("pilot",Path("release/gmail/private-dispatch-acceptance.py"))
p=importlib.util.module_from_spec(p_spec);p_spec.loader.exec_module(p)
proof="0123456789abcdef"*4
jwt="fixture.header.signature"
class Response:
    def __init__(self,status=200,body=b'{"outcome":"accepted"}',url=d.URL):
        self.status=status;self.body=body;self.url=url
    def __enter__(self):return self
    def __exit__(self,*args):pass
    def geturl(self):return self.url
    def read(self,n):assert n==129;return self.body[:n]
class Opener:
    def __init__(self,response):self.response=response;self.calls=0
    def open(self,req,timeout):
        self.calls+=1
        assert req.full_url==d.URL and req.method=="POST" and timeout==15
        assert req.data==proof.encode("ascii")
        assert req.get_header("Authorization")=="Bearer "+jwt
        assert req.get_header("Content-type")=="application/octet-stream"
        if isinstance(self.response,Exception):raise self.response
        return self.response
def denied(f):
    try:f()
    except d.DiagnosticError as e:assert str(e)=="Diagnostic unavailable; do not retry."
    else:raise AssertionError("Expected diagnostic refusal")
assert not d.RELEASE_UNLOCKED
denied(lambda:d.make_probe(proof,jwt))
denied(lambda:d.make_probe("bad",jwt,Opener(Response())))
denied(lambda:d.make_probe(proof,"bad",Opener(Response())))
o=Opener(Response())
probe=d.make_probe(proof,jwt,o)
denied(lambda:probe("select 1"))
assert o.calls==0
assert probe(p.PROBE)=="PASS"
denied(lambda:probe(p.PROBE))
assert o.calls==1
for result in [Response(503),Response(200,b'{"outcome":"accepted","secret":"fixture"}'),Response(200,b'x'*129),Response(200,b'not json'),Response(200,url="https://invalid.example"),urllib.error.URLError(proof)]:
    o=Opener(result);probe=d.make_probe(proof,jwt,o)
    denied(lambda:probe(p.PROBE));denied(lambda:probe(p.PROBE));assert o.calls==1
assert d.NoRedirect().redirect_request(None,None,302,None,None,"https://invalid.example") is None
out=d.locked_package()
try:
    folder=out/"supabase"/"functions"/d.SLUG
    assert sorted(str(f.relative_to(folder)) for f in folder.rglob("*") if f.is_file())==sorted(d.FILES)
    for f in d.FILES:assert (folder/f).read_bytes()==(d.ROOT/f).read_bytes()
    assert "verify_jwt = true" in (out/"supabase"/"config.toml").read_text()
    assert "DISPATCH_DIAGNOSTIC_UNLOCKED=false;" in (folder/d.FILES[0]).read_text()
    assert out.stat().st_mode & 0o777==0o700
finally:shutil.rmtree(out)
print("PASS: locked diagnostic package, fixed local probe, response bounds/redaction, redirect refusal and no retry; no hosted I/O")
