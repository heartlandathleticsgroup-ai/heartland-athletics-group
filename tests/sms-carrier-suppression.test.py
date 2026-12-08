#!/usr/bin/env python3
"""Disposable local catalog and readiness replay, no DSN or hosted credentials."""
import pathlib, subprocess, sys
db=sys.argv[1]
assert db in ("hag_sms_readiness","hag_sms_catalog_review")
base=["sudo","-u","postgres","psql","-X","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",db]
def read(p): return pathlib.Path(p).read_text()
def run(s): subprocess.run(base,input=s,text=True,check=True,timeout=45)
run(read("release/sms/carrier-suppression-candidate.sql"))
run(read("release/sms/legacy-provider-block-candidate.sql"))
# Reuse baseline setup, then execute new suite in same transaction and roll back.
source=read("tests/sms-cycle-dispatch.test.sql").split("savepoint dispatch_baseline;",1)[0]
source=source.replace("where (clock_timestamp() at time zone name)::time between time '11:00' and time '14:00'","where name in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','Pacific/Guam','Pacific/Pago_Pago') and (clock_timestamp() at time zone name)::time between time '08:15' and time '18:45'")
run(source+read("tests/sms-carrier-suppression.test.sql").replace("begin;\n-- Same","-- Same",1))
