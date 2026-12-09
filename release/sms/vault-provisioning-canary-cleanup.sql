-- Review only; independent retirement after hosted canary.
begin;
revoke execute on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text),hag_private.sms_vault_provision_ready(uuid),hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from authenticated;
commit;
begin;
select pg_catalog.pg_advisory_xact_lock(846217,601);
update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where consumed_at is null;
commit;
