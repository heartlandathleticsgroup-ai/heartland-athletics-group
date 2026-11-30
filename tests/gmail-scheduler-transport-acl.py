#!/usr/bin/env python3
"""Disposable catalog-only ACL model. No extension worker, network or hosted DB."""
import json
import os
from pathlib import Path
import subprocess
import sys

if len(sys.argv) != 3:
    raise SystemExit("Disposable socket and port required")
sock = Path(sys.argv[1]).resolve()
port = int(sys.argv[2])
if sock.parent != Path("/tmp") or not sock.name.startswith("hag-integrated-pg-") or not (sock / f".s.PGSQL.{port}").is_socket():
    raise SystemExit("Disposable integrated QA socket required")
env = {k: v for k, v in os.environ.items() if not k.startswith("PG")}
audit = Path("release/gmail/gmail-scheduler-transport-audit.sql").read_text()
def run(sql):
    r = subprocess.run(["psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1", "-h", str(sock), "-p", str(port), "-d", "hag_welcome_qa"], input=sql, text=True, capture_output=True, env=env, timeout=20)
    if r.returncode:
        raise RuntimeError("Disposable ACL test failed: " + r.stderr[-1200:])
    return [json.loads(x) for x in r.stdout.splitlines() if x.startswith("{")]
baseline, = run(audit)
assert baseline["decision"] == "blocked-extensions-uninstalled"
assert baseline["unexpectedRoleSchemaPairs"] == 0
# Model the documented platform PUBLIC grants on inert fixture objects.
# No real pg_net or pg_cron extension is installed or invoked.
modeled = run("""
begin;
create schema net;
create schema cron;
create table net.http_request_queue (id bigint generated always as identity, fixture text);
create table net._http_response (id bigint, fixture text);
create table cron.job (id bigint);
create function net.http_post(text,jsonb,jsonb,jsonb,integer) returns bigint language sql as 'select 0::bigint';
create function cron.schedule(text,text,text) returns bigint language sql as 'select 0::bigint';
grant usage on schema net to public;
grant all on all tables in schema net to public;
grant all on all sequences in schema net to public;
grant select on cron.job to public;
""" + audit + """
-- Removing only EXECUTE is insufficient when queue privileges remain.
revoke execute on function net.http_post(text,jsonb,jsonb,jsonb,integer) from public;
""" + audit + """
-- Removing only direct table/sequence grants is also insufficient when
-- the namespace and function privileges remain reachable.
revoke all on all tables in schema net from public;
revoke all on all sequences in schema net from public;
grant execute on function net.http_post(text,jsonb,jsonb,jsonb,integer) to public;
""" + audit + """
-- Model owner-side namespace isolation, not a proposed hosted REVOKE.
revoke usage on schema net from public;
""" + audit + """
-- A grant on cron exposes its function independently of net.
grant usage on schema cron to hag_gmail_scheduler_job;
""" + audit + """
rollback;
""")
assert len(modeled) == 5
for index in range(3):
    row = modeled[index]
    assert row["decision"] == "blocked-transport-access"
    assert row["unexpectedRoleSchemaPairs"] > 0
    assert any(a["role"] == "hag_gmail_control_login" and a["schema"] == "net" for a in row["unexpectedAccess"])
    assert any(a["role"] == "hag_gmail_scheduler_job" and a["schema"] == "net" for a in row["unexpectedAccess"])
assert modeled[1]["unexpectedRoleSchemaPairs"] > 0
assert modeled[3]["decision"] == "blocked-extensions-uninstalled"
assert modeled[3]["unexpectedRoleSchemaPairs"] == 0
assert modeled[4]["decision"] == "blocked-transport-access"
assert any(a["role"] == "hag_gmail_scheduler_job" and a["schema"] == "cron" for a in modeled[4]["unexpectedAccess"])
after, = run(audit)
assert after == baseline
print("PASS: real disposable PostgreSQL catalog ACL audit rejects modeled PUBLIC transport grants, partial revocation and direct cron access; rollback leaves extensions absent")
