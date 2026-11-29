"""Isolated Postgres proof of the exact management fallback role transaction."""
import importlib.util
from pathlib import Path
import re
import subprocess
import sys
root=Path(__file__).resolve().parent.parent
spec=importlib.util.spec_from_file_location("management",root/"release/gmail/private-management-provision.py")
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
p=m.p
directory=Path(sys.argv[1]).resolve()
assert re.fullmatch(r"/tmp/hag-release-pg-[A-Za-z0-9]+",str(directory))
assert (directory/"data"/"PG_VERSION").is_file()
assert (directory/".s.PGSQL.5432").is_socket()
# Fixture credentials only; never print generated SQL or query values.
passwords={login:format(i+1,"064x") for i,login in enumerate(p.NAMES)}
kind,body=m.classify(p.transaction(passwords));assert kind=="write"
# Test an intentional error after all eight ALTER ROLEs in a subtransaction.
fault=body.replace("end $dormant$;","raise exception 'fixture late failure';end $dormant$;")
late="do $outer$ begin begin execute "+chr(36)+"nested"+chr(36)+fault+chr(36)+"nested"+chr(36)+"; exception when raise_exception then if SQLERRM<>'fixture late failure' then raise;end if; end; if not ("+p.predicate(False)+") then raise exception 'late failure not atomic';end if;end $outer$;"
sql="begin;\nupdate hag_private.gmail_connection set generation=1,credential='synthetic-dormant-fixture',key_version='fixture',enabled=false where singleton;\n"+p.guard(False)+"\n"+late+"\n"+body+"\n"+p.guard(True)+"\nrollback;\n"
# The rollback must restore all sixteen passwordless roles.
sql+="do $done$ begin if (select count(*) from pg_authid where (rolname like 'hag_sms_%' or rolname like 'hag_campaign_%') and not rolcanlogin and rolpassword is null)<>16 then raise exception 'fixture rollback failed';end if;end $done$;"
r=subprocess.run(["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h",str(directory),"-d","hag_release_qa"],input=sql,text=True,capture_output=True)
if r.returncode:
    print("FAIL: isolated dormant role transaction or rollback",file=sys.stderr)
    # Fixture SQL contains only synthetic values, never production credentials.
    print(r.stderr[-1500:],file=sys.stderr);sys.exit(1)
print("PASS: actual isolated PostgreSQL dormant eight-role atomic write, late-error rollback, expired passwords and NOLOGIN")
