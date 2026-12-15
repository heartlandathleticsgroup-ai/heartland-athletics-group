CREATE OR REPLACE FUNCTION hag_private.sms_marketing_confirmation_complete(p_method uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select exists(select 1 from hag_private.sms_consent_cycles c
 join hag_private.sms_cycle_ack a on a.cycle_id=c.id and a.method_id=c.method_id
 join hag_private.sport_preferences p on p.method_id=c.method_id
 join hag_private.hag_contact_methods m on m.id=p.method_id
 where m.id=p_method and m.channel='sms' and p.status='active' and p.revision=c.revision+2
 and p.sports=c.sports and p.update_types=c.updates and c.confirmed_at is not null
 and a.state='accepted' and a.provider_sid is not null and a.delivery_status='delivered' and a.started_at is not null and not a.review_required
 and not exists(select 1 from hag_private.sms_consent_cycles n where n.method_id=m.id and n.revision>c.revision)
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination))
$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_record_delivery(p_sid text, p_dest text, p_status text, p_error text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m uuid; old_status text; old_rank integer; new_rank integer;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_status is null or p_status not in ('accepted','queued','sending','sent','delivered','undelivered','failed','canceled') or (p_error is not null and p_error !~ '^[0-9]{1,8}$') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 select q.method_id into m from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.provider_sid=p_sid and q.state='accepted' and c.channel='sms' and c.destination=p_dest for update of q;
 -- Unknown or early receipt is NOT attributed to a subscriber. Adapter returns 503;
 -- production must reconcile early/lost callbacks against the provider API before release.
 if m is null then return false;end if;
 insert into hag_private.sms_delivery_state(provider_sid,status) values(p_sid,'accepted') on conflict do nothing;
 select status into old_status from hag_private.sms_delivery_state where provider_sid=p_sid for update;
 insert into hag_private.sms_delivery_receipts(provider_sid,status,error_code) values(p_sid,p_status,coalesce(p_error,'')) on conflict do nothing;
 if not found then return true;end if;
 old_rank:=case old_status when 'accepted' then 0 when 'queued' then 1 when 'sending' then 2 when 'sent' then 3 else 4 end;
 new_rank:=case p_status when 'accepted' then 0 when 'queued' then 1 when 'sending' then 2 when 'sent' then 3 else 4 end;
 update hag_private.sms_delivery_state set status=case when new_rank>old_rank then p_status else old_status end,
 review_required=review_required or (old_rank=4 and new_rank=4 and old_status<>p_status) or p_error in ('21610','30630') is true,
 updated_at=clock_timestamp() where provider_sid=p_sid;
 -- Explicit provider opt-out error must suppress even if delivery statuses conflict.
 if p_error in ('21610','30630') then
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider status reported blocked SMS destination.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
  update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
 end if;
 return true;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_record_inbound(p_sid text, p_dest text, p_kind text, p_code text DEFAULT NULL::text, p_review text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare pending hag_private.sms_join_pending; m uuid; raw text;
begin
 if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_kind is null or p_kind not in ('stop','start','help','join','review') then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 insert into hag_private.sms_provider_events(message_sid,destination,kind) values(p_sid,p_dest,p_kind) on conflict do nothing;
 if not found then return true;end if;
 if p_kind='stop' then
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest for update;
  if m is not null then
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','Provider-confirmed SMS revocation.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
   update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
   insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
   update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
  end if;
 elsif p_kind='review' then
  -- Unknown replies might be reasonable-language opt-outs. Conservatively stop
  -- marketing while a staff member reviews the actual text. Never auto-unblock.
  insert into hag_private.sms_review_queue(message_sid,reply_text) values(p_sid,left(coalesce(p_review,''),1600));
  insert into hag_private.sms_provider_blocks(destination) values(p_dest) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  delete from hag_private.sms_join_pending where destination=p_dest;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
  if m is not null then
   insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'manual',true) on conflict(contact_method_id,reason) do update set active=true;
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
   select id,'withdrawn','hag-sports-v1','SMS reply requires manual review; marketing withdrawn conservatively.','manual_revocation','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
   update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
   update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=m and used_at is null and purpose<>'unsubscribe';
  end if;
 elsif p_kind='start' then
  update hag_private.sms_provider_blocks set provider_unblocked_at=clock_timestamp() where destination=p_dest;
 elsif p_kind='join' then
  if not hag_private.sms_geography_admitted(p_dest) or p_code is null or p_code !~ '^[a-f0-9]{24}$' or exists(select 1 from hag_private.sms_provider_blocks where destination=p_dest) then return true;end if;
  select * into pending from hag_private.sms_join_pending where destination=p_dest and code_hash=extensions.digest(p_code,'sha256') and expires_at>clock_timestamp() for update;
  if pending.request_id is null then return true;end if;
  -- Existing atomic sport SMS confirmation remains authoritative; the raw capability
  -- never leaves this transaction. Any failed creation/confirmation rolls back.
  raw:=hag_private.sport_sms_signup(pending.request_id,pending.display_name,true,p_dest,pending.sports,pending.updates,true,pending.version);
  if raw is null or not hag_private.sport_sms_confirm(raw) then raise exception 'SMS confirmation unavailable';end if;
  select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_dest;
  insert into hag_private.sms_confirmation_outbox(method_id) values(m) on conflict do nothing;
  delete from hag_private.sms_join_pending where request_id=pending.request_id;
 end if;
 if p_kind in ('stop','review') and m is not null then update hag_private.sms_confirmation_outbox set state='cancelled',finished_at=clock_timestamp() where method_id=m and state='queued';end if;
 return true;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sport_initial(p_method uuid, p_sports text[], p_updates text[], p_adult boolean, p_consent boolean, p_version text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare m hag_private.hag_contact_methods; st text;
begin
 if p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or not hag_private.sport_selection_valid(p_sports,p_updates) then return false;end if;
 select * into m from hag_private.hag_contact_methods where id=p_method;
 if m.id is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||m.channel||':'||m.destination,0));
 if exists(select 1 from hag_private.hag_suppressions where contact_method_id=m.id and active) or not exists(select 1 from hag_private.hag_subscriptions where contact_method_id=m.id and status in ('active','pending')) then return false;end if;
 st:=case when m.channel='sms' then 'pending' else 'active' end;
 if m.channel='email' and not exists(select 1 from hag_private.hag_subscriptions where contact_method_id=m.id and status='active') then return false;end if;
 insert into hag_private.sport_preferences(method_id,channel,sports,update_types,status) values(m.id,m.channel,p_sports,p_updates,st) on conflict do nothing;
 if not found then return false;end if;
 insert into hag_private.sport_consent_events(method_id,revision,channel,sports,update_types,event_kind,version,wording) values(m.id,1,m.channel,p_sports,p_updates,'requested',p_version,hag_private.sport_wording(m.channel));
 return true;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sport_sms_confirm(p_raw text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare p hag_private.sport_preferences; d text; rev bigint; outcome jsonb;
begin
 if p_raw is null or p_raw !~ '^[a-f0-9]{64}$' then return false;end if;
 select x.method_id,x.revision,m.destination into p.method_id,rev,d from hag_private.sport_sms_confirmation x join hag_private.hag_contact_methods m on m.id=x.method_id where x.token_hash=extensions.digest(p_raw,'sha256');
 if p.method_id is null or not hag_private.sms_geography_admitted(d) then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into p from hag_private.sport_preferences where method_id=p.method_id for update;
 if p.channel<>'sms' or p.revision<>rev or p.status<>'pending' or exists(select 1 from hag_private.hag_suppressions where contact_method_id=p.method_id and active) then return false;end if;
 outcome:=hag_private.subscription_redeem(p_raw,'confirm');
 if outcome->>'ok' is distinct from 'true' then return false;end if;
 update hag_private.sport_preferences set status='active',revision=revision+1,updated_at=clock_timestamp() where method_id=p.method_id returning * into p;
 insert into hag_private.sport_consent_events(method_id,revision,channel,sports,update_types,event_kind,version,wording) values(p.method_id,p.revision,p.channel,p.sports,p.update_types,'confirmed','hag-sports-v1',hag_private.sport_wording('sms'));
 delete from hag_private.sport_sms_confirmation where token_hash=extensions.digest(p_raw,'sha256');
 return true;
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sport_sms_signup(p_id uuid, p_name text, p_adult boolean, p_destination text, p_sports text[], p_updates text[], p_consent boolean, p_version text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare legacy text[]; m uuid; raw text; claim uuid;
begin
 if p_id is null or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or not hag_private.sport_selection_valid(p_sports,p_updates) or not hag_private.sms_geography_admitted(p_destination) or not hag_private.subscription_destination_valid('sms',p_destination) then return null;end if;
 if not hag_private.subscription_issue_budget('sms',p_destination) then return null;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_destination,0));
 if exists(select 1 from hag_private.hag_contact_methods where channel='sms' and destination=p_destination) then return null;end if;
 insert into hag_private.subscription_issue_keys(request_id,channel) values(p_id,'sms') on conflict do nothing returning request_id into claim;
 if claim is null then return null;end if;
 select array_agg(distinct legacy_topic) into legacy from hag_private.sport_update_types where code=any(p_updates);
 raw:=hag_private.subscription_request(p_name,p_adult,'sms',p_destination,legacy,p_consent,'draft-3c3-v1');
 if raw is null then return null;end if;
 select id into m from hag_private.hag_contact_methods where channel='sms' and destination=p_destination;
 if not hag_private.sport_initial(m,p_sports,p_updates,p_adult,p_consent,p_version) then raise exception 'Sport SMS atomicity failed';end if;
 insert into hag_private.sport_sms_confirmation values(extensions.digest(raw,'sha256'),m,1);
 -- Raw capability is for future verified provider delivery only, never a public response.
 return raw;
end$function$;

revoke all on function hag_private.sms_record_inbound(text,text,text,text,text),hag_private.sms_marketing_confirmation_complete(uuid),hag_private.sms_record_delivery(text,text,text,text),hag_private.sport_sms_signup(uuid,text,boolean,text,text[],text[],boolean,text),hag_private.sport_sms_confirm(text),hag_private.sport_initial(uuid,text[],text[],boolean,boolean,text) from public,anon,authenticated,service_role;
