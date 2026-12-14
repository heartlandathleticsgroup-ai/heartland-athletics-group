#!/usr/bin/env python3
"""Local-only identity acceptance; never accepts a DSN or real secret."""
import hashlib, pathlib, subprocess, tempfile, time, datetime
DB="hag_sms_catalog_review"
BASE=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d",DB]
def q(sql):
    return subprocess.check_output(BASE+["-c",sql],text=True,timeout=15).strip()
def snapshot():
    names=q("select tablename from pg_tables where schemaname='hag_private' order by tablename").splitlines()
    digest=hashlib.sha256()
    for name in names:
        assert name.replace("_","").isalnum()
        digest.update(name.encode())
        digest.update(q("select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text),'[]'::jsonb)::text from hag_private."+name+" t").encode())
    return digest.hexdigest()
def sessions():
    for _ in range(40):
        if q("select count(*) from pg_stat_activity where usename like 'hag_sms_%_login'")=="0":return
        time.sleep(.05)
    raise AssertionError("Synthetic login sessions remain")
with tempfile.TemporaryDirectory() as tmp:
    cert=str(pathlib.Path(tmp)/"ca.pem")
    subprocess.run(["openssl","req","-x509","-newkey","rsa:2048","-nodes","-days","1","-subj","/CN=HAG synthetic CI only","-addext","basicConstraints=critical,CA:TRUE","-keyout",str(pathlib.Path(tmp)/"key.pem"),"-out",cert],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=15)
    def node(mode):
        subprocess.run(["node","tests/sms-identity-diagnostic.test.mjs",mode,cert],check=True,timeout=20)
    # Reset only the disposable role metadata to the audited hosted baseline.
    q("alter role hag_sms_inbound noinherit nologin; alter role hag_sms_receipts noinherit nologin; alter role hag_sms_inbound_login noinherit nologin valid until '2000-01-01 UTC'; alter role hag_sms_receipts_login noinherit nologin valid until '2000-01-01 UTC'; grant hag_sms_inbound to hag_sms_inbound_login with inherit false, set true; grant hag_sms_receipts to hag_sms_receipts_login with inherit false, set true; revoke execute on function hag_private.sms_webhook_receipt(text,text,text,text) from hag_sms_receipts;")
    before=snapshot()
    try:
        node("locked")
        expiry=(datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(minutes=15)).isoformat()
        q("alter role hag_sms_inbound_login login valid until '"+expiry+"'; alter role hag_sms_receipts_login login valid until '"+expiry+"'")
        node("pass")
        sessions()
        for grant,revoke in [
            ("grant select on hag_private.hag_contact_methods to hag_sms_inbound","revoke select on hag_private.hag_contact_methods from hag_sms_inbound"),
            ("grant execute on function hag_private.sms_receive_receipt(text,text,text,text) to hag_sms_inbound","revoke execute on function hag_private.sms_receive_receipt(text,text,text,text) from hag_sms_inbound"),
            ("grant hag_sms_receipts to hag_sms_inbound_login with inherit false, set true","revoke hag_sms_receipts from hag_sms_inbound_login"),
            ("grant hag_sms_receipts to hag_sms_inbound with inherit false, set true","revoke hag_sms_receipts from hag_sms_inbound"),
            ("alter role hag_sms_inbound bypassrls","alter role hag_sms_inbound nobypassrls")
        ]:
            q(grant)
            try:node("deny")
            finally:q(revoke)
            sessions()
    finally:
        q("alter role hag_sms_inbound_login nologin valid until '2000-01-01 UTC'; alter role hag_sms_receipts_login nologin valid until '2000-01-01 UTC'")
    node("locked")
    sessions()
    assert snapshot()==before,"Identity-only test changed private table contents"
    assert q("select count(*) from pg_roles where rolname in ('hag_sms_inbound_login','hag_sms_receipts_login') and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz")=="2"
    assert q("select count(*) from pg_auth_members m join pg_roles r on r.oid=m.member where r.rolname in ('hag_sms_inbound_login','hag_sms_receipts_login') and not m.admin_option and not m.inherit_option and m.set_option")=="2"
    print("PASS: actual catalog identity-only probe; privilege drift rejected; private data unchanged; login validity and session baseline restored")
