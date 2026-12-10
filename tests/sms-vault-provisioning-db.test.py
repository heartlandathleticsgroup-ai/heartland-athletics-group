"""Disposable PostgreSQL only; synthetic keys, encrypted stand-in Vault, libpq bind/log canary."""
import pathlib,subprocess,ctypes as c,ctypes.util,uuid,secrets,concurrent.futures,hmac,hashlib
DB="hag_sms_vault_provision_review"
base=["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def q(s):return subprocess.check_output(base+["-c",s],text=True,timeout=15).strip()
def run(s):subprocess.run(base,input=s,text=True,check=True,timeout=30)
def read(p):return pathlib.Path(p).read_text()
def lit(s):return "'"+str(s).replace("'","''")+"'"
lib=c.CDLL(ctypes.util.find_library("pq"))
for n,rest,args in [
 ("PQconnectdb",c.c_void_p,[c.c_char_p]),("PQstatus",c.c_int,[c.c_void_p]),("PQexec",c.c_void_p,[c.c_void_p,c.c_char_p]),
 ("PQexecParams",c.c_void_p,[c.c_void_p,c.c_char_p,c.c_int,c.c_void_p,c.POINTER(c.c_char_p),c.c_void_p,c.c_void_p,c.c_int]),
 ("PQresultStatus",c.c_int,[c.c_void_p]),("PQgetvalue",c.c_char_p,[c.c_void_p,c.c_int,c.c_int]),("PQclear",None,[c.c_void_p]),("PQfinish",None,[c.c_void_p])]:
    f=getattr(lib,n);f.restype=rest;f.argtypes=args
uid="00000000-0000-4000-8000-000000000111";sid="00000000-0000-4000-8000-000000000112"
ctx="set session authorization authenticator; set role authenticated; set fixture.uid="+lit(uid)+"; set fixture.sid="+lit(sid)+"; set fixture.aal='aal2';"
def call(id,keys,context=ctx):
    conn=lib.PQconnectdb(("host=/var/run/postgresql dbname="+DB).encode())
    try:
        assert lib.PQstatus(conn)==0
        # Session-local settings, deliberately log query text while omitting parameter values.
        res=lib.PQexec(conn,("set log_statement='all'; set log_parameter_max_length=0; set log_parameter_max_length_on_error=0; "+context).encode())
        assert lib.PQresultStatus(res)==1;lib.PQclear(res)
        args=[id,*keys]; arr=(c.c_char_p*5)(*[v.encode() for v in args])
        res=lib.PQexecParams(conn,b"select public.hag_sms_vault_provision_commit($1::uuid,$2,$3,$4,$5) /* HAG_PROVISION_CANARY */",5,None,arr,None,None,0)
        try:
            assert lib.PQresultStatus(res)==2,"unexpected database result"
            return lib.PQgetvalue(res,0,0).decode()
        finally:lib.PQclear(res)
    finally:lib.PQfinish(conn)
subprocess.run(["createdb","-h","/var/run/postgresql","-T","hag_sms_catalog_review",DB],check=True,timeout=15)
try:
    roles=["authenticator","hag_campaign_sms_login","hag_campaign_receipts_login","hag_sms_intake_login","hag_sms_dispatch_login","hag_sms_inbound_login","hag_sms_receipts_login"]
    for role in roles:
        if q("select count(*) from pg_roles where rolname="+lit(role))=="0":q("create role "+role+" nologin noinherit")
    # Cluster roles shared across local fixtures: change only inside this test and restore exact attributes.
    original=q("select json_agg(json_build_array(rolname,rolcanlogin,rolvaliduntil)) from pg_roles where rolname in ("+",".join(map(lit,roles[1:]))+")")
    import json
    originals=json.loads(original)
    for role in roles[1:]:q("alter role "+role+" nologin valid until '2000-01-01 UTC'")
    q("grant anon,authenticated to authenticator")
    run(read("tests/sms-identity-admin-auth-fixture.sql"))
    run(read("release/sms/fixed-rpc-intake-acceptance.sql"))
    # Use the exact verifier and nonce DDL; machine operations remain absent in this fixture.
    machine=read("release/sms/fixed-rpc-machine-candidate.sql")
    run(machine[machine.index("create table hag_private.sms_fixed_rpc_verifiers"):machine.index("-- Fixed proof")])
    run("""
create schema vault;
create table vault.secrets(id uuid primary key default gen_random_uuid(),name text unique,secret bytea);
create function vault.create_secret(new_secret text,new_name text,new_description text,new_key_id uuid) returns uuid language plpgsql as $v$
declare i uuid;
begin
 if current_setting('fixture.fail_vault',true)='yes' and new_name like '%campaign' then raise exception 'synthetic failure';end if;
 insert into vault.secrets(name,secret) values(new_name,extensions.pgp_sym_encrypt(new_secret,'fixture encryption only')) returning id into i;return i;
end$v$;
revoke all on schema vault from public,anon,authenticated,service_role;
revoke all on vault.secrets from public,anon,authenticated,service_role;
""")
    run(read("release/sms/vault-provisioning-candidate.sql"))
    for role in ("anon","authenticated","service_role"):
        assert q("select has_function_privilege("+lit(role)+",'public.hag_sms_vault_provision_commit(uuid,text,text,text,text)','EXECUTE')")=="f"
        assert q("select has_function_privilege("+lit(role)+",'hag_private.sms_vault_provision_rollback(uuid)','EXECUTE')")=="f"
    q("grant execute on function public.hag_sms_vault_provision_ready(uuid),hag_private.sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text),hag_private.sms_vault_provision_commit(uuid,text,text,text,text),public.hag_sms_fixed_acceptance(),hag_private.sms_fixed_acceptance() to authenticated")
    def ticket(expired=False,prefix=None):
        t=str(uuid.uuid4())
        if prefix:t=prefix+t[8:]
        else:
            while t.startswith(('cafe0000-','cafe0001-')):t=str(uuid.uuid4())
        issued="clock_timestamp()-interval '2 minutes'" if expired else "clock_timestamp()"
        expiry="clock_timestamp()-interval '1 minute'" if expired else "clock_timestamp()+interval '2 minutes'"
        q("insert into hag_private.sms_vault_provision_authorization(id,owner_id,session_id,issued_at,expires_at) values("+",".join([lit(t),lit(uid),lit(sid),issued,expiry])+")");return t
    def count():return q("select count(*) from vault.secrets")
    def fixture_keys(t):
        v=t.replace("-","")
        return [hmac.new((v if l in ("inbound","receipts") else v[::-1]).encode(),("HAG fixed SMS RPC v1:"+l).encode(),hashlib.sha256).hexdigest() for l in ("inbound","receipts","ack","campaign")]
    # Even privileged ordinary ticket issuance cannot create a genuine authorization.
    try:ticket()
    except subprocess.CalledProcessError:pass
    else:raise AssertionError("noncanary ticket accepted")
    rejected=str(uuid.uuid4())
    while rejected.startswith(("cafe0000-","cafe0001-")):rejected=str(uuid.uuid4())
    keys=[secrets.token_hex(32) for _ in range(4)]
    assert q(ctx+"select public.hag_sms_vault_provision_ready("+lit(rejected)+")")=="f"
    assert q(ctx+"select hag_private.sms_vault_provision_ready("+lit(rejected)+")")=="f"
    assert call(rejected,keys)=="f"
    assert q(ctx+"select hag_private.sms_vault_provision_commit("+lit(rejected)+",'a','b','c','d')")=="f"
    assert count()=="0"
    t=ticket(prefix="cafe0000"); ck=fixture_keys(t)
    assert call(t,ck,ctx.replace("'aal2'","'aal1'"))=="f"
    assert call(t,ck,ctx.replace(sid,str(uuid.uuid4())))=="f"
    expired=ticket(True,"cafe0000");assert call(expired,fixture_keys(expired))=="f"
    assert q(ctx+"select public.hag_sms_vault_provision_ready("+lit(t)+")")=="t"
    q("update hag_private.sms_budget_limits set daily_segments=1");assert call(t,ck)=="f";q("update hag_private.sms_budget_limits set daily_segments=0")
    bad=ticket(prefix="cafe0000");assert call(bad,[ck[0]]*4)=="f";assert call(bad,fixture_keys(bad))=="f"
    fail=ticket(prefix="cafe0000"); fk=fixture_keys(fail)
    assert call(fail,fk,ctx+"set fixture.fail_vault='yes';")=="f";assert count()=="0";assert call(fail,fk)=="f"
    fault=ticket(prefix="cafe0001"); ik=fixture_keys(fault)
    assert call(fault,ik)=="f";assert count()=="0";assert call(fault,ik)=="f"
    wrong=ticket(prefix="cafe0000");assert call(wrong,ck)=="f";assert count()=="0"
    with concurrent.futures.ThreadPoolExecutor(2) as pool:results=list(pool.map(lambda _:call(t,ck),range(2)))
    assert sorted(results)==["f","t"];assert count()=="4"
    assert q("select count(*) from vault.secrets where name like 'hag_sms_canary_v1_%'")=="4"
    assert q("select count(*) from hag_private.sms_fixed_rpc_verifiers")=="0"
    assert q("select count(*) from vault.secrets where length(extensions.pgp_sym_decrypt(secret,'fixture encryption only'))=64")=="4"
    assert call(t,ck)=="f"
    q("update hag_private.sms_fixed_rpc_gate set machine_enabled=true");assert q("select hag_private.sms_vault_provision_rollback("+lit(t)+")")=="f";q("update hag_private.sms_fixed_rpc_gate set machine_enabled=false")
    assert q("select hag_private.sms_vault_provision_rollback("+lit(t)+")")=="t";assert count()=="0"
    assert q("select hag_private.sms_vault_provision_rollback("+lit(t)+")")=="f";assert call(t,ck)=="f"
    assert q(ctx+"select public.hag_sms_fixed_acceptance()")=="t"
    unused=ticket(prefix="cafe0000")
    run(read("release/sms/vault-provisioning-canary-cleanup.sql"))
    assert q("select count(*) from hag_private.sms_vault_provision_authorization where consumed_at is null")=="0"
    for role in ("anon","authenticated","service_role"):
        for sig in ("public.hag_sms_vault_provision_ready(uuid)","public.hag_sms_vault_provision_commit(uuid,text,text,text,text)","hag_private.sms_vault_provision_ready(uuid)","hag_private.sms_vault_provision_commit(uuid,text,text,text,text)"):
            assert q("select has_function_privilege("+lit(role)+","+lit(sig)+",'EXECUTE')")=="f"
    assert q(ctx+"select public.hag_sms_fixed_acceptance()")=="t"
    keys+=ck+fk+ik
    logs=b"".join(p.read_bytes() for p in pathlib.Path("/var/log/postgresql").glob("*.log"))
    assert b"HAG_PROVISION_CANARY" in logs,"local parameter log evidence missing"
    assert not any(k.encode() in logs for k in keys),"synthetic parameter leaked into local database logs"
    print("PASS: admin/session/expiry denial, concurrent single-use, atomic encrypted fixture storage, failure rollback, exact owner rollback, parameterized local log canary; existing diagnostic intact")
finally:
    if "originals" in locals():
        for role,login,until in originals:
            q("alter role "+role+(" login" if login else " nologin")+" valid until "+lit(until or "infinity"))
    subprocess.run(["dropdb","-h","/var/run/postgresql",DB],check=True,timeout=15)
