#!/usr/bin/env python3
"""Exact pilot SQL and orchestration against a disposable, loopback-only clone."""
import importlib.util
import os
from pathlib import Path
import re
import subprocess
import sys
from unittest.mock import patch

spec=importlib.util.spec_from_file_location("pilot",Path("release/gmail/private-dispatch-acceptance.py"))
p=importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)
if len(sys.argv)!=4:raise SystemExit("Disposable socket, port and pinned Deno required")
sock=Path(sys.argv[1]).resolve()
port=int(sys.argv[2])
deno=Path(sys.argv[3]).resolve()
assert deno.is_file()
source=Path("release/gmail/dispatch-diagnostic/core.mjs").read_text()
assert "export const ACL=`"+p.ACL+"`;" in source, "Diagnostic ACL diverged from reviewed local pilot"
assert sock.parent==Path("/tmp") and sock.name.startswith("hag-integrated-pg-") and (sock/f".s.PGSQL.{port}").is_socket()
env={k:v for k,v in os.environ.items() if not k.startswith("PG")}
db="hag_dispatch_qa"
password="fixture-only-existing-dispatch-password"
def command(args,sql,environment):
    r=subprocess.run(args,input=sql,env=environment,text=True,capture_output=True,timeout=20)
    if r.returncode:raise RuntimeError("Disposable pilot SQL error: "+r.stderr[-1500:])
    return r.stdout.strip()
def owner_raw(sql):
    return command(["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h",str(sock),"-p",str(port),"-d",db],sql,env)
actor=owner_raw("select current_user;")
assert re.fullmatch("[a-zA-Z_][a-zA-Z_0-9]*",actor)
# Only disposable fixture metadata/credential setup. No production data.
owner_raw("""create schema if not exists supabase_migrations;
create table supabase_migrations.schema_migrations(version text primary key);
insert into supabase_migrations.schema_migrations values('20261130104317'),('20261130141221'),('20261130220110');
insert into supabase_migrations.schema_migrations select 'fixture-'||n from generate_series(1,17)n;
select hag_private.gmail_store(0,'fixture-encrypted','v1');
alter role hag_gmail_dispatch_login nologin password 'fixture-only-existing-dispatch-password' valid until '2026-11-28T04:24:53.830637Z';
""")
digest=owner_raw("select md5(rolpassword) from pg_authid where rolname='hag_gmail_dispatch_login';")
def owner(sql,write=False):
    # The real entrypoint is pinned to postgres/project. Only the isolated
    # clone changes database/actor names; all other predicates are identical.
    return owner_raw(sql.replace("current_user='postgres'","current_user='"+actor+"'").replace("current_user<>'postgres'","current_user<>'"+actor+"'").replace("current_database()='postgres'","current_database()='"+db+"'"))
calls=[]
def probe(sql):
    calls.append(sql)
    tls=dict(env,PGHOSTADDR="127.0.0.1",PGPASSWORD=password,PGSSLMODE="verify-full",PGSSLROOTCERT=str(sock/"ca.crt"),PGGSSENCMODE="disable",PGCONNECT_TIMEOUT="5")
    q=sql.replace("current_database()='postgres'","current_database()='"+db+"'")
    # Actual PostgreSQL verify-full TLS, with local server certificate matching
    # the production hostname. No public network or provider.
    args=["psql","-X","-w","-qAt","-v","ON_ERROR_STOP=1","-h",p.HOST,"-p",str(port),"-U",p.LOGIN,"-d",db]
    return command(args,q,tls)
try:
    assert owner(p.CHECK)=="PASS"
    p.run_pilot(owner,probe)
    assert len(calls)==1
    assert owner(p.CHECK)=="PASS"
    assert owner_raw("select md5(rolpassword) from pg_authid where rolname='hag_gmail_dispatch_login';")==digest
    # Reject one additional direct grant; rollback before normal tests.
    owner_raw("grant execute on function hag_private.gmail_claim() to hag_gmail_dispatch;")
    assert owner(p.CHECK)=="FAIL"
    owner_raw("revoke execute on function hag_private.gmail_claim() from hag_gmail_dispatch;")
    assert owner(p.CHECK)=="PASS"
    def denied(sql):
        raise p.h.SetupError("Synthetic TLS failure")
    try:p.run_pilot(owner,denied)
    except p.h.SetupError:pass
    else:raise AssertionError("Failed TLS accepted")
    assert owner(p.CHECK)=="PASS"
    assert owner_raw("select md5(rolpassword) from pg_authid where rolname='hag_gmail_dispatch_login';")==digest
    def edge_probe(sql):
        # Existing pilot's same bounded activation/restoration orchestration.
        # Deno can reach ONLY the disposable loopback port and fixture CAs.
        assert sql==p.PROBE
        child={k:v for k,v in env.items() if k in ("PATH","HOME","DENO_DIR","LANG","LC_ALL")}
        child.update(HAG_TEST_PORT=str(port),HAG_TEST_CA=str(sock/"ca.crt"),HAG_TEST_WRONG_CA=str(sock/"wrong.crt"))
        # postgres.js reads default PG environment settings during initialization.
        # The child environment is explicitly scrubbed to fixture-only values.
        r=subprocess.run([str(deno),"run","--cached-only","--frozen","--config","release/gmail/deno.json","--no-prompt","--allow-env","--allow-read="+str(sock/"ca.crt")+","+str(sock/"wrong.crt"),"--allow-net=127.0.0.1:"+str(port),"tests/dispatch-diagnostic-tls.test.mjs"],env=child,text=True,capture_output=True,timeout=65)
        if r.returncode:raise RuntimeError("Disposable Deno diagnostic failed: "+r.stderr[-1500:])
        assert r.stdout.strip().startswith("PASS: real disposable Deno dispatch diagnostic TLS")
        print(r.stdout.strip())
        return "PASS"
    p.run_pilot(owner,edge_probe)
    assert owner(p.CHECK)=="PASS"
    assert owner_raw("select md5(rolpassword) from pg_authid where rolname='hag_gmail_dispatch_login';")==digest
finally:
    # Cluster-wide role used only by disposable CI; return to fixture baseline.
    owner_raw("alter role hag_gmail_dispatch_login nologin password null valid until 'infinity';")
print("PASS: real disposable PostgreSQL verify-full dispatch TLS, exact ACL, original expiry/verifier preservation, drift and failed-probe cleanup")
