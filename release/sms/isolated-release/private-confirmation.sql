-- Draft only. No grants, grants of consent, production inserts or external calls.
-- One lifetime slot for this specific owner test. Never delete or recycle it.
-- A trusted administrator must bind the verified actor and method, current
-- subscription revision, independently reviewed all-in cost and short expiry.
-- Reserve the full 10 cents against other spend before funding the slot.
create table hag_private.sms_owner_probe (
 singleton boolean primary key default true check(singleton),
 actor uuid not null, method uuid not null, cycle uuid not null,
 revision bigint not null, destination_hash bytea not null,
 approved_at timestamptz not null, expires_at timestamptz not null,
 check(expires_at > approved_at and expires_at <= approved_at + interval '15 minutes'),
 total_micros integer not null check(total_micros between 1 and 100000),
 reserved_micros integer not null check(reserved_micros=100000),
 ticket uuid unique, deadline timestamptz, receipt text unique,
 state text not null default 'ready' check(state in
 ('ready','claimed','submitted','held','review','provider-blocked','accepted','delivered','failed'))
);
revoke all on hag_private.sms_owner_probe from public,anon,authenticated,service_role;
alter table hag_private.sms_owner_probe enable row level security;

-- Two separate committed transactions. Only a null ticket can claim.
-- No caller-supplied phone, amount, body, permission or destination override.
create function hag_private.sms_owner_probe_step(k uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare r hag_private.sms_owner_probe; d text; t timestamptz; cutoff timestamptz;
begin
 if current_setting('transaction_isolation')<>'read committed' then return null; end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and machine_enabled for share;
 if not found then return null; end if;
 perform 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and not enabled order by lane for share;
 if (select count(*) from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and not enabled)<>2 then return null; end if;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled for share;
 if not found then return null; end if;
 select * into r from hag_private.sms_owner_probe where singleton for update;
 if not found or (k is null and r.state<>'ready') or
   (k is not null and (r.state<>'claimed' or k is distinct from r.ticket)) then return null; end if;
 select destination into d from hag_private.hag_contact_methods where id=r.method and channel='sms';
 if d is null or extensions.digest(convert_to(d,'UTF8'),'sha256') is distinct from r.destination_hash then return null; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 perform 1 from hag_private.hag_contact_methods m
 join hag_private.sport_preferences p on p.method_id=m.id
 join hag_private.sms_consent_cycles c on c.method_id=m.id and c.id=r.cycle
 join hag_private.sms_invalid_join_review_audit a on a.method_id=m.id and a.actor=r.actor
 where m.id=r.method and m.destination=d and m.channel='sms' and m.verified_at is not null
 and c.confirmed_at is not null and c.confirm_sid is not null and p.status='active'
 and p.revision=r.revision and p.revision=c.revision+2 and p.sports=c.sports and p.update_types=c.updates
 and exists(select from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status='active')
 and not exists(select from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select from hag_private.sms_provider_blocks b where b.destination=d)
 for share of m,p,c,a;
 if not found then return null; end if;
 t:=clock_timestamp();
 cutoff:=least(r.expires_at,t+interval '30 seconds',r.deadline);
 if t<r.approved_at or cutoff<t+interval '5 seconds'
 or hag_private.sms_quiet_allowed(r.method,t) is not true
 or hag_private.sms_quiet_allowed(r.method,cutoff) is not true then return null; end if;
 if k is null then
   r.ticket:=gen_random_uuid();
   update hag_private.sms_owner_probe set state='claimed',ticket=r.ticket,deadline=cutoff where singleton;
 else
   update hag_private.sms_owner_probe set state='submitted' where singleton;
 end if;
 return jsonb_build_object('ticket',r.ticket,'revision',r.revision,'destination',d,
 'digest','60e389b5c8cddf7f762f3344db93987e16ab17ac8b8e7ca8ae48602295eb13b3','totalMicros',r.total_micros,'remainingMs',floor(extract(epoch from cutoff-t)*1000),
 'ownerVerified',true,'activeConsent',true,'unsuppressed',true,'usLocalWindow',true,
 'publicClosed',true,'campaignsClosed',true,'grantCurrent',true,'reserved',true);
end $$;
revoke all on function hag_private.sms_owner_probe_step(uuid) from public,anon,authenticated,service_role;

-- Acceptance is distinct from signed delivery evidence. No transition back to ready.
create function hag_private.sms_owner_probe_finish(k uuid,outcome text,sid text) returns boolean
language plpgsql security invoker set search_path='' as $$
begin
 update hag_private.sms_owner_probe set state=outcome,receipt=sid
 where singleton and ticket=k and state='submitted' and
 ((outcome='accepted' and sid ~ '^SM[0-9a-fA-F]{32}$') or
 (outcome in ('held','review','provider-blocked') and sid is null));
 return found;
end $$;
revoke all on function hag_private.sms_owner_probe_finish(uuid,text,text) from public,anon,authenticated,service_role;
