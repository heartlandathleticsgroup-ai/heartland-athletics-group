#!/usr/bin/env python3
"""Isolated socket-only multi-session race tests. Never connect to hosted DB."""
import concurrent.futures
import os
from pathlib import Path
import subprocess
import sys
import threading

sock=Path(sys.argv[1]).resolve()
if len(sys.argv)!=2 or sock.parent!=Path("/tmp") or not sock.name.startswith("hag-release-pg-") or not (sock/".s.PGSQL.5432").is_socket():
    raise SystemExit("Isolated QA socket required")
env={k:v for k,v in os.environ.items() if not k.startswith("PG")}
def run(args,stdin=None):
    r=subprocess.run(args,input=stdin,text=True,capture_output=True,env=env,timeout=25)
    if r.returncode: raise RuntimeError("Isolated SQL failed: "+r.stderr[-1000:])
    return r.stdout.strip()
def query(db,sql):
    return run(["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h",str(sock),"-d",db],sql)
def race(db,left,right):
    barrier=threading.Barrier(2)
    def contender(sql):
        barrier.wait(timeout=5)
        result=query(db,"begin; set local statement_timeout='10s'; "+sql+"; select pg_sleep(0.25); commit;")
        return [x for x in result.splitlines() if x in ("t","f")]
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        a,b=ex.submit(contender,left),ex.submit(contender,right)
        assert sorted(a.result()+b.result())==["f","t"],"Shared cap permitted wrong number of starts"
def fixture(db,file):
    run(["createdb","-h",str(sock),"-T","hag_release_qa",db])
    query(db,Path(file).read_text())
def drop(db):
    run(["dropdb","-h",str(sock),db])
for db,file in [("hag_campaign_sms_race_qa","tests/campaign-race-sms-setup.sql"),("hag_campaign_email_race_qa","tests/campaign-race-email-setup.sql")]:
    fixture(db,file)
    try:
        if "sms" in db:
            race(db,
              "select hag_private.campaign_start_rendered(q.ticket,q.review_id,q.revision,q.method_id,q.channel,c.destination,'Heartland Athletics Group: Body Reply STOP to opt out. HELP for help.',null) from hag_private.campaign_delivery_queue q join hag_private.hag_contact_methods c on c.id=q.method_id where q.state='reserved'",
              "select hag_private.sms_ack_start(ticket) from hag_private.sms_confirmation_outbox where state='reserved'")
            assert query(db,"select coalesce((select sum(units) from hag_private.campaign_unit_reservations),0)+coalesce((select sum(segments) from hag_private.sms_budget_reservations),0)<=10")=="t"
        else:
            race(db,
              "select hag_private.campaign_prepare_email(q.ticket,q.review_id,q.revision,q.method_id,c.destination,g.generation) is not null from hag_private.campaign_delivery_queue q join hag_private.hag_contact_methods c on c.id=q.method_id cross join hag_private.gmail_connection g where q.state='reserved'",
              "select hag_private.gmail_reserve(id,lease,repeat('a',64),'fixture') is not null from hag_private.subscription_email_outbox where state='leased'")
            assert query(db,"select sum(reserved)=2 from hag_private.subscription_email_quota")=="t"
    finally:
        drop(db)
print("PASS: competing database sessions share SMS acknowledgment/campaign and Gmail welcome/campaign limits; exactly one start per cap")
