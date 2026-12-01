import hashlib,json,subprocess,urllib.request,urllib.error,ssl
from pathlib import Path
# No credentials, personal addresses, real signup, provider calls or token.
# Verify the exact production source from an immutable reviewed commit.
site="https://heartlandathleticsgroup.com"
base="https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-subscriptions"
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None
opener=urllib.request.build_opener(NoRedirect())
def request(url,data=None,origin=None):
    headers={"User-Agent":"HAG-readonly-release-verification"}
    if origin: headers.update({"Origin":origin,"Content-Type":"application/json"})
    try:
        with opener.open(urllib.request.Request(url,data=data,headers=headers),timeout=15) as r:
            return r.status,r.read(1000001),r.headers
    except urllib.error.HTTPError as e: return e.code,b"",e.headers
revision="52a05a5c2c4d266203bb2987333d95483a7da60c"
files=["subscribe/email/index.html","subscribe/signup.mjs","subscribe/sport-contract.mjs","subscribe/consent.mjs","preferences/index.html","preferences/preferences.mjs","preferences/preferences.css","preferences/consent.mjs","privacy/index.html","terms/index.html","admin/email-optout.mjs"]
for f in files:
    path=f[:-10] if f.endswith("/index.html") else f
    status,raw,headers=request(site+"/"+path)
    expected=subprocess.check_output(["git","show",revision+":"+f])
    if status!=200 or raw!=expected: raise SystemExit("FAIL: published source unavailable or differs: "+f+" (HTTP "+str(status)+")")
    print("PASS: exact published "+f)
def post(action,origin=site):
    return request(base,json.dumps({"action":action}).encode(),origin)
status,raw,headers=post("sport-catalog")
if status!=200 or headers.get("Access-Control-Allow-Origin")!=site: raise SystemExit("FAIL: catalog status/CORS: "+str(status))
catalog=json.loads(raw)["catalog"]
assert isinstance(catalog,list) and 1<=len(catalog)<=40 and all(set(x)=={"code","label"} for x in catalog)
print("PASS: actual production runtime catalog and canonical CORS")
assert post("sport-catalog","https://example.invalid")[0]==403
assert post("sport-subscribe")[0]==400
assert post("access")[0]==400
print("PASS: wrong-origin and incomplete enrollment/access requests rejected; no personal information submitted")
