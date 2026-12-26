-- psql -X -v ON_ERROR_STOP=1 -f tests/sms-private-confirmation.sql
-- Disposable, empty PostgreSQL only. Existing schemas cause failure.
\set ON_ERROR_STOP on
begin;
create schema hag_private;
create schema extensions;
create extension pgcrypto with schema extensions;
do $$begin if not exists(select from pg_roles where rolname='anon') then create role anon nologin; end if; end$$;
do $$begin if not exists(select from pg_roles where rolname='authenticated') then create role authenticated nologin; end if; end$$;
do $$begin if not exists(select from pg_roles where rolname='service_role') then create role service_role nologin; end if; end$$;
set local search_path=hag_private,public;
create table sms_fixed_rpc_gate(singleton boolean,intake_enabled boolean,machine_enabled boolean);
create table sms_native_machine_lanes(lane text,enabled boolean);
create table campaign_channel_gate(channel text,enabled boolean);
create table hag_contact_methods(id uuid,destination text,channel text,verified_at timestamptz);
create table sport_preferences(method_id uuid,status text,revision bigint,sports text[],update_types text[]);
create table sms_consent_cycles(id uuid,method_id uuid,confirmed_at timestamptz,confirm_sid text,revision bigint,sports text[],updates text[]);
create table sms_invalid_join_review_audit(method_id uuid,actor uuid);
create table hag_subscriptions(contact_method_id uuid,status text);
create table hag_suppressions(contact_method_id uuid,active boolean);
create table sms_provider_blocks(destination text);
create function sms_quiet_allowed(uuid,timestamptz) returns boolean language sql as 'select true';
\ir ../release/sms/isolated-release/private-confirmation.sql
insert into sms_fixed_rpc_gate values(true,false,true);
insert into sms_native_machine_lanes values('ack',false),('campaign',false);
insert into campaign_channel_gate values('sms',false);
do $test$
declare m uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 d text:='+12175550123'; k uuid; p jsonb;
begin
 insert into hag_contact_methods values(m,d,'sms',now());
 insert into sport_preferences values(m,'active',3,'{}','{}');
 insert into sms_consent_cycles values(c,m,now()-interval '1 day','fixture',1,'{}','{}');
 insert into sms_invalid_join_review_audit values(m,a);
 insert into hag_subscriptions values(m,'active');
 insert into sms_owner_probe(actor,method,cycle,revision,destination_hash,approved_at,expires_at,total_micros,reserved_micros)
 values(a,m,c,3,extensions.digest(convert_to(d,'UTF8'),'sha256'),now(),now()+interval '5 minutes',60000,100000);
 k:=(sms_owner_probe_step(null)->>'ticket')::uuid;
 if k is null or sms_owner_probe_step(null) is not null then raise exception 'claim';end if;
 insert into hag_suppressions values(m,true);
 if sms_owner_probe_step(k) is not null then raise exception 'STOP';end if;
 delete from hag_suppressions;
 p:=sms_owner_probe_step(k);
 if p is null or p->>'destination' is distinct from d or sms_owner_probe_step(k) is not null then raise exception 'preflight';end if;
 update sms_owner_probe set deadline=now()-interval '1 second';
 if not sms_owner_probe_finish(k,'accepted','SM'||repeat('a',32)) then raise exception 'late settlement';end if;
 if sms_owner_probe_finish(k,'held',null) or sms_owner_probe_step(null) is not null then raise exception 'replay';end if;
end $test$;
rollback;
