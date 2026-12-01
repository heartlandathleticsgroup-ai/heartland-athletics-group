begin;
-- Catalog changes affect choices offered to subscribers, never their recorded preferences.
create table hag_private.admin_sport_catalog_audit(
 id bigint generated always as identity primary key,actor uuid not null,
 code text not null,old_label text,old_active boolean,new_label text not null,new_active boolean not null,
 recorded_at timestamptz not null default clock_timestamp()
);
alter table hag_private.admin_sport_catalog_audit enable row level security;
revoke all on hag_private.admin_sport_catalog_audit from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
create function hag_private.admin_sport_catalog_save(p_code text,p_label text,p_active boolean,p_expected_label text,p_expected_active boolean,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare proof jsonb;actor uuid;old hag_private.sport_catalog;present boolean;result jsonb;
begin
 if auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=(proof->>'actor')::uuid;
 if p_confirm is distinct from true or p_code is null or p_code !~ '^[a-z][a-z0-9-]{0,39}$' or p_code='all-sports'
 or p_label is null or length(btrim(p_label)) not between 1 and 80 or p_label ~ '[[:cntrl:]]' or p_active is null
 or (p_expected_label is null)<>(p_expected_active is null) then raise exception 'Invalid confirmed catalog change' using errcode='22023';end if;
 -- Coordinate with the campaign execution and administrator authorization path.
 if not pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtextextended('hag-email-campaign-execution',0)) then return jsonb_build_object('ok',false,'reason','campaign-busy');end if;
 -- Serialize catalog writes, including the existing sport_admin save path.
 lock table hag_private.sport_catalog in share row exclusive mode;
 if exists(select 1 from hag_private.campaign_send_authorization where authorized and expires_at>clock_timestamp())
 or exists(select 1 from hag_private.email_campaign_execution_permit where armed and expires_at>clock_timestamp())
 then return jsonb_build_object('ok',false,'reason','campaign-in-progress');end if;
 select * into old from hag_private.sport_catalog where code=p_code;present:=found;
 if present and (old.label is distinct from p_expected_label or old.active is distinct from p_expected_active)
 or not present and (p_expected_label is not null or p_expected_active is not null) then return jsonb_build_object('ok',false,'reason','catalog-changed');end if;
 if present and old.label=btrim(p_label) and old.active=p_active then return jsonb_build_object('ok',false,'reason','no-change');end if;
 -- Do not hide a sport with any active or pending explicitly selected preference.
 if present and old.active and not p_active and exists(select 1 from hag_private.sport_preferences where status in ('active','pending') and p_code=any(sports))
 then return jsonb_build_object('ok',false,'reason','subscribers-retain-sport');end if;
 result:=hag_private.sport_admin('save',p_code,btrim(p_label),p_active,null,null);
 if result->>'ok' is distinct from 'true' then raise exception 'Catalog save failed';end if;
 insert into hag_private.admin_sport_catalog_audit(actor,code,old_label,old_active,new_label,new_active)
 values(actor,p_code,old.label,old.active,btrim(p_label),p_active);
 return jsonb_build_object('ok',true,'version',1,'code',p_code,'label',btrim(p_label),'active',p_active);
end $$;
revoke all on function hag_private.admin_sport_catalog_save(text,text,boolean,text,boolean,boolean) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
grant execute on function hag_private.admin_sport_catalog_save(text,text,boolean,text,boolean,boolean) to authenticated;
create function public.hag_admin_sport_catalog_save(p_code text,p_label text,p_active boolean,p_expected_label text,p_expected_active boolean,p_confirm boolean)
returns jsonb language sql security invoker set search_path='' as $$ select hag_private.admin_sport_catalog_save(p_code,p_label,p_active,p_expected_label,p_expected_active,p_confirm) $$;
revoke all on function public.hag_admin_sport_catalog_save(text,text,boolean,text,boolean,boolean) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
grant execute on function public.hag_admin_sport_catalog_save(text,text,boolean,text,boolean,boolean) to authenticated;
commit;
