-- REVIEW ONLY. Requires accepted intake/acceptance and locked machine verifier schema.
-- No grants, tickets, keys or runtime activation in this migration.
-- Phase 6D.4: synthetic-only authorization. Genuine provisioning requires a future reviewed migration.
begin;
create table hag_private.sms_vault_provision_authorization(
 id uuid primary key, owner_id uuid not null, session_id uuid not null,
 issued_at timestamptz not null default clock_timestamp(), expires_at timestamptz not null,
 consumed_at timestamptz, created_ids uuid[], rolled_back_at timestamptz,
 check(expires_at>issued_at and expires_at<=issued_at+interval '5 minutes'),
 check(created_ids is null or cardinality(created_ids)=4),
 constraint sms_vault_synthetic_only check(id::text ~ '^cafe000[01]-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
alter table hag_private.sms_vault_provision_authorization enable row level security;
revoke all on hag_private.sms_vault_provision_authorization from public,anon,authenticated,service_role;

-- Independent owner-issued ticket; no client can create or extend authorization.
-- Use the exact existing administrator gate, including live session/passkey validation.
create function hag_private.sms_vault_provision_ready(p_id uuid)
returns boolean language plpgsql security definer set search_path='' as $ready$
begin
 if p_id is null or p_id::text !~ '^cafe000[01]-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 if not exists(select 1 from hag_private.sms_vault_provision_authorization where id=p_id and owner_id=auth.uid()
 and session_id::text=auth.jwt()->>'session_id' and consumed_at is null and issued_at<=clock_timestamp()
 and expires_at>clock_timestamp()) then return false; end if;
 -- Genuine provisioning is not supported by this candidate.
 return hag_private.sms_fixed_acceptance()
 and exists(select 1 from pg_catalog.pg_roles where rolname='hag_campaign_receipts_login' and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename='hag_campaign_receipts_login')
 and not exists(select 1 from hag_private.sms_fixed_rpc_verifiers)
 and not exists(select 1 from vault.secrets where name in ('hag_sms_fixed_rpc_v1_inbound','hag_sms_fixed_rpc_v1_receipts','hag_sms_fixed_rpc_v1_ack','hag_sms_fixed_rpc_v1_campaign','hag_sms_canary_v1_inbound','hag_sms_canary_v1_receipts','hag_sms_canary_v1_ack','hag_sms_canary_v1_campaign'));
end$ready$;
revoke all on function hag_private.sms_vault_provision_ready(uuid) from public,anon,authenticated,service_role;

create function hag_private.sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language plpgsql security definer set search_path='' as $commit$
declare ids uuid[]; a hag_private.sms_vault_provision_authorization; fixture text;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,'hag_sms_canary_v1_inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,'hag_sms_canary_v1_receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,'hag_sms_canary_v1_ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,'hag_sms_canary_v1_campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  -- Synthetic entries never become machine verifier mappings.
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else return false; end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
));
alter table hag_private.sms_vault_provision_authorization enable row level security;
revoke all on hag_private.sms_vault_provision_authorization from public,anon,authenticated,service_role;

-- Independent owner-issued ticket; no client can create or extend authorization.
-- Use the exact existing administrator gate, including live session/passkey validation.
create function hag_private.sms_vault_provision_ready(p_id uuid)
returns boolean language plpgsql security definer set search_path='' as $ready$
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 if not exists(select 1 from hag_private.sms_vault_provision_authorization where id=p_id and owner_id=auth.uid()
 and session_id::text=auth.jwt()->>'session_id' and consumed_at is null and issued_at<=clock_timestamp()
 and expires_at>clock_timestamp()) then return false; end if;
 -- Do not transport real derived keys unless the actual Data API session is safe.
 -- This is necessary, not sufficient: gateway/trace/log-drain verification remains mandatory.
 if p_id::text !~ '^cafe000[01]-' and (current_setting('log_parameter_max_length',true) is distinct from '0'
 or current_setting('log_parameter_max_length_on_error',true) is distinct from '0'
 or coalesce(current_setting('pgaudit.log_parameter',true),'off') is distinct from 'off') then return false; end if;
 return hag_private.sms_fixed_acceptance()
 and exists(select 1 from pg_catalog.pg_roles where rolname='hag_campaign_receipts_login' and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename='hag_campaign_receipts_login')
 and not exists(select 1 from hag_private.sms_fixed_rpc_verifiers)
 and not exists(select 1 from vault.secrets where name in ('hag_sms_fixed_rpc_v1_inbound','hag_sms_fixed_rpc_v1_receipts','hag_sms_fixed_rpc_v1_ack','hag_sms_fixed_rpc_v1_campaign','hag_sms_canary_v1_inbound','hag_sms_canary_v1_receipts','hag_sms_canary_v1_ack','hag_sms_canary_v1_campaign'));
end$ready$;
revoke all on function hag_private.sms_vault_provision_ready(uuid) from public,anon,authenticated,service_role;

create function hag_private.sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language plpgsql security definer set search_path='' as $commit$
declare ids uuid[]; a hag_private.sms_vault_provision_authorization; canary boolean; prefix text; fixture text;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
 then return false; end if;
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 if not exists(select 1 from hag_private.sms_vault_provision_authorization where id=p_id and owner_id=auth.uid()
 and session_id::text=auth.jwt()->>'session_id' and consumed_at is null and issued_at<=clock_timestamp()
 and expires_at>clock_timestamp()) then return false; end if;
 -- Do not transport real derived keys unless the actual Data API session is safe.
 -- This is necessary, not sufficient: gateway/trace/log-drain verification remains mandatory.
 if p_id::text !~ '^cafe000[01]-' and (current_setting('log_parameter_max_length',true) is distinct from '0'
 or current_setting('log_parameter_max_length_on_error',true) is distinct from '0'
 or coalesce(current_setting('pgaudit.log_parameter',true),'off') is distinct from 'off') then return false; end if;
 return hag_private.sms_fixed_acceptance()
 and exists(select 1 from pg_catalog.pg_roles where rolname='hag_campaign_receipts_login' and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename='hag_campaign_receipts_login')
 and not exists(select 1 from hag_private.sms_fixed_rpc_verifiers)
 and not exists(select 1 from vault.secrets where name in ('hag_sms_fixed_rpc_v1_inbound','hag_sms_fixed_rpc_v1_receipts','hag_sms_fixed_rpc_v1_ack','hag_sms_fixed_rpc_v1_campaign','hag_sms_canary_v1_inbound','hag_sms_canary_v1_receipts','hag_sms_canary_v1_ack','hag_sms_canary_v1_campaign'));
end$ready$;
revoke all on function hag_private.sms_vault_provision_ready(uuid) from public,anon,authenticated,service_role;

create function hag_private.sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language plpgsql security definer set search_path='' as $commit$
declare ids uuid[]; a hag_private.sms_vault_provision_authorization; canary boolean; prefix text; fixture text;
begin
 if p_id is null or p_id::text !~ '^cafe000[01]-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
));
alter table hag_private.sms_vault_provision_authorization enable row level security;
revoke all on hag_private.sms_vault_provision_authorization from public,anon,authenticated,service_role;

-- Independent owner-issued ticket; no client can create or extend authorization.
-- Use the exact existing administrator gate, including live session/passkey validation.
create function hag_private.sms_vault_provision_ready(p_id uuid)
returns boolean language plpgsql security definer set search_path='' as $ready$
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 if not exists(select 1 from hag_private.sms_vault_provision_authorization where id=p_id and owner_id=auth.uid()
 and session_id::text=auth.jwt()->>'session_id' and consumed_at is null and issued_at<=clock_timestamp()
 and expires_at>clock_timestamp()) then return false; end if;
 -- Do not transport real derived keys unless the actual Data API session is safe.
 -- This is necessary, not sufficient: gateway/trace/log-drain verification remains mandatory.
 if p_id::text !~ '^cafe000[01]-' and (current_setting('log_parameter_max_length',true) is distinct from '0'
 or current_setting('log_parameter_max_length_on_error',true) is distinct from '0'
 or coalesce(current_setting('pgaudit.log_parameter',true),'off') is distinct from 'off') then return false; end if;
 return hag_private.sms_fixed_acceptance()
 and exists(select 1 from pg_catalog.pg_roles where rolname='hag_campaign_receipts_login' and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename='hag_campaign_receipts_login')
 and not exists(select 1 from hag_private.sms_fixed_rpc_verifiers)
 and not exists(select 1 from vault.secrets where name in ('hag_sms_fixed_rpc_v1_inbound','hag_sms_fixed_rpc_v1_receipts','hag_sms_fixed_rpc_v1_ack','hag_sms_fixed_rpc_v1_campaign','hag_sms_canary_v1_inbound','hag_sms_canary_v1_receipts','hag_sms_canary_v1_ack','hag_sms_canary_v1_campaign'));
end$ready$;
revoke all on function hag_private.sms_vault_provision_ready(uuid) from public,anon,authenticated,service_role;

create function hag_private.sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language plpgsql security definer set search_path='' as $commit$
declare ids uuid[]; a hag_private.sms_vault_provision_authorization; canary boolean; prefix text; fixture text;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
 then return false; end if;
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
));
alter table hag_private.sms_vault_provision_authorization enable row level security;
revoke all on hag_private.sms_vault_provision_authorization from public,anon,authenticated,service_role;

-- Independent owner-issued ticket; no client can create or extend authorization.
-- Use the exact existing administrator gate, including live session/passkey validation.
create function hag_private.sms_vault_provision_ready(p_id uuid)
returns boolean language plpgsql security definer set search_path='' as $ready$
begin
 if p_id is null or p_id::text !~ '^cafe000[01]-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 if not exists(select 1 from hag_private.sms_vault_provision_authorization where id=p_id and owner_id=auth.uid()
 and session_id::text=auth.jwt()->>'session_id' and consumed_at is null and issued_at<=clock_timestamp()
 and expires_at>clock_timestamp()) then return false; end if;
 -- Do not transport real derived keys unless the actual Data API session is safe.
 -- This is necessary, not sufficient: gateway/trace/log-drain verification remains mandatory.
 if p_id::text !~ '^cafe000[01]-' and (current_setting('log_parameter_max_length',true) is distinct from '0'
 or current_setting('log_parameter_max_length_on_error',true) is distinct from '0'
 or coalesce(current_setting('pgaudit.log_parameter',true),'off') is distinct from 'off') then return false; end if;
 return hag_private.sms_fixed_acceptance()
 and exists(select 1 from pg_catalog.pg_roles where rolname='hag_campaign_receipts_login' and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename='hag_campaign_receipts_login')
 and not exists(select 1 from hag_private.sms_fixed_rpc_verifiers)
 and not exists(select 1 from vault.secrets where name in ('hag_sms_fixed_rpc_v1_inbound','hag_sms_fixed_rpc_v1_receipts','hag_sms_fixed_rpc_v1_ack','hag_sms_fixed_rpc_v1_campaign','hag_sms_canary_v1_inbound','hag_sms_canary_v1_receipts','hag_sms_canary_v1_ack','hag_sms_canary_v1_campaign'));
end$ready$;
revoke all on function hag_private.sms_vault_provision_ready(uuid) from public,anon,authenticated,service_role;

create function hag_private.sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language plpgsql security definer set search_path='' as $commit$
declare ids uuid[]; a hag_private.sms_vault_provision_authorization; canary boolean; prefix text; fixture text;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
 then return false; end if;
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 if not exists(select 1 from hag_private.sms_vault_provision_authorization where id=p_id and owner_id=auth.uid()
 and session_id::text=auth.jwt()->>'session_id' and consumed_at is null and issued_at<=clock_timestamp()
 and expires_at>clock_timestamp()) then return false; end if;
 -- Do not transport real derived keys unless the actual Data API session is safe.
 -- This is necessary, not sufficient: gateway/trace/log-drain verification remains mandatory.
 if p_id::text !~ '^cafe000[01]-' and (current_setting('log_parameter_max_length',true) is distinct from '0'
 or current_setting('log_parameter_max_length_on_error',true) is distinct from '0'
 or coalesce(current_setting('pgaudit.log_parameter',true),'off') is distinct from 'off') then return false; end if;
 return hag_private.sms_fixed_acceptance()
 and exists(select 1 from pg_catalog.pg_roles where rolname='hag_campaign_receipts_login' and not rolcanlogin and rolvaliduntil='2000-01-01 UTC'::timestamptz)
 and not exists(select 1 from pg_catalog.pg_stat_activity where usename='hag_campaign_receipts_login')
 and not exists(select 1 from hag_private.sms_fixed_rpc_verifiers)
 and not exists(select 1 from vault.secrets where name in ('hag_sms_fixed_rpc_v1_inbound','hag_sms_fixed_rpc_v1_receipts','hag_sms_fixed_rpc_v1_ack','hag_sms_fixed_rpc_v1_campaign','hag_sms_canary_v1_inbound','hag_sms_canary_v1_receipts','hag_sms_canary_v1_ack','hag_sms_canary_v1_campaign'));
end$ready$;
revoke all on function hag_private.sms_vault_provision_ready(uuid) from public,anon,authenticated,service_role;

create function hag_private.sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language plpgsql security definer set search_path='' as $commit$
declare ids uuid[]; a hag_private.sms_vault_provision_authorization; canary boolean; prefix text; fixture text;
begin
 if p_id is null or p_id::text !~ '^cafe000[01]-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
 then return false; end if;
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null or hag_private.admin_session_state() is distinct from 'authorized' then return false; end if;
 -- Serialize all provisioning attempts, including distinct tickets, without holding locks over network.
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.owner_id is distinct from auth.uid() or a.session_id::text is distinct from auth.jwt()->>'session_id'
 or a.consumed_at is not null or a.issued_at>clock_timestamp() or a.expires_at<=clock_timestamp() then return false; end if;
 -- Locks are short and local; all SMS gates must remain closed through commit.
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not hag_private.sms_vault_provision_ready(p_id) then return false; end if;
 update hag_private.sms_vault_provision_authorization set consumed_at=clock_timestamp() where id=p_id;
 -- Consume even a malformed or failed authorized attempt; never automatically retry.
 if not coalesce(p_inbound~'^[a-f0-9]{64}$' and p_receipts~'^[a-f0-9]{64}$' and p_ack~'^[a-f0-9]{64}$' and p_campaign~'^[a-f0-9]{64}$',false)
 or (select count(distinct x) from unnest(array[p_inbound,p_receipts,p_ack,p_campaign]) x)<>4 then return false; end if;
 canary:=p_id::text ~ '^cafe000[01]-';
 prefix:=case when canary then 'hag_sms_canary_v1_' else 'hag_sms_fixed_rpc_v1_' end;
 if canary then
  fixture:=replace(p_id::text,'-','');
  if p_inbound is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:inbound',fixture,'sha256'),'hex')
  or p_receipts is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:receipts',fixture,'sha256'),'hex')
  or p_ack is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:ack',reverse(fixture),'sha256'),'hex')
  or p_campaign is distinct from encode(extensions.hmac('HAG fixed SMS RPC v1:campaign',reverse(fixture),'sha256'),'hex') then return false; end if;
 end if;
 begin
  ids:=array[
   vault.create_secret(p_inbound,prefix||'inbound','HAG fixed RPC v1',null),
   vault.create_secret(p_receipts,prefix||'receipts','HAG fixed RPC v1',null),
   vault.create_secret(p_ack,prefix||'ack','HAG fixed RPC v1',null),
   vault.create_secret(p_campaign,prefix||'campaign','HAG fixed RPC v1',null)];
  -- Fault injection is possible only for an owner-issued synthetic ticket.
  if p_id::text like 'cafe0001-%' then raise exception 'synthetic rollback canary'; end if;
  if not canary then
   insert into hag_private.sms_fixed_rpc_verifiers(lane,vault_id) values
    ('inbound',ids[1]),('receipts',ids[2]),('ack',ids[3]),('campaign',ids[4]);
  end if;
  update hag_private.sms_vault_provision_authorization set created_ids=ids where id=p_id;
  return true;
 exception when others then
  -- Subtransaction rolls back every Vault write/mapping; never return SQLERRM or key material.
  return false;
 end;
end$commit$;
revoke all on function hag_private.sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;
create function public.hag_sms_vault_provision_ready(p_id uuid)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_ready(p_id)$$;
create function public.hag_sms_vault_provision_commit(p_id uuid,p_inbound text,p_receipts text,p_ack text,p_campaign text)
returns boolean language sql security invoker set search_path='' as $$select hag_private.sms_vault_provision_commit(p_id,p_inbound,p_receipts,p_ack,p_campaign)$$;
revoke all on function public.hag_sms_vault_provision_ready(uuid),public.hag_sms_vault_provision_commit(uuid,text,text,text,text) from public,anon,authenticated,service_role;

-- Owner-only independent rollback; only exact IDs created by this ticket, no preexisting secret or consent/history changes.
create function hag_private.sms_vault_provision_rollback(p_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $undo$
declare a hag_private.sms_vault_provision_authorization; n integer;
begin
 if session_user in ('authenticator','anon','authenticated','service_role') then return false; end if;
 perform pg_catalog.pg_advisory_xact_lock(846217,601);
 select * into a from hag_private.sms_vault_provision_authorization where id=p_id for update;
 if not found or a.created_ids is null or a.rolled_back_at is not null then return false; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton for share;
 perform 1 from hag_private.sms_enrollment_gate where singleton for share;
 perform 1 from hag_private.sms_release_gate where singleton for share;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' for share;
 perform 1 from hag_private.sms_budget_limits where singleton for share;
 if not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and not machine_enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled and not provider_reviewed)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or coalesce(has_function_privilege('anon',to_regprocedure('public.hag_sms_fixed_machine(text,text,uuid,bigint,text,text)'),'EXECUTE'),false)
 or exists(select 1 from hag_private.sms_fixed_rpc_nonces where lane in ('inbound','receipts','ack','campaign')) then return false; end if;
 if p_id::text ~ '^cafe000[01]-' then
  if exists(select 1 from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids)) then return false; end if;
  select count(*) into n from vault.secrets where (id,name) in
   ((a.created_ids[1],'hag_sms_canary_v1_inbound'),(a.created_ids[2],'hag_sms_canary_v1_receipts'),
    (a.created_ids[3],'hag_sms_canary_v1_ack'),(a.created_ids[4],'hag_sms_canary_v1_campaign'));
  if n<>4 then return false; end if;
 else
 select count(*) into n from hag_private.sms_fixed_rpc_verifiers v join vault.secrets s on s.id=v.vault_id
 where (v.lane,v.vault_id) in (('inbound',a.created_ids[1]),('receipts',a.created_ids[2]),('ack',a.created_ids[3]),('campaign',a.created_ids[4]))
 and s.name='hag_sms_fixed_rpc_v1_'||v.lane;
 if n<>4 then return false; end if;
 delete from hag_private.sms_fixed_rpc_verifiers where vault_id=any(a.created_ids);
 end if;
 delete from vault.secrets where id=any(a.created_ids);
 update hag_private.sms_vault_provision_authorization set rolled_back_at=clock_timestamp() where id=p_id;
 return true;
end$undo$;
revoke all on function hag_private.sms_vault_provision_rollback(uuid) from public,anon,authenticated,service_role;
commit;
