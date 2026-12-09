-- HISTORICAL DISPOSABLE FIXTURE ONLY; DO NOT INSTALL OR ACTIVATE ON HOSTED SUPABASE.
-- Draft-only, separate purpose-specific identities; all login roles NOLOGIN.
-- Never apply in a project with conflicting role names or unexpected default grants.
begin;
create role hag_inquiry_ingress nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_inquiry_ingress_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_inquiry_ingress to hag_inquiry_ingress_login;
grant usage on schema hag_private to hag_inquiry_ingress;
create role hag_inquiry_worker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_inquiry_worker_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_inquiry_worker to hag_inquiry_worker_login;
grant usage on schema hag_private to hag_inquiry_worker;
create role hag_inquiry_broker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role hag_inquiry_broker_login nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant hag_inquiry_broker to hag_inquiry_broker_login;
grant usage on schema hag_private to hag_inquiry_broker;
create table hag_private.native_inquiry_wake_slot(singleton boolean primary key check(singleton),issued_at timestamptz not null,consumed_at timestamptz);
alter table hag_private.native_inquiry_wake_slot enable row level security;
alter table hag_private.native_inquiry_wake_slot force row level security;
revoke all on hag_private.native_inquiry_wake_slot from public,anon,authenticated,service_role;
-- Owner/scheduler only: one short-lived wake; no public worker can issue one.
create function hag_private.native_inquiry_issue_wake() returns boolean language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;
 if not found or not exists(select 1 from hag_private.native_inquiry_notification n join hag_private.hag_inquiries i on i.id=n.inquiry_id where n.state='queued' and n.created_at>clock_timestamp()-interval '24 hours' and hag_private.native_inquiry_scope_allows(i.request_id,i.contact_email)) then return false;end if;
 insert into hag_private.native_inquiry_wake_slot values(true,clock_timestamp(),null)
 on conflict(singleton) do update set issued_at=excluded.issued_at,consumed_at=null where hag_private.native_inquiry_wake_slot.issued_at<=clock_timestamp()-interval '60 seconds';
 return found;
end$$;
revoke all on function hag_private.native_inquiry_issue_wake() from public,anon,authenticated,service_role;
create function hag_private.inquiry_runtime_admit(p_request uuid,p_name text,p_email text,p_phone text,p_interest text,p_message text,p_digest text) returns boolean
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
begin
 if session_user<>'hag_inquiry_ingress_login' or not pg_catalog.pg_has_role(session_user,'hag_inquiry_ingress','MEMBER') then return false;end if;
 
 return hag_private.native_inquiry_admit(p_request,p_name,p_email,p_phone,p_interest,p_message,p_digest);
end$$;
revoke all on function hag_private.inquiry_runtime_admit(uuid,text,text,text,text,text,text) from public,anon,authenticated,service_role;
grant execute on function hag_private.inquiry_runtime_admit(uuid,text,text,text,text,text,text) to hag_inquiry_ingress;
create function hag_private.inquiry_runtime_claim() returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
begin
 if session_user<>'hag_inquiry_worker_login' or not pg_catalog.pg_has_role(session_user,'hag_inquiry_worker','MEMBER') then return null;end if;
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;if not found then return null;end if;
 update hag_private.native_inquiry_wake_slot set consumed_at=clock_timestamp() where singleton and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds';if not found then return null;end if;
 return hag_private.native_inquiry_claim();
end$$;
revoke all on function hag_private.inquiry_runtime_claim() from public,anon,authenticated,service_role;
grant execute on function hag_private.inquiry_runtime_claim() to hag_inquiry_worker;
create function hag_private.inquiry_runtime_authorize(p_ticket uuid,p_generation bigint) returns boolean
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
begin
 if session_user<>'hag_inquiry_worker_login' or not pg_catalog.pg_has_role(session_user,'hag_inquiry_worker','MEMBER') then return false;end if;
 
 return hag_private.native_inquiry_authorize(p_ticket,p_generation);
end$$;
revoke all on function hag_private.inquiry_runtime_authorize(uuid,bigint) from public,anon,authenticated,service_role;
grant execute on function hag_private.inquiry_runtime_authorize(uuid,bigint) to hag_inquiry_worker;
create function hag_private.inquiry_runtime_finish(p_ticket uuid,p_provider text) returns boolean
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
begin
 if session_user<>'hag_inquiry_worker_login' or not pg_catalog.pg_has_role(session_user,'hag_inquiry_worker','MEMBER') then return false;end if;
 
 return hag_private.native_inquiry_finish(p_ticket,p_provider);
end$$;
revoke all on function hag_private.inquiry_runtime_finish(uuid,text) from public,anon,authenticated,service_role;
grant execute on function hag_private.inquiry_runtime_finish(uuid,text) to hag_inquiry_worker;
create function hag_private.inquiry_runtime_broker(p_ticket uuid,p_generation bigint) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
begin
 if session_user<>'hag_inquiry_broker_login' or not pg_catalog.pg_has_role(session_user,'hag_inquiry_broker','MEMBER') then return null;end if;
 
 return hag_private.native_inquiry_broker(p_ticket,p_generation);
end$$;
revoke all on function hag_private.inquiry_runtime_broker(uuid,bigint) from public,anon,authenticated,service_role;
grant execute on function hag_private.inquiry_runtime_broker(uuid,bigint) to hag_inquiry_broker;
-- Existing fresh admin proof is mandatory for lookup even if called directly.
grant execute on function hag_private.native_inquiry_admin_lookup(uuid),public.hag_native_inquiry_lookup(uuid) to authenticated;
commit;
