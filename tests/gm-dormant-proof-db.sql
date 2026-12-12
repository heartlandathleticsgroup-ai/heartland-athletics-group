begin;
alter table auth.users add column if not exists email text;
update auth.users set email='machine-gm-volunteers@heartlandathleticsgroup.com' where id='00000000-0000-4000-8000-000000000301';
insert into hag_private.gm_volunteer_ingress_identity values ('00000000-0000-4000-8000-000000000301',false);
do $qa$
declare v jsonb;
begin
 if has_function_privilege('anon','public.hag_admin_gm_dormant_proof()','execute')
 or has_function_privilege('service_role','public.hag_admin_gm_dormant_proof()','execute') then raise exception 'Unexpected diagnostic grant';end if;
 execute 'set local role authenticated';
 perform set_config('hag.test.sid',gen_random_uuid()::text,true);
 perform set_config('hag.test.uid','00000000-0000-4000-8000-000000000302',true);
 begin perform public.hag_admin_gm_dormant_proof();raise exception 'Missing proof accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.proof','yes',true);
 perform set_config('hag.test.uid','00000000-0000-4000-8000-000000000301',true);
 begin perform public.hag_admin_gm_dormant_proof();raise exception 'Wrong actor accepted';exception when insufficient_privilege then null;end;
 perform set_config('hag.test.uid','00000000-0000-4000-8000-000000000302',true);
 v:=public.hag_admin_gm_dormant_proof();
 if v is distinct from '{"ok":true,"documentClosed":true,"campaignClosed":true,"bucketsReady":true,"machineDisabled":true}'::jsonb then raise exception 'Incorrect proof';end if;
 execute 'reset role';
 update hag_private.gm_document_gate set tax_enabled=true;
 update hag_private.gm_volunteer_ingress_identity set enabled=true;
 update hag_private.gm_volunteer_campaigns set enabled=true,opens_at=closes_at-interval '1 day';
 update storage.buckets set public=true where id='hag-gm-tax-private';
 execute 'set local role authenticated';
 if public.hag_admin_gm_dormant_proof() is distinct from '{"ok":true,"documentClosed":false,"campaignClosed":false,"bucketsReady":false,"machineDisabled":false}'::jsonb then raise exception 'Unsafe flags masked';end if;
end$qa$;
rollback;
