-- Synthetic local auth schema for existing administrator gate; no actual users, tokens or credentials.
create schema auth;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.uid',true),'')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('session_id',current_setting('fixture.sid',true),'aal',current_setting('fixture.aal',true))$$;
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,is_anonymous boolean,banned_until timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid,created_at timestamptz,not_after timestamptz);
create table auth.mfa_factors(user_id uuid,factor_type text,status text);
create table auth.webauthn_credentials(id uuid primary key,user_id uuid);
create table auth.mfa_amr_claims(session_id uuid,authentication_method text);
create table hag_private.hag_staff(user_id uuid,active boolean,role text);
create table hag_private.hag_verified_passkey_sessions(session_id uuid,user_id uuid,credential_id uuid,verified_at timestamptz);
create table hag_private.hag_approved_passkeys(credential_id uuid,user_id uuid,revoked_at timestamptz);
grant usage on schema auth,hag_private to authenticated;
-- Exact production administrator function captured via read-only metadata.
CREATE OR REPLACE FUNCTION hag_private.admin_session_state()
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  uid uuid := auth.uid();
  claims jsonb := auth.jwt();
  sid text := claims->>'session_id';
begin
  if uid is null or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
    return 'denied';
  end if;
  if not exists(
    select 1 from hag_private.hag_staff staff
    join auth.users u on u.id=staff.user_id
    join auth.sessions s on s.user_id=u.id
    where staff.user_id=uid and staff.active and staff.role='admin'
      and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)
      and (u.banned_until is null or u.banned_until <= now())
      and s.id=sid::uuid and s.created_at > now()-interval '12 hours'
      and (s.not_after is null or s.not_after > now())
  ) then return 'denied'; end if;
  if not exists(select 1 from auth.mfa_factors f
    where f.user_id=uid and f.factor_type::text='totp' and f.status::text='verified')
  then return 'enroll'; end if;
  if claims->>'aal' = 'aal2' then return 'authorized'; end if;
  if not exists(select 1 from hag_private.hag_verified_passkey_sessions g
    join hag_private.hag_approved_passkeys a on a.credential_id=g.credential_id and a.user_id=g.user_id and a.revoked_at is null
    join auth.webauthn_credentials c on c.id=a.credential_id and c.user_id=a.user_id
    join auth.sessions s on s.id=g.session_id and s.user_id=g.user_id
    where g.session_id=sid::uuid and g.user_id=uid and g.verified_at >= s.created_at and g.verified_at > now()-interval '12 hours'
    and exists(select 1 from auth.mfa_amr_claims m where m.session_id=s.id and m.authentication_method='passkey')) then return 'challenge'; end if;
  return 'authorized';
end;
$function$;

revoke all on function hag_private.admin_session_state() from public,anon,authenticated,service_role;
grant execute on function hag_private.admin_session_state() to authenticated;
insert into auth.users values('00000000-0000-4000-8000-000000000111',clock_timestamp(),false,null);
insert into auth.sessions values('00000000-0000-4000-8000-000000000112','00000000-0000-4000-8000-000000000111',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour');
insert into auth.mfa_factors values('00000000-0000-4000-8000-000000000111','totp','verified');
insert into hag_private.hag_staff values('00000000-0000-4000-8000-000000000111',true,'admin');
