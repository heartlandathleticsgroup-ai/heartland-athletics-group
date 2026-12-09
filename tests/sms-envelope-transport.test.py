"""Disposable GnuPG/pgcrypto compatibility and hostile-log transport proof; no hosted access."""
import hashlib,hmac,json,os,pathlib,secrets,subprocess,tempfile,uuid
DB="hag_sms_envelope_review"
SOCKET="/var/run/postgresql"
BASE=["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h",SOCKET,"-d",DB]
def q(sql):
    # Force verbose statement logging on this disposable connection; never change global settings.
    r=subprocess.run(BASE,input="set log_statement='all'; set log_parameter_max_length=-1; set log_parameter_max_length_on_error=-1;\n"+sql+";\n",text=True,capture_output=True,timeout=30)
    if r.returncode: raise AssertionError("disposable SQL failure")
    return r.stdout.strip()
def lit(s):return "'"+str(s).replace("'","''")+"'"
def hx(key,msg):return hmac.new(key,msg,hashlib.sha256).digest()
def local(args,**kw):
    r=subprocess.run(args,capture_output=True,timeout=60,**kw)
    if r.returncode:raise AssertionError("disposable crypto tool failure")
    return r.stdout
def assert_eq(actual,expected):
    if actual!=expected:raise AssertionError("unexpected fixture result")
subprocess.run(["createdb","-h",SOCKET,DB],check=True,timeout=20)
try:
    assert_eq(q("select current_database()"),DB)
    q(pathlib.Path("tests/sms-envelope-transport-fixture.sql").read_text())
    with tempfile.TemporaryDirectory(prefix="hag-envelope-fixture-") as home:
        os.chmod(home,0o700)
        gpg=["gpg","--homedir",home,"--batch","--yes","--no-tty","--pinentry-mode","loopback"]
        local(gpg+["--passphrase","","--quick-generate-key","HAG isolated fixture <fixture@example.invalid>","rsa2048","default","1d"])
        listing=local(gpg+["--with-colons","--list-secret-keys"]).decode()
        fpr=next(x.split(":")[9] for x in listing.splitlines() if x.startswith("fpr:"))
        local(gpg+["--passphrase","","--quick-add-key",fpr,"rsa2048","encr","1d"])
        pub=local(gpg+["--export",fpr]).hex()
        markers=[];ciphertexts=[]
        def issue():
            t=str(uuid.uuid4())
            wrapped=q("select envelope_fixture.issue("+lit(t)+","+lit(pub)+")")
            assert len(wrapped)>64
            key=local(gpg+["--passphrase","","--decrypt"],input=bytes.fromhex(wrapped)).decode()
            assert len(key)==64 and all(c in "0123456789abcdef" for c in key)
            markers.append(key)
            return t,key
        def envelope(t,key,embedded=None):
            enc=hx(key.encode(),b"HAG envelope fixture v1:encrypt").hex()
            mac=hx(key.encode(),b"HAG envelope fixture v1:authenticate")
            values={lane:secrets.token_hex(32) for lane in ("inbound","receipts","ack","campaign")}
            markers.extend([enc,mac.hex(),*values.values()])
            # Passphrase and plaintext stay in the local test process, never in SQL/argv.
            passfile=pathlib.Path(home)/"fixture-passphrase"
            passfile.write_text(enc+"\n");passfile.chmod(0o600)
            try:
                c=local(gpg+["--rfc4880","--passphrase-file",str(passfile),"--cipher-algo","AES256","--s2k-mode","3","--s2k-digest-algo","SHA256","--compress-algo","none","--symmetric"],input=json.dumps({"ticket":embedded or t,**values},separators=(",",":")).encode()).hex()
            finally:passfile.unlink()
            tag=hx(mac,("HAG envelope fixture v1\n"+t+"\n"+c).encode()).hex()
            ciphertexts.append(c)
            return c,tag
        def commit(t,c,tag,fault=False):
            return q("select envelope_fixture.commit("+",".join([lit(t),lit(c),lit(tag),"true" if fault else "false"])+") /* HAG_ENVELOPE_PUBLIC_CIPHERTEXT_CONTROL */")
        def count(t):return q("select count(*) from envelope_fixture.encrypted_rows where ticket="+lit(t))
        t,k=issue();c,tag=envelope(t,k)
        assert_eq(commit(t,c,tag),"t");assert_eq(count(t),"4")
        assert_eq(commit(t,c,tag),"f");assert_eq(count(t),"4")
        assert_eq(q("select count(*) from envelope_fixture.tickets where id="+lit(t)+" and consumed and challenge is null"),"1")
        t,k=issue();c,tag=envelope(t,k);bad=("0" if c[-1]!="0" else "1")
        assert_eq(commit(t,c[:-1]+bad,tag),"f");assert_eq(count(t),"0");assert_eq(commit(t,c,tag),"f")
        t,k=issue();c,tag=envelope(t,k,embedded=str(uuid.uuid4()))
        assert_eq(commit(t,c,tag),"f");assert_eq(count(t),"0")
        t,k=issue();c,tag=envelope(t,k);other,other_key=issue()
        assert_eq(commit(other,c,tag),"f");assert_eq(count(other),"0")
        assert_eq(commit(t,c,tag,True),"f");assert_eq(count(t),"0");assert_eq(commit(t,c,tag),"f")
        t,k=issue();c,tag=envelope(t,k)
        q("update envelope_fixture.tickets set expires=clock_timestamp()-interval '1 second' where id="+lit(t))
        assert_eq(commit(t,c,tag),"f");assert_eq(count(t),"0")
        logs=b"".join(p.read_bytes() for p in pathlib.Path("/var/log/postgresql").glob("*.log"))
        assert b"HAG_ENVELOPE_PUBLIC_CIPHERTEXT_CONTROL" in logs,"missing positive statement log control"
        assert any(c.encode() in logs for c in ciphertexts),"missing positive ciphertext log control"
        assert not any(x.encode() in logs.lower() for x in markers),"synthetic plaintext detected in disposable database logs"
        print("PASS: pgcrypto/GnuPG encrypted challenge and envelope interoperability, tamper/cross-ticket/expiry/replay denials, atomic fault rollback, ciphertext-positive logging with zero plaintext marker matches")
finally:
    subprocess.run(["dropdb","-h",SOCKET,DB],check=True,timeout=20)
