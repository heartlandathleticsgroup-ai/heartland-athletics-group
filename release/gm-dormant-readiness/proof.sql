begin;
-- No roster, identifier, document metadata or credential leaves this check.
create function hag_private.gm_dormant_proof() returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 u uuid:=auth.uid();
 proof jsonb:=hag_private.gmail_admin_proof();
 gate hag_private.gm_document_gate%rowtype;
begin
 select * into gate from hag_private.gm_document_gate where singleton;
 if u is null or gate.master_id is distinct from u or (proof->>'actor')::uuid is distinct from u
    or (auth.jwt()->>'session_id')::uuid is null then
   raise exception 'Master Administrator required' using errcode='42501';
 end if;
 return jsonb_build_object(
   'ok',true,
   'documentClosed',not gate.general_enabled and not gate.tax_enabled,
   'bucketsReady',hag_private.gm_document_bucket_ready('hag-gm-documents-private')
              and hag_private.gm_document_bucket_ready('hag-gm-tax-private'),
   'campaignClosed',exists(select from hag_private.gm_volunteer_campaigns
      where event_id='20270000-0000-4000-8000-000000000001')
      and not exists(select from hag_private.gm_volunteer_campaigns where enabled),
   'machineDisabled',(select count(*)=1 from hag_private.gm_volunteer_ingress_identity)
     and exists(select from hag_private.gm_volunteer_ingress_identity i
       join auth.users a on a.id=i.user_id
       where not i.enabled and a.email='machine-gm-volunteers@heartlandathleticsgroup.com'
       and a.email_confirmed_at is not null and a.is_anonymous is false
       and (a.banned_until is null or a.banned_until<=now())
       and not exists(select from hag_private.hag_staff where user_id=i.user_id)));
end$$;
create function public.hag_admin_gm_dormant_proof() returns jsonb
language sql security invoker set search_path='' as $$select hag_private.gm_dormant_proof()$$;
revoke all on function hag_private.gm_dormant_proof(),public.hag_admin_gm_dormant_proof() from public,anon,service_role;
grant execute on function hag_private.gm_dormant_proof(),public.hag_admin_gm_dormant_proof() to authenticated;
commit;
