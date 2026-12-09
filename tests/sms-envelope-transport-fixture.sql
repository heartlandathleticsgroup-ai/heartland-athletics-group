-- DISPOSABLE FIXTURE ONLY. Never install on hosted infrastructure.
-- Not an authorization RPC or a replacement for the accepted synthetic SQL.
do $$begin if current_database()<>'hag_sms_envelope_review' then raise exception 'disposable database required'; end if;end$$;
create extension pgcrypto;
create schema envelope_fixture;
revoke all on schema envelope_fixture from public;
create table envelope_fixture.tickets(id uuid primary key, expires timestamptz not null, challenge text, consumed boolean not null default false);
create table envelope_fixture.encrypted_rows(ticket uuid not null,lane text not null, ciphertext bytea not null,primary key(ticket,lane));
-- Generate key material inside database. Only public key and encrypted challenge cross the boundary.
create function envelope_fixture.issue(p_id uuid,p_public_key text)
returns text language plpgsql set search_path='' as $f$
declare challenge text; wrapped bytea;
begin
 if p_id is null or length(p_public_key) not between 100 and 16000 or p_public_key !~ '^[a-f0-9]+$' then return null;end if;
 challenge:=encode(public.gen_random_bytes(32),'hex');
 wrapped:=public.pgp_pub_encrypt(challenge,decode(p_public_key,'hex'),'cipher-algo=aes256,compress-algo=0');
 insert into envelope_fixture.tickets values(p_id,clock_timestamp()+interval '5 minutes',challenge,false);
 return encode(wrapped,'hex');
 exception when others then return null;
end$f$;
-- Standard OpenPGP symmetric encryption plus independent, domain-separated HMAC
-- over ticket ID and exact ciphertext. Authenticate before decrypting.
create function envelope_fixture.commit(p_id uuid,p_envelope text,p_tag text,p_fault boolean default false)
returns boolean language plpgsql set search_path='' as $f$
declare t envelope_fixture.tickets; enc text; mac bytea; expected bytea; j jsonb; lane text; v text;
begin
 select * into t from envelope_fixture.tickets where id=p_id for update;
 if not found or t.consumed or t.expires<=clock_timestamp() or t.challenge is null then return false;end if;
 update envelope_fixture.tickets set consumed=true,challenge=null where id=p_id;
 if p_envelope is null or length(p_envelope) not between 32 and 16384 or length(p_envelope)%2<>0 or p_envelope !~ '^[a-f0-9]+$' or p_tag is null or p_tag !~ '^[a-f0-9]{64}$' then return false;end if;
 enc:=encode(public.hmac('HAG envelope fixture v1:encrypt',t.challenge,'sha256'),'hex');
 mac:=public.hmac('HAG envelope fixture v1:authenticate',t.challenge,'sha256');
 expected:=public.hmac(convert_to('HAG envelope fixture v1'||chr(10)||p_id::text||chr(10)||p_envelope,'UTF8'),mac,'sha256');
 if public.hmac(expected,mac,'sha256')<>public.hmac(decode(p_tag,'hex'),mac,'sha256') then return false;end if;
 begin
  -- GnuPG encrypts stdin as binary literal data; decode bytes explicitly as UTF-8.
  j:=convert_from(public.pgp_sym_decrypt_bytea(decode(p_envelope,'hex'),enc),'UTF8')::jsonb;
  if jsonb_typeof(j) is distinct from 'object' or (j->>'ticket') is distinct from p_id::text or (select count(*) from jsonb_object_keys(j))<>5 then return false;end if;
  foreach lane in array array['inbound','receipts','ack','campaign'] loop
   v:=j->>lane;
   if jsonb_typeof(j->lane) is distinct from 'string' or v is null or v !~ '^[a-f0-9]{64}$' then raise exception 'fixture shape';end if;
   insert into envelope_fixture.encrypted_rows values(p_id,lane,public.pgp_sym_encrypt(v,'disposable storage fixture only','cipher-algo=aes256'));
  end loop;
  if p_fault then raise exception 'fixture fault';end if;
  return true;
 exception when others then return false;
 end;
end$f$;
revoke all on all functions in schema envelope_fixture from public;
revoke all on all tables in schema envelope_fixture from public;
