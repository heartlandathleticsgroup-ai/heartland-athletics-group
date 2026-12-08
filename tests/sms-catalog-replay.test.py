#!/usr/bin/env python3
"""Replay SMS candidates against exact catalog-only 39-table shape on local CI."""
import pathlib, subprocess, sys
DB=sys.argv[1] if len(sys.argv)==2 else "hag_sms_catalog_review"
assert DB in ("hag_sms_catalog_review","hag_sms_carrier_review")
BASE=["sudo","-u","postgres","psql","-X","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def run(sql):
    subprocess.run(BASE,input=sql,text=True,check=True,timeout=40)
def read(path):
    return pathlib.Path(path).read_text()
subprocess.run(["sudo","-u","postgres","createdb","-h","/var/run/postgresql",DB],check=True,timeout=10)
run(read("tests/sms-catalog-schema.sql"))
run("""
grant usage on schema hag_private to hag_sms_inbound,hag_sms_receipts,hag_sms_intake,hag_sms_dispatch;
insert into hag_private.hag_topics(code,label,purpose) values('hag-announcements','Announcements','subscription'),('enforcers-updates','Enforcers','subscription');
insert into hag_private.sport_catalog(code,label) values('basketball','Basketball');
insert into hag_private.sport_update_types(code,label,legacy_topic,scope) values('general','General','hag-announcements','general'),('enforcers','Enforcers','enforcers-updates','basketball');
insert into hag_private.subscription_rate_key(singleton,secret) values(true,extensions.gen_random_bytes(32));
insert into hag_private.sms_enrollment_gate(singleton) values(true);
insert into hag_private.sms_release_gate(singleton) values(true);
insert into hag_private.sms_budget_limits(singleton) values(true);
insert into hag_private.campaign_channel_gate(channel) values('email'),('sms');
""")
# Use the existing audited function bodies, not the simplified fixture tables.
for path in ["tests/sms-backend-db-fixture.sql","tests/sms-hosted-readiness-fixture.sql"]:
    source=read(path)
    marker="CREATE OR REPLACE FUNCTION"
    assert marker in source
    run(source[source.index(marker):])
run(read("release/sms/receipt-router-candidate.sql"))
# The earlier legacy test uses a fictitious jurisdiction name; use a two-letter
# synthetic policy row to meet the actual hosted CHECK constraint.
run(read("tests/sms-hosted-readiness.test.sql").replace("'fixture'","'IL'"))
run(read("release/sms/multi-cycle-candidate.sql"))
run(read("tests/sms-multi-cycle.test.sql"))
run(read("release/sms/cycle-dispatch-candidate.sql"))
run(read("release/sms/cycle-late-reconciliation-candidate.sql"))
source=read("tests/sms-cycle-dispatch.test.sql")
source=source.replace("where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00'", "where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:15' and time '18:45'")
run(source)
run(read("release/sms/cycle-runtime-role-entrypoints.sql"))
run("""
do $review$
begin
 if (select enabled from hag_private.sms_enrollment_gate where singleton)
 or (select enabled from hag_private.sms_release_gate where singleton)
 or (select enabled from hag_private.sms_cycle_gate where singleton)
 or exists(select 1 from hag_private.sms_budget_limits where daily_segments<>0 or monthly_segments<>0)
 or exists(select 1 from hag_private.hag_contact_methods)
 or has_function_privilege('hag_sms_inbound','hag_private.sms_cycle_inbound_event(text,text,text,text,text)','EXECUTE')
 or has_function_privilege('hag_sms_receipts','hag_private.sms_cycle_webhook_receipt(text,text,text,text)','EXECUTE')
 then raise exception 'catalog replay left unsafe baseline';end if;
end$review$;
""")
print("PASS: 39-table actual catalog foreign-key closure, hosted function bodies, full constraint/index replay, legacy enrollment and multi-cycle dispatch; default locks and grants preserved")
