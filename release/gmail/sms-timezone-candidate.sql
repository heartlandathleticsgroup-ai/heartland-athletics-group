-- Review only. Staff attest direct recipient confirmation; no phone-area-code inference.
-- No automated location tracking. No jurisdiction is approved by default.
begin;
alter table hag_private.sms_recipient_timezone add column jurisdiction text check(jurisdiction ~ '^[A-Z]{2}$'), add column verified_by uuid;
create table hag_private.sms_jurisdiction_policy(
 jurisdiction text primary key check(jurisdiction ~ '^[A-Z]{2}$'),
 opens_at time not null check(opens_at>=time '08:00'),
 closes_at time not null check(closes_at<=time '19:00'),
 allowed_weekdays integer[] not null check(cardinality(allowed_weekdays) between 1 and 7 and allowed_weekdays <@ array[1,2,3,4,5,6,7]),
 review_expires_at timestamptz not null,
 check(opens_at<closes_at)
);
alter table hag_private.sms_jurisdiction_policy enable row level security;
alter table hag_private.sms_jurisdiction_policy force row level security;
revoke all on hag_private.sms_jurisdiction_policy from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- The owner must approve an applicable jurisdiction policy in a separate reviewed
-- migration. No runtime or browser grant to modify it. Empty means no dispatch.
create or replace function hag_private.sms_quiet_allowed(p_method uuid,p_at timestamptz)
returns boolean language sql stable security invoker set search_path='' as $$
 select coalesce((select (p_at at time zone z.zone)::time>=greatest(time '08:00',j.opens_at)
 and (p_at at time zone z.zone)::time<least(time '19:00',j.closes_at)
 and extract(isodow from p_at at time zone z.zone)::integer=any(j.allowed_weekdays)
 from hag_private.sms_recipient_timezone z join hag_private.hag_contact_methods c on c.id=z.method_id
 join hag_private.sms_jurisdiction_policy j on j.jurisdiction=z.jurisdiction
 where z.method_id=p_method and c.channel='sms' and z.verified_by is not null
 and z.verified_at<=p_at and z.verified_at>p_at-interval '30 days' and j.review_expires_at>p_at),false)
$$;
create function hag_private.sms_admin_timezone(p_destination text,p_zone text,p_jurisdiction text,p_confirmed boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare proof jsonb; actor uuid; m uuid;
begin
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Access unavailable';end if;
 actor:=(proof->>'actor')::uuid;
 if p_destination is null or p_destination !~ '^[+]1[2-9][0-9]{9}$' or p_confirmed is distinct from true or p_zone is null or p_zone not in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') or p_jurisdiction is null or p_jurisdiction !~ '^[A-Z]{2}$' then return jsonb_build_object('ok',false);end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_destination,0));
 select c.id into m from hag_private.hag_contact_methods c join hag_private.sport_preferences p on p.method_id=c.id
 where c.channel='sms' and c.destination=p_destination and c.verified_at is not null and p.status='active'
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=c.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=c.destination);
 if m is null then return jsonb_build_object('ok',false);end if;
 insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
 values(m,p_zone,clock_timestamp(),p_jurisdiction,actor)
 on conflict(method_id) do update set zone=excluded.zone,verified_at=excluded.verified_at,jurisdiction=excluded.jurisdiction,verified_by=excluded.verified_by;
 return jsonb_build_object('ok',true,'policyReviewed',exists(select 1 from hag_private.sms_jurisdiction_policy where jurisdiction=p_jurisdiction and review_expires_at>clock_timestamp()),'sendAuthorized',false);
end$$;
revoke all on function hag_private.sms_admin_timezone(text,text,text,boolean) from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
grant execute on function hag_private.sms_admin_timezone(text,text,text,boolean) to authenticated;
create function public.hag_sms_admin_timezone(p_destination text,p_zone text,p_jurisdiction text,p_confirmed boolean)
returns jsonb language sql security invoker set search_path='' as $$ select hag_private.sms_admin_timezone(p_destination,p_zone,p_jurisdiction,p_confirmed) $$;
revoke all on function public.hag_sms_admin_timezone(text,text,text,boolean) from public,anon,authenticated,service_role;
grant execute on function public.hag_sms_admin_timezone(text,text,text,boolean) to authenticated;
commit;
