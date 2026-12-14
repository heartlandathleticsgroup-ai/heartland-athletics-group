-- Dormant Canadian preparation; no live admission or dispatch changes.
begin;
do $guard$ begin
 if not exists(select 1 from hag_private.sms_cycle_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_enrollment_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled and machine_enabled)
 or not exists(select 1 from hag_private.sms_release_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_practical_gate where singleton and not enabled)
 or not exists(select 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0)
 or not exists(select 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled)
 or exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled)
 or exists(select 1 from hag_private.sms_join_pending)
 or exists(select 1 from hag_private.sms_consent_cycles where confirmed_at is null and expires_at>clock_timestamp())
 then raise exception 'Closed-state prerequisites failed';end if;
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname in ('sms_admin_timezone','sms_cycle_eligible','sms_quiet_allowed','sms_record_inbound','sms_stage_join','sms_us_geographic_number','sms_us_jurisdiction','sport_sms_confirm','sport_sms_signup'))<>9
 or exists(select 1 from (values ('sms_admin_timezone','c50389108d719dfdf58c843c042a6029','{postgres=X/postgres,authenticated=X/postgres}'),
('sms_cycle_eligible','333a4c96039df7a1bcc5c9e2b5890b7f','{postgres=X/postgres}'),
('sms_quiet_allowed','091fed750e556d7d640884c9be740b28','{postgres=X/postgres}'),
('sms_record_inbound','0767206d624a8525ae6cf3e5c46329e1','{postgres=X/postgres}'),
('sms_stage_join','644c564b3303dcc12a52cb0508f54bfc','{postgres=X/postgres}'),
('sms_us_geographic_number','470634305fd3f659e17837bbcf3649bb','{postgres=X/postgres}'),
('sms_us_jurisdiction','00f42586e4bf882acd498ca9d3c8484c','{postgres=X/postgres}'),
('sport_sms_confirm','4b01c37bd5fe94b4ae67c49571ec2204','{postgres=X/postgres}'),
('sport_sms_signup','3541fad5c271c7cdef0e030365a91d04','{postgres=X/postgres}')) v(name,definition_hash,acl)
 where not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname=v.name and md5(pg_get_functiondef(p.oid))=v.definition_hash and p.proacl::text=v.acl and pg_get_userbyid(p.proowner)='postgres'))
 then raise exception 'Reviewed function definition or ACL changed';end if;
end $guard$;
-- CNA CO Code Status, December 14 2026: 55 geographic in-service codes.
create function hag_private.sms_number_country(p_dest text) returns text
language sql immutable set search_path='' as $$
 select case when hag_private.sms_us_geographic_number(p_dest) then 'US'
 when p_dest ~ '^[+]1[2-9][0-9]{2}[2-9][0-9]{6}$' and substring(p_dest from 3 for 3)=any(string_to_array('204 226 236 249 250 257 263 289 306 343 354 365 367 368 382 403 416 418 428 431 437 438 450 468 474 506 514 519 548 579 581 584 587 604 613 639 647 672 683 705 709 742 753 778 780 782 807 819 825 867 873 879 902 905 942',' ')) then 'CA' else null end
$$;
create function hag_private.sms_jurisdiction_country(p_region text) returns text
language sql immutable set search_path='' as $$
 select case when hag_private.sms_us_jurisdiction(p_region) then 'US'
 when p_region=any(array['AB','BC','MB','NB','NL','NS','NT','NU','ON','PE','QC','SK','YT']) then 'CA' else null end
$$;
create function hag_private.sms_ca_timezone_prepared(p_region text,p_zone text) returns boolean
language sql immutable set search_path='' as $$
 select coalesce(case p_region
 when 'AB' then p_zone=any(array['America/Edmonton'])
 when 'BC' then p_zone=any(array['America/Vancouver','America/Dawson_Creek','America/Fort_Nelson','America/Creston','America/Edmonton'])
 when 'MB' then p_zone=any(array['America/Winnipeg'])
 when 'NB' then p_zone=any(array['America/Moncton'])
 when 'NL' then p_zone=any(array['America/St_Johns','America/Goose_Bay','America/Halifax','America/Blanc-Sablon'])
 when 'NS' then p_zone=any(array['America/Halifax','America/Glace_Bay'])
 when 'NT' then p_zone=any(array['America/Edmonton','America/Inuvik'])
 when 'NU' then p_zone=any(array['America/Iqaluit','America/Rankin_Inlet','America/Resolute','America/Cambridge_Bay','America/Winnipeg','America/Edmonton','America/Atikokan'])
 when 'ON' then p_zone=any(array['America/Toronto','America/Thunder_Bay','America/Atikokan','America/Winnipeg'])
 when 'PE' then p_zone=any(array['America/Halifax'])
 when 'QC' then p_zone=any(array['America/Toronto','America/Blanc-Sablon','America/Halifax'])
 when 'SK' then p_zone=any(array['America/Regina','America/Swift_Current','America/Edmonton'])
 when 'YT' then p_zone=any(array['America/Whitehorse','America/Dawson'])
 else false end,false)
$$;
-- Separate live admission policy. Canada classified but expressly held until CASL,
-- local policy, template and provider acceptance. Do not turn this into a client switch.
create function hag_private.sms_geography_admitted(p_dest text) returns boolean
language sql immutable set search_path='' as $$
 select coalesce(hag_private.sms_number_country(p_dest)='US',false)
$$;
revoke all on function hag_private.sms_number_country(text),hag_private.sms_jurisdiction_country(text),hag_private.sms_ca_timezone_prepared(text,text),hag_private.sms_geography_admitted(text) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION hag_private.sms_admin_timezone(p_destination text, p_zone text, p_jurisdiction text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare proof jsonb; actor uuid; m uuid;
begin
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Access unavailable';end if;
 actor:=(proof->>'actor')::uuid;
 if not hag_private.sms_geography_admitted(p_destination) or p_confirmed is distinct from true or p_zone is null or p_zone not in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') or not hag_private.sms_us_jurisdiction(p_jurisdiction) then return jsonb_build_object('ok',false);end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_destination,0));
 select c.id into m from hag_private.hag_contact_methods c join hag_private.sport_preferences p on p.method_id=c.id
 where c.channel='sms' and c.destination=p_destination and c.verified_at is not null and p.status='active'
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=c.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=c.destination);
 if m is null then return jsonb_build_object('ok',false);end if;
 insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
 values(m,p_zone,clock_timestamp(),p_jurisdiction,actor)
 on conflict(method_id) do update set zone=excluded.zone,verified_at=excluded.verified_at,jurisdiction=excluded.jurisdiction,verified_by=excluded.verified_by;
 return jsonb_build_object('ok',true,'policyReviewed',exists(select 1 from hag_private.sms_jurisdiction_policy where jurisdiction=p_jurisdiction and review_expires_at>clock_timestamp()),'sendAuthorized',false);
end$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_cycle_eligible(p_review uuid, p_dest text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 select coalesce(exists(
 select 1 from hag_private.sms_cycle_review r join hag_private.hag_contact_methods m on m.id=r.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 join hag_private.sms_provider_blocks b on b.destination=m.destination
 where r.id=p_review and hag_private.sms_geography_admitted(p_dest) and m.channel='sms' and m.destination=p_dest and p.status='withdrawn' and p.revision=r.revision
 and r.reviewed_at<=clock_timestamp() and r.expires_at>clock_timestamp()
 and hag_private.sms_owner_pilot_open(r.reviewer,r.method_id,r.reviewed_at,r.expires_at)
 and b.blocked_at=r.blocked_at and b.provider_unblocked_at=r.unblocked_at and r.unblocked_at<=r.reviewed_at
 and exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason='stop')
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active and s.reason<>'stop')
 and not exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_confirmation_outbox q where q.method_id=m.id and q.state in ('queued','reserved','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack q where q.method_id=m.id and q.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue q where q.method_id=m.id and q.channel='sms' and q.state in ('queued','reserved','started','held'))
 ),false)
$function$;

CREATE OR REPLACE FUNCTION hag_private.sms_quiet_allowed(p_method uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce((select (p_at at time zone z.zone)::time>=greatest(time '08:00',j.opens_at)
 and (p_at at time zone z.zone)::time<least(time '19:00',j.closes_at)
 and extract(isodow from p_at at time zone z.zone)::integer=any(j.allowed_weekdays)
 from hag_private.sms_recipient_timezone z join hag_private.hag_contact_methods c on c.id=z.method_id
 join hag_private.sms_jurisdiction_policy j on j.jurisdiction=z.jurisdiction
 where z.method_id=p_method and c.channel='sms' and hag_private.sms_geography_admitted(c.destination) and hag_private.sms_us_jurisdiction(z.jurisdiction) and z.verified_by is not null
 and z.verified_at<=p_at and z.verified_at>p_at-interval '30 days' and j.review_expires_at>p_at),false)
$function$;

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

CREATE OR REPLACE FUNCTION hag_private.sms_stage_join(p_id uuid, p_name text, p_adult boolean, p_dest text, p_sports text[], p_updates text[], p_consent boolean, p_version text, p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k bytea; b text;
begin
 if p_id is null or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or not hag_private.sms_geography_admitted(p_dest) or p_name is null or char_length(btrim(p_name)) not between 1 and 120 or p_name ~ '[[:cntrl:]]' or p_hash is null or p_hash !~ '^[a-f0-9]{64}$' or not hag_private.sport_selection_valid(p_sports,p_updates) then return false;end if;
 if not hag_private.subscription_allow('sms-join-global','all',1,30) then return false;end if;
 select secret into strict k from hag_private.subscription_rate_key where singleton;
 b:=encode(extensions.hmac(convert_to('sms-join:'||p_dest,'UTF8'),k,'sha256'),'hex');
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_dest,0));
 if exists(select 1 from hag_private.sms_join_pending where request_id=p_id and destination=p_dest and display_name=btrim(p_name) and sports=p_sports and updates=p_updates and code_hash=decode(p_hash,'hex') and expires_at>clock_timestamp()) then return true;end if;
 if not hag_private.subscription_allow('sms-join-destination',b,15,3) then return false;end if;
 if exists(select 1 from hag_private.sms_provider_blocks where destination=p_dest) or exists(select 1 from hag_private.hag_contact_methods where channel='sms' and destination=p_dest) then return false;end if;
 delete from hag_private.sms_join_pending where destination=p_dest and expires_at<=clock_timestamp();
 insert into hag_private.sms_join_pending(request_id,destination,display_name,sports,updates,code_hash,version)
 values(p_id,p_dest,btrim(p_name),p_sports,p_updates,decode(p_hash,'hex'),p_version) on conflict do nothing;
 return found;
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
commit;
