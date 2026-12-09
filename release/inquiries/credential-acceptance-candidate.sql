-- Separate, dormant, one-use owner diagnostic. No business operations.
begin;
create table hag_private.native_inquiry_credential_slot(singleton boolean primary key check(singleton),owner_id uuid not null references auth.users(id),expires_at timestamptz not null,consumed_at timestamptz);
alter table hag_private.native_inquiry_credential_slot enable row level security;
alter table hag_private.native_inquiry_credential_slot force row level security;
revoke all on hag_private.native_inquiry_credential_slot from public,anon,authenticated,service_role;
create function hag_private.native_inquiry_credential_check(p_lane text) returns boolean
language plpgsql security definer set search_path='' set lock_timeout='2s' as $probe$
declare uid uuid:=auth.uid(); sid text:=auth.jwt()->>'session_id';
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or uid is null or sid is null or sid !~ '^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$' then return false;end if;
 if not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=uid and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now())) then return false;end if;
 if not exists(select 1 from hag_private.native_inquiry_gate where singleton and not enabled and not public_enabled and pilot_request is null)
 or not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.native_inquiry_scheduler_gate where singleton and not enabled)
 or (select count(*) from hag_private.native_inquiry_machine_lanes where not enabled)<>3
 or exists(select 1 from hag_private.native_inquiry_wake_slot)
 or exists(select 1 from hag_private.native_inquiry_notification) then return false;end if;
 if p_lane='owner' then
  if (hag_private.gmail_admin_proof()->>'actor') is distinct from uid::text then return false;end if;
  update hag_private.native_inquiry_credential_slot set consumed_at=clock_timestamp() where singleton and owner_id=uid and consumed_at is null and expires_at>clock_timestamp() and expires_at<=clock_timestamp()+interval '15 minutes';
  return found;
 end if;
 if p_lane not in ('ingress','worker','broker') or exists(select 1 from hag_private.hag_staff where user_id=uid) then return false;end if;
 return exists(select 1 from hag_private.native_inquiry_credential_slot where singleton and consumed_at is not null and expires_at>clock_timestamp() and consumed_at>clock_timestamp()-interval '2 minutes')
 and exists(select 1 from hag_private.native_inquiry_machine_lanes where lane=p_lane and user_id=uid and not enabled);
end$probe$;
create function public.hag_native_inquiry_credential_check(p_lane text) returns boolean language sql security invoker set search_path='' as $$select hag_private.native_inquiry_credential_check(p_lane)$$;
revoke all on function hag_private.native_inquiry_credential_check(text),public.hag_native_inquiry_credential_check(text) from public,anon,authenticated,service_role;
grant execute on function hag_private.native_inquiry_credential_check(text),public.hag_native_inquiry_credential_check(text) to authenticated;
commit;
