-- Draft only. No production application or API grants.
begin;
create table hag_private.sms_cycle_gate(singleton boolean primary key check(singleton), enabled boolean not null default false);
insert into hag_private.sms_cycle_gate values(true,false);
-- Owner-reviewed, immutable evidence binding an existing method, revision and provider block.
create table hag_private.sms_cycle_review(
 id uuid primary key,method_id uuid not null references hag_private.hag_contact_methods(id),revision bigint not null,
 blocked_at timestamptz not null,unblocked_at timestamptz not null,reviewer uuid not null,
 reviewed_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,
 evidence_ref text not null check(length(evidence_ref) between 1 and 120),check(unblocked_at>=blocked_at),check(expires_at>reviewed_at)
);
create table hag_private.sms_consent_cycles(
 id uuid primary key,review_id uuid not null unique references hag_private.sms_cycle_review(id),
 method_id uuid not null references hag_private.hag_contact_methods(id),revision bigint not null,
 request_id uuid not null unique,code_hash bytea not null unique check(octet_length(code_hash)=32),
 sports text[] not null,updates text[] not null,version text not null,wording text not null,
 requested_at timestamptz not null default clock_timestamp(),expires_at timestamptz not null,
 confirmed_at timestamptz,confirm_sid text unique,check(expires_at>requested_at)
);
-- Independent durable acknowledgment history. No legacy outbox reset or historical SID reuse.
create table hag_private.sms_cycle_ack(
 cycle_id uuid primary key references hag_private.sms_consent_cycles(id),method_id uuid not null references hag_private.hag_contact_methods(id),
 created_at timestamptz not null default clock_timestamp(),state text not null default 'queued' check(state in ('queued','reserved','started','accepted','held','cancelled')),
 ticket uuid unique,provider_sid text unique check(provider_sid ~ '^SM[0-9A-Fa-f]{32}$'),started_at timestamptz,finished_at timestamptz,
 check((state='accepted')=(provider_sid is not null))
);
create table hag_private.sms_cycle_ack_receipts(
 cycle_id uuid not null references hag_private.sms_cycle_ack(cycle_id),provider_sid text not null,
 status text not null check(status in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled')),
 error_code text not null default '',received_at timestamptz not null default clock_timestamp(),
 primary key(cycle_id,provider_sid,status,error_code)
);
-- No runtime role can use these tables or functions yet. Owner-only isolated execution.
alter table hag_private.sms_cycle_gate enable row level security;
alter table hag_private.sms_cycle_review enable row level security;
alter table hag_private.sms_consent_cycles enable row level security;
alter table hag_private.sms_cycle_ack enable row level security;
alter table hag_private.sms_cycle_ack_receipts enable row level security;
revoke all on hag_private.sms_cycle_gate,hag_private.sms_cycle_review,hag_private.sms_consent_cycles,hag_private.sms_cycle_ack,hag_private.sms_cycle_ack_receipts from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;

create function hag_private.sms_cycle_eligible(p_review uuid,p_dest text)
returns boolean language sql set search_path='' as $$
 select coalesce(exists(
 select 1 from hag_private.sms_cycle_review r join hag_private.hag_contact_methods m on m.id=r.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 join hag_private.sms_provider_blocks b on b.destination=m.destination
 where r.id=p_review and m.channel='sms' and m.destination=p_dest and p.status='withdrawn' and p.revision=r.revision
 and r.reviewed_at<=clock_timestamp() and r.expires_at>clock_timestamp()
 and b.blocked_at=r.blocked_at and b.provider_unblocked_at=r.unblocked_at and r.unblocked_at<=r.reviewed_at
 and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason='stop')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason<>'stop')
 and not exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_confirmation_outbox q where q.method_id=m.id and q.state in ('queued','reserved','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack q where q.method_id=m.id and q.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue q where q.method_id=m.id and q.channel='sms' and q.state in ('queued','reserved','started','held'))
 ),false)
$$;
create function hag_private.sms_cycle_stage(p_review uuid,p_request uuid,p_dest text,p_adult boolean,p_consent boolean,p_version text,p_sports text[],p_updates text[],p_hash text)
returns boolean language plpgsql set search_path='' as $$
declare r hag_private.sms_cycle_review; now_at timestamptz;
begin
 if not exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled) or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and enabled) then return false;end if;
 if p_review is null or p_request is null or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or p_hash is null or p_hash !~ '^[a-f0-9]{64}$' or not hag_private.sport_selection_valid(p_sports,p_updates) then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 if not hag_private.sms_cycle_eligible(p_review,p_dest) then return false;end if;
 if not hag_private.subscription_issue_budget('sms',p_dest) then return false;end if;
 select * into r from hag_private.sms_cycle_review where id=p_review for update;
 now_at:=clock_timestamp();
 insert into hag_private.sms_consent_cycles(id,review_id,method_id,revision,request_id,code_hash,sports,updates,version,wording,requested_at,expires_at)
 values(gen_random_uuid(),r.id,r.method_id,r.revision,p_request,decode(p_hash,'hex'),p_sports,p_updates,p_version,hag_private.sport_wording('sms'),now_at,least(r.expires_at,now_at+interval '15 minutes'))
 on conflict do nothing;
 return found;
end$$;
create function hag_private.sms_cycle_confirm(p_dest text,p_code text,p_sid text)
returns boolean language plpgsql set search_path='' as $$
declare c hag_private.sms_consent_cycles; m uuid; rev bigint; topics text[]; topic text; sub uuid; ev uuid;
begin
 if not exists(select 1 from hag_private.sms_cycle_gate where singleton and enabled) or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and enabled) then return false;end if;
 if p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_code is null or p_code !~ '^[a-f0-9]{24}$' or p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 select x.* into c from hag_private.sms_consent_cycles x join hag_private.hag_contact_methods cm on cm.id=x.method_id where cm.channel='sms' and cm.destination=p_dest and x.code_hash=extensions.digest(p_code,'sha256') and x.confirmed_at is null and x.expires_at>clock_timestamp() for update of x;
 if c.id is null or not hag_private.sms_cycle_eligible(c.review_id,p_dest) or not hag_private.sport_selection_valid(c.sports,c.updates) then return false;end if;
 -- Existing provider event ledger owns inbound SID deduplication.
 insert into hag_private.sms_provider_events(message_sid,destination,kind) values(p_sid,p_dest,'join') on conflict do nothing;
 if not found then return false;end if;
 m:=c.method_id;
 select array_agg(distinct legacy_topic) into topics from hag_private.sport_update_types where code=any(c.updates);
 if not hag_private.subscription_topics_valid(topics) or cardinality(topics)=0 then raise exception 'Consent topics changed';end if;
 -- Only the reviewed STOP projection is cleared. Review row permanently retains block/unblock evidence.
 update hag_private.hag_suppressions set active=false where contact_method_id=m and reason='stop' and active;
 delete from hag_private.sms_provider_blocks where destination=p_dest;
 update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
 foreach topic in array topics loop
  insert into hag_private.hag_subscriptions(contact_method_id,channel,topic_code,status) values(m,'sms',topic,'pending') on conflict(contact_method_id,topic_code) do update set status='pending',confirmation_event_id=null returning id into sub;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(sub,'requested','draft-3c3-v1',hag_private.subscription_wording('sms'),'website','sms');
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(sub,'confirmed','draft-3c3-v1',hag_private.subscription_wording('sms'),'sms_confirmation','sms') returning id into ev;
  update hag_private.hag_subscriptions set status='active',confirmation_event_id=ev where id=sub;
 end loop;
 update hag_private.sport_preferences set sports=c.sports,update_types=c.updates,status='active',revision=revision+2,updated_at=clock_timestamp() where method_id=m returning revision into rev;
 insert into hag_private.sport_consent_events(method_id,revision,channel,sports,update_types,event_kind,version,wording) values(m,rev-1,'sms',c.sports,c.updates,'requested',c.version,c.wording),(m,rev,'sms',c.sports,c.updates,'confirmed',c.version,c.wording);
 update hag_private.hag_contact_methods set verified_at=clock_timestamp() where id=m;
 update hag_private.sms_consent_cycles set confirmed_at=clock_timestamp(),confirm_sid=p_sid where id=c.id;
 insert into hag_private.sms_cycle_ack(cycle_id,method_id) values(c.id,m);
 return true;
end$$;
revoke execute on function hag_private.sms_cycle_eligible(uuid,text),hag_private.sms_cycle_stage(uuid,uuid,text,boolean,boolean,text,text[],text[],text),hag_private.sms_cycle_confirm(text,text,text) from public,anon,authenticated,service_role,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;
