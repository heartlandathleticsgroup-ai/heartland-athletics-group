begin read only;
do $pre$
begin
 if exists(select 1 from pg_roles where rolname like 'hag_campaign_%') or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname like 'campaign_runtime_%') then raise exception 'Runtime role or function collision';end if;
 if not exists(select 1 from hag_private.campaign_channel_gate where channel='email' and not enabled and not provider_reviewed and daily_units=0 and monthly_units=0) or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed and daily_units=0 and monthly_units=0) or exists(select 1 from hag_private.campaign_delivery_queue) or exists(select 1 from hag_private.campaign_send_authorization) then raise exception 'Unsafe campaign baseline';end if;
 if not exists(select 1 from pg_roles where rolname=current_user and (rolcreaterole or rolsuper)) then raise exception 'Migration operator cannot create restricted roles';end if;
end $pre$;
select 'PASS: disabled runtime permission baseline, no role or function collisions' as result;
rollback;
