-- This private test never changes signup, consent, campaign or release state.
-- No phone or budget arguments. One test total, including failed/uncertain results.
create function public.hag_private_sms_check(p_op text,p_ticket uuid default null,
 p_outcome text default null,p_sid text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid; r hag_private.sms_owner_probe; v jsonb; t timestamptz;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null then raise exception 'Denied' using errcode='42501'; end if;
 u:=hag_private.staff_master();
 if u is distinct from auth.uid() then raise exception 'Denied' using errcode='42501';end if;
 if p_op='claim' and p_ticket is null and p_outcome is null and p_sid is null then
   t:=clock_timestamp();
   if t>=timestamptz '2027-01-01 00:00:00-06' then return null;end if;
   if not exists(select from hag_private.sms_native_machine_lanes where lane='receipts' and enabled)
    or not exists(select from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
    or not exists(select from hag_private.sms_release_gate where singleton and not enabled)
    or not exists(select from hag_private.sms_practical_gate where singleton and not enabled)
    or not exists(select from hag_private.sms_enrollment_gate where singleton and not enabled)
    then return null;end if;
   -- Conservative whole-test reservation, in USD micros. Never use this as public pricing.
   with candidates as (
    select a.method_id,c.id as cycle,p.revision,m.destination,count(*) over() as n
    from hag_private.sms_invalid_join_review_audit a
    join hag_private.hag_contact_methods m on m.id=a.method_id and m.channel='sms'
    join hag_private.sms_consent_cycles c on c.method_id=m.id and c.confirmed_at is not null
    join hag_private.sport_preferences p on p.method_id=m.id and p.revision=c.revision+2
    where a.actor=u and p.status='active' and m.verified_at is not null)
   insert into hag_private.sms_owner_probe(actor,method,cycle,revision,destination_hash,
     approved_at,expires_at,total_micros,reserved_micros)
    select u,method_id,cycle,revision,extensions.digest(convert_to(destination,'UTF8'),'sha256'),
      t,t+interval '30 seconds',100000,100000 from candidates where n=1
    on conflict do nothing;
   if not found then return null;end if;
   v:=hag_private.sms_owner_probe_step(null);
   if v is null then raise exception 'Unavailable';end if;
   return v;
 end if;
 select * into r from hag_private.sms_owner_probe where singleton and actor=u;
 if not found then return null; end if;
 if p_op='lookup' and p_ticket is null and p_outcome is null and p_sid is null then
   return (select jsonb_build_object('state',r.state,'sid',r.receipt,'destination',m.destination)
    from hag_private.hag_contact_methods m where m.id=r.method and
    extensions.digest(convert_to(m.destination,'UTF8'),'sha256')=r.destination_hash);
 end if;
 if p_ticket is null or r.ticket is distinct from p_ticket then return null;end if;
 if p_op='preflight' and p_outcome is null and p_sid is null then
   return hag_private.sms_owner_probe_step(p_ticket);
 end if;
 -- Only an unverified SID can be supplied. A fresh independent provider read is
 -- required for delivery. This call cannot create campaign eligibility.
 if p_op='finish' then return to_jsonb(hag_private.sms_owner_probe_finish(p_ticket,p_outcome,p_sid));end if;
 return null;
end $$;
revoke all on function public.hag_private_sms_check(text,uuid,text,text) from public,anon,service_role;
grant execute on function public.hag_private_sms_check(text,uuid,text,text) to authenticated;
