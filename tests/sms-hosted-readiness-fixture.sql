-- Extend Phase 6C fixture in a separate disposable database. No live data.
drop function hag_private.sport_sms_signup(uuid,text,boolean,text,text[],text[],boolean,text);
drop function hag_private.sport_sms_confirm(text);
create role hag_sms_intake nologin;
create role hag_sms_dispatch nologin;
grant usage on schema hag_private to hag_sms_intake,hag_sms_dispatch;
create table hag_private.hag_contacts(id uuid primary key default gen_random_uuid(),display_name text not null,adult_confirmed boolean not null);
alter table hag_private.hag_contact_methods add column contact_id uuid references hag_private.hag_contacts,add column verified_at timestamptz;
alter table hag_private.hag_subscriptions add column channel text,add column topic_code text,add column topic_purpose text default 'subscription',add column confirmation_event_id uuid,add constraint fixture_subscription_unique unique(contact_method_id,topic_code),add constraint fixture_active_evidence check(status<>'active' or confirmation_event_id is not null or channel='email');
alter table hag_private.sport_preferences alter column revision set default 1,alter column updated_at set default clock_timestamp();
alter table hag_private.subscription_capabilities add column token_hash bytea primary key,add column snapshot uuid[],add column expires_at timestamptz;
alter table hag_private.sms_join_pending alter column expires_at set default clock_timestamp()+interval '15 minutes',add constraint fixture_code_unique unique(code_hash);
alter table hag_private.sms_confirmation_outbox add column created_at timestamptz default clock_timestamp(),add column expires_at timestamptz default clock_timestamp()+interval '15 minutes',add column reserved_at timestamptz,add constraint fixture_ticket_unique unique(ticket);
alter table hag_private.sms_early_receipts add column received_at timestamptz default clock_timestamp();
alter table hag_private.campaign_early_receipts add column received_at timestamptz default clock_timestamp();
alter table hag_private.sms_budget_reservations add column local_day date,add column local_month date,add column segments integer;
alter table hag_private.campaign_unit_reservations add column channel text,add column local_day date,add column local_month date,add column units integer;
create table hag_private.hag_topics(code text,purpose text,active boolean,primary key(code,purpose));
insert into hag_private.hag_topics values('hag-announcements','subscription',true),('enforcers-updates','subscription',true);
create table hag_private.sport_catalog(code text primary key,active boolean);
insert into hag_private.sport_catalog values('basketball',true);
create table hag_private.sport_update_types(code text primary key,legacy_topic text,scope text);
insert into hag_private.sport_update_types values('general','hag-announcements','general'),('enforcers','enforcers-updates','basketball');
create table hag_private.sport_sms_confirmation(token_hash bytea primary key,method_id uuid,revision bigint);
create table hag_private.subscription_issue_keys(request_id uuid,channel text,primary key(request_id,channel));
create table hag_private.subscription_abuse(scope text,bucket text,window_start timestamptz,hits integer,primary key(scope,bucket,window_start));
create table hag_private.subscription_rate_key(singleton boolean primary key,secret bytea);
insert into hag_private.subscription_rate_key values(true,extensions.gen_random_bytes(32));
create table hag_private.sms_release_gate(singleton boolean primary key,enabled boolean);
insert into hag_private.sms_release_gate values(true,false);
create table hag_private.sms_worker_nonces(nonce uuid primary key,issued_at timestamptz);
create table hag_private.sms_budget_limits(singleton boolean primary key,daily_segments int,monthly_segments int);
insert into hag_private.sms_budget_limits values(true,0,0);
create table hag_private.sms_recipient_timezone(method_id uuid primary key,zone text,verified_at timestamptz,jurisdiction text,verified_by uuid);
create table hag_private.sms_jurisdiction_policy(jurisdiction text primary key,opens_at time,closes_at time,allowed_weekdays int[],review_expires_at timestamptz);
CREATE OR REPLACE FUNCTION hag_private.subscription_allow(p_scope text, p_bucket text, p_minutes integer, p_max integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare w timestamptz; n integer;
begin
 w:=to_timestamp(floor(extract(epoch from clock_timestamp())/(60*p_minutes))*(60*p_minutes));
 insert into hag_private.subscription_abuse(scope,bucket,window_start,hits) values(p_scope,p_bucket,w,1)
 on conflict(scope,bucket,window_start) do update set hits=least(hag_private.subscription_abuse.hits+1,p_max+1)
 returning hits into n;
 return n<=p_max;
end $function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_wording(c text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select case c when 'email' then 'I agree to receive marketing email from Heartland Athletics Group for the email topics I select. I can unsubscribe at any time. Consent is optional.' when 'sms' then 'I agree to receive recurring automated marketing text messages from Heartland Athletics Group at the number I provide, for the SMS topics I select. Message frequency varies. Message and data rates may apply. Reply STOP to opt out or HELP for help. Consent is not a condition of purchase.' end
$function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_destination_valid(c text, d text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select coalesce((c='email' and char_length(d)<=254 and d=lower(btrim(d)) and char_length(split_part(d,'@',1)) between 1 and 64 and d ~ '^[a-z0-9!#$%&''*+/=?^_`{|}~.-]+@[a-z0-9]([a-z0-9-]*[a-z0-9])?([.][a-z0-9]([a-z0-9-]*[a-z0-9])?)+$' and split_part(d,'@',1) not like '.%' and split_part(d,'@',1) not like '%.' and position('..' in d)=0 and not exists(select 1 from unnest(string_to_array(split_part(d,'@',2),'.')) as l where length(l)>63)) or (c='sms' and d ~ '^[+][1-9][0-9]{7,14}$'),false)
$function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_topics_valid(a text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(cardinality(a) between 0 and 9 and (cardinality(a)=0 or array_ndims(a)=1) and (select count(distinct x) from unnest(a) x)=cardinality(a) and not exists(select 1 from unnest(a) x where not exists(select 1 from hag_private.hag_topics t where t.code=x and t.purpose='subscription' and t.active and t.code in ('hag-announcements','enforcers-updates','enforcers-tryouts','gus-macker-local','gus-macker-registration','camps-clinics','tournaments-events','sponsorship-updates','volunteer-updates'))),false)
$function$
;

CREATE OR REPLACE FUNCTION hag_private.sport_selection_valid(s text[], u text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(s is not null and u is not null and cardinality(s)<=40 and cardinality(u) between 1 and 9
 and array_position(s,null) is null and array_position(u,null) is null
 and cardinality(s)=(select count(distinct x) from unnest(s) x) and cardinality(u)=(select count(distinct x) from unnest(u) x)
 and (not ('all-sports'=any(s)) or cardinality(s)=1)
 and not exists(select 1 from unnest(s) x where x<>'all-sports' and not exists(select 1 from hag_private.sport_catalog c where c.code=x and c.active))
 and not exists(select 1 from unnest(u) x where not exists(select 1 from hag_private.sport_update_types t where t.code=x))
 and (cardinality(s)>0 or not exists(select 1 from hag_private.sport_update_types t where t.code=any(u) and t.scope in ('sport','basketball')))
 and (not (u && array['enforcers','gus-macker']) or s && array['basketball','all-sports']),false)
$function$
;

CREATE OR REPLACE FUNCTION hag_private.sport_wording(c text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select hag_private.subscription_wording(c)||' I choose the listed sports and types of updates for this channel. Sport-specific updates must match both choices. All current and future sports includes sports added later only if selected.'
$function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_issue_budget(p_channel text, p_destination text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare k bytea; b text;
begin
 -- Global ceiling before allocating a destination bucket; serialize issuance.
 if not hag_private.subscription_allow('issue-global','all',1,30) then return false; end if;
 if not hag_private.subscription_allow('issue-hour','all',60,300) then return false; end if;
 select secret into strict k from hag_private.subscription_rate_key where singleton;
 b:=encode(extensions.hmac(convert_to(p_channel||':'||p_destination,'UTF8'),k,'sha256'),'hex');
 -- Expired metadata is removed by the separate bounded maintenance operation.

 return hag_private.subscription_allow('issue-destination',b,15,3);
end $function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_new_token(m uuid, p text, s uuid[] DEFAULT '{}'::uuid[])
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare raw text:=encode(extensions.gen_random_bytes(32),'hex');
begin
 insert into hag_private.subscription_capabilities(token_hash,method_id,purpose,snapshot,expires_at)
 values(extensions.digest(raw,'sha256'),m,p,s,clock_timestamp()+case when p='unsubscribe' then interval '60 days' when p='edit' then interval '15 minutes' else interval '30 minutes' end);
 return raw;
end $function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_take(p_raw text, p_purpose text)
 RETURNS hag_private.subscription_capabilities
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare cap hag_private.subscription_capabilities; c text; d text; h bytea;
begin
 if p_raw is null or p_raw !~ '^[0-9a-f]{64}$' then return null; end if;
 h:=extensions.digest(p_raw,'sha256');
 select t.* into cap from hag_private.subscription_capabilities t where t.token_hash=h and t.purpose=p_purpose and t.used_at is null and t.expires_at>clock_timestamp();
 if cap.method_id is null then return null; end if;
 select channel,destination into c,d from hag_private.hag_contact_methods where id=cap.method_id;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||c||':'||d,0));
 update hag_private.subscription_capabilities set used_at=clock_timestamp() where token_hash=h and purpose=p_purpose and used_at is null and expires_at>clock_timestamp() returning * into cap;
 return cap;
end $function$
;

CREATE OR REPLACE FUNCTION hag_private.stage_subscription_request(p_name text, p_adult boolean, p_channel text, p_destination text, p_topics text[], p_consent boolean, p_version text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare method_id uuid; contact_id uuid; sub_id uuid; topic text; wording text; version constant text:='draft-3c3-v1';
begin
 if p_name is null or char_length(btrim(p_name)) not between 1 and 120 or p_name ~ '[[:cntrl:]]' or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from version then raise exception 'Invalid request' using errcode='22023'; end if;
 if p_channel is null or p_channel not in ('email','sms') or p_destination is null then raise exception 'Invalid contact method' using errcode='22023'; end if;
 if (p_channel='email' and (char_length(p_destination)>254 or p_destination<>lower(btrim(p_destination)) or p_destination !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or p_destination ~ '[[:cntrl:]]')) or (p_channel='sms' and p_destination !~ '^[+][1-9][0-9]{7,14}$') then raise exception 'Invalid contact method' using errcode='22023'; end if;
 if p_topics is null or cardinality(p_topics) not between 1 and 9 or array_ndims(p_topics) is distinct from 1 or (select count(distinct x) from unnest(p_topics) x)<>cardinality(p_topics) or exists(select 1 from unnest(p_topics) x where x is null or not exists(select 1 from hag_private.hag_topics t where t.code=x and t.purpose='subscription' and t.active and t.code in ('hag-announcements','enforcers-updates','enforcers-tryouts','gus-macker-local','gus-macker-registration','camps-clinics','tournaments-events','sponsorship-updates','volunteer-updates'))) then raise exception 'Invalid topics' using errcode='22023'; end if;
 wording:=case p_channel when 'email' then 'I agree to receive marketing email from Heartland Athletics Group for the email topics I select. I can unsubscribe at any time. Consent is optional.' else 'I agree to receive recurring automated marketing text messages from Heartland Athletics Group at the number I provide, for the SMS topics I select. Message frequency varies. Message and data rates may apply. Reply STOP to opt out or HELP for help. Consent is not a condition of purchase.' end;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||p_channel||':'||p_destination,0));
 select m.id into method_id from hag_private.hag_contact_methods m where m.channel=p_channel and m.destination=p_destination;
 if method_id is null then
  insert into hag_private.hag_contacts(display_name,adult_confirmed) values(btrim(p_name),true) returning id into contact_id;
  insert into hag_private.hag_contact_methods(contact_id,channel,destination) values(contact_id,p_channel,p_destination) returning id into method_id;
 end if;
 -- Existing identities are never edited. Active suppression blocks all new topic requests.
 if exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=method_id and x.active) then return; end if;
 foreach topic in array p_topics loop
  sub_id:=null;
  insert into hag_private.hag_subscriptions(contact_method_id,channel,topic_code,status) values(method_id,p_channel,topic,'pending') on conflict(contact_method_id,topic_code) do nothing returning id into sub_id;
  -- No changes to existing pending/active/withdrawn rows. Fresh re-consent requires verified flow.
  if sub_id is not null then
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(sub_id,'requested',version,wording,'website',p_channel);
  end if;
 end loop;
end $function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_request(p_name text, p_adult boolean, p_channel text, p_destination text, p_topics text[], p_consent boolean, p_version text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m uuid; ids uuid[];
begin
 if p_channel is distinct from 'sms' or not hag_private.subscription_destination_valid(p_channel,p_destination) then return null; end if;
 if p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'draft-3c3-v1' or p_name is null or char_length(btrim(p_name)) not between 1 and 120 or p_name ~ '[[:cntrl:]]' or not hag_private.subscription_topics_valid(p_topics) or cardinality(p_topics)=0 then return null; end if;
 perform hag_private.stage_subscription_request(p_name,p_adult,p_channel,p_destination,p_topics,p_consent,p_version);
 select id into m from hag_private.hag_contact_methods where channel=p_channel and destination=p_destination;
 if m is null or exists(select 1 from hag_private.hag_suppressions where contact_method_id=m and active) then return null; end if;
 select array_agg(id order by id) into ids from hag_private.hag_subscriptions where contact_method_id=m and status='pending' and topic_code=any(p_topics) and exists(select 1 from hag_private.hag_consent_events e where e.subscription_id=hag_subscriptions.id and e.event_kind='requested' and e.consent_version='draft-3c3-v1' and e.consent_text=hag_private.subscription_wording(p_channel));
 if ids is null then return null; end if;
 return hag_private.subscription_new_token(m,'confirm',ids);
end $function$
;

CREATE OR REPLACE FUNCTION hag_private.subscription_redeem(p_raw text, p_purpose text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cap hag_private.subscription_capabilities; c text; row_s record; ev uuid; result jsonb; suppressed boolean; confirmed_count integer:=0;
begin
 if p_purpose is null or p_purpose not in ('confirm','manage','unsubscribe') then return null; end if;
 -- Unsubscribe must not be blocked by a shared global counter. Future gateway still bounds requests.
 if p_purpose<>'unsubscribe' and not hag_private.subscription_allow('redeem-global','all',1,120) then return null; end if;
 cap:=hag_private.subscription_take(p_raw,p_purpose);
 if cap.method_id is null then return null; end if;
 select channel into c from hag_private.hag_contact_methods where id=cap.method_id;
 select exists(select 1 from hag_private.hag_suppressions where contact_method_id=cap.method_id and active) into suppressed;
 if p_purpose='unsubscribe' then
  for row_s in select id from hag_private.hag_subscriptions where contact_method_id=cap.method_id and status in ('pending','active') loop
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(row_s.id,'withdrawn','draft-3c3-v1','Verified link: unsubscribe from all marketing on this channel.','unsubscribe',c);
   update hag_private.hag_subscriptions set status='withdrawn' where id=row_s.id;
  end loop;
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(cap.method_id,'unsubscribe',true) on conflict(contact_method_id,reason) do update set active=true;
  update hag_private.subscription_capabilities set used_at=clock_timestamp() where method_id=cap.method_id and used_at is null and purpose<>'unsubscribe';
  return jsonb_build_object('ok',true);
 end if;
 if p_purpose='confirm' then
  if c is distinct from 'sms' or suppressed then return null; end if;
  for row_s in select s.id,s.topic_code from hag_private.hag_subscriptions s join hag_private.hag_topics t on t.code=s.topic_code and t.purpose=s.topic_purpose where s.contact_method_id=cap.method_id and s.id=any(cap.snapshot) and s.status='pending' and t.active and exists(select 1 from hag_private.hag_consent_events e where e.subscription_id=s.id and e.event_kind='requested' and e.consent_version='draft-3c3-v1' and e.consent_text=hag_private.subscription_wording(c)) loop
   insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel) values(row_s.id,'confirmed','draft-3c3-v1',hag_private.subscription_wording(c),'sms_confirmation',c) returning id into ev;
   update hag_private.hag_subscriptions set status='active',confirmation_event_id=ev where id=row_s.id;
   confirmed_count:=confirmed_count+1;
  end loop;
  if confirmed_count=0 then return null; end if;
  update hag_private.hag_contact_methods set verified_at=coalesce(verified_at,clock_timestamp()) where id=cap.method_id;
  return jsonb_build_object('ok',true);
 end if;
 -- Manage proves control of one method only; give a fresh one-use edit capability.
 update hag_private.hag_contact_methods set verified_at=coalesce(verified_at,clock_timestamp()) where id=cap.method_id;
 select coalesce(jsonb_agg(jsonb_build_object('topic',topic_code,'status',status) order by topic_code),'[]'::jsonb) into result from hag_private.hag_subscriptions where contact_method_id=cap.method_id;
 return jsonb_build_object('channel',c,'suppressed',suppressed,'preferences',result,'edit_token',hag_private.subscription_new_token(cap.method_id,'edit'));
end $function$
;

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
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sport_sms_signup(p_id uuid, p_name text, p_adult boolean, p_destination text, p_sports text[], p_updates text[], p_consent boolean, p_version text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare legacy text[]; m uuid; raw text; claim uuid;
begin
 if p_id is null or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or not hag_private.sport_selection_valid(p_sports,p_updates) or not hag_private.subscription_destination_valid('sms',p_destination) then return null;end if;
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
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sport_sms_confirm(p_raw text)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare p hag_private.sport_preferences; d text; rev bigint; outcome jsonb;
begin
 if p_raw is null or p_raw !~ '^[a-f0-9]{64}$' then return false;end if;
 select x.method_id,x.revision,m.destination into p.method_id,rev,d from hag_private.sport_sms_confirmation x join hag_private.hag_contact_methods m on m.id=x.method_id where x.token_hash=extensions.digest(p_raw,'sha256');
 if p.method_id is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 select * into p from hag_private.sport_preferences where method_id=p.method_id for update;
 if p.channel<>'sms' or p.revision<>rev or p.status<>'pending' or exists(select 1 from hag_private.hag_suppressions where contact_method_id=p.method_id and active) then return false;end if;
 outcome:=hag_private.subscription_redeem(p_raw,'confirm');
 if outcome->>'ok' is distinct from 'true' then return false;end if;
 update hag_private.sport_preferences set status='active',revision=revision+1,updated_at=clock_timestamp() where method_id=p.method_id returning * into p;
 insert into hag_private.sport_consent_events(method_id,revision,channel,sports,update_types,event_kind,version,wording) values(p.method_id,p.revision,p.channel,p.sports,p.update_types,'confirmed','hag-sports-v1',hag_private.sport_wording('sms'));
 delete from hag_private.sport_sms_confirmation where token_hash=extensions.digest(p_raw,'sha256');
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_stage_join(p_id uuid, p_name text, p_adult boolean, p_dest text, p_sports text[], p_updates text[], p_consent boolean, p_version text, p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k bytea; b text;
begin
 if p_id is null or p_adult is distinct from true or p_consent is distinct from true or p_version is distinct from 'hag-sports-v1' or p_dest is null or p_dest !~ '^[+]1[2-9][0-9]{9}$' or p_name is null or char_length(btrim(p_name)) not between 1 and 120 or p_name ~ '[[:cntrl:]]' or p_hash is null or p_hash !~ '^[a-f0-9]{64}$' or not hag_private.sport_selection_valid(p_sports,p_updates) then return false;end if;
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
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_intake_stage(p_id uuid, p_name text, p_adult boolean, p_dest text, p_sports text[], p_updates text[], p_consent boolean, p_version text, p_hash text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare enabled_now boolean;
begin
 select enabled into enabled_now from hag_private.sms_enrollment_gate where singleton for share;
 if enabled_now is distinct from true then return false;end if;
 return hag_private.sms_stage_join(p_id,p_name,p_adult,p_dest,p_sports,p_updates,p_consent,p_version,p_hash);
end$function$
;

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
 where z.method_id=p_method and c.channel='sms' and z.verified_by is not null
 and z.verified_at<=p_at and z.verified_at>p_at-interval '30 days' and j.review_expires_at>p_at),false)
$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_reserve_ack_segments(p_ticket uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare lim hag_private.sms_budget_limits; d date; mon date;
begin
 -- One lock serializes quota use across every destination. No refunds after start,
 -- even when the provider response is ambiguous. No automatic retries.
 if not exists(select 1 from hag_private.sms_confirmation_outbox where ticket=p_ticket and state='reserved' and started_at is not null) then return false;end if;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null then return false;end if;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 if exists(select 1 from hag_private.sms_budget_reservations where ticket=p_ticket) then return false;end if;
 if coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+2>lim.daily_segments or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+2>lim.monthly_segments then return false;end if;
 insert into hag_private.sms_budget_reservations(ticket,local_day,local_month,segments) values(p_ticket,d,mon,2);
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_ack_start(p_ticket uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m uuid; d text;
begin
 select q.method_id,c.destination into m,d from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if m is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 if not exists(select 1 from hag_private.sms_release_gate where singleton and enabled) or exists(select 1 from hag_private.sms_provider_blocks where destination=d) or exists(select 1 from hag_private.hag_suppressions where contact_method_id=m and active) or not exists(select 1 from hag_private.sport_preferences where method_id=m and status='active') then return false;end if;
 update hag_private.sms_confirmation_outbox set started_at=clock_timestamp()
 where ticket=p_ticket and state='reserved' and started_at is null and expires_at>clock_timestamp() and reserved_at>clock_timestamp()-interval '30 seconds';
 if not found then return false;end if;
 if not hag_private.sms_reserve_ack_segments(p_ticket) then
  update hag_private.sms_confirmation_outbox set state='held',finished_at=clock_timestamp() where ticket=p_ticket;
  return false;
 end if;
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_quiet_start(p_ticket uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m uuid; d text;
begin
 select q.method_id,c.destination into m,d from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if m is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 if not hag_private.sms_quiet_allowed(m,clock_timestamp()) then return false;end if;
 -- Existing atomic consent, expiry and budget fence remains authoritative.
 return hag_private.sms_ack_start(p_ticket);
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_ack_finish(p_ticket uuid, p_outcome text, p_sid text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m uuid; d text;
begin
 if p_outcome is null or p_outcome not in ('accepted','held','cancelled','provider-blocked') or (p_outcome='accepted' and (p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$')) or (p_outcome<>'accepted' and p_sid is not null) then return false;end if;
 select q.method_id,c.destination into m,d from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if m is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 update hag_private.sms_confirmation_outbox set state=case when p_outcome='provider-blocked' then 'held' else p_outcome end,provider_sid=p_sid,finished_at=clock_timestamp() where ticket=p_ticket and state='reserved' and (p_outcome in ('held','cancelled') or started_at is not null);
 if not found then return false;end if;
 if p_outcome='provider-blocked' then
  insert into hag_private.sms_provider_blocks(destination) values(d) on conflict(destination) do update set blocked_at=clock_timestamp(),provider_unblocked_at=null;
  insert into hag_private.hag_consent_events(subscription_id,event_kind,consent_version,consent_text,source,channel)
  select id,'withdrawn','hag-sports-v1','Provider reported blocked SMS destination.','provider_stop','sms' from hag_private.hag_subscriptions where contact_method_id=m and status in ('pending','active');
  update hag_private.hag_subscriptions set status='withdrawn' where contact_method_id=m and status in ('pending','active');
  insert into hag_private.hag_suppressions(contact_method_id,reason,active) values(m,'stop',true) on conflict(contact_method_id,reason) do update set active=true;
 end if;
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_finish_reconcile(p_ticket uuid, p_outcome text, p_sid text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d text; r record; m uuid;
begin
 select c.destination,c.id into d,m from hag_private.sms_confirmation_outbox q join hag_private.hag_contact_methods c on c.id=q.method_id where q.ticket=p_ticket;
 if d is null then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||d,0));
 if p_outcome='accepted' then
  if p_sid is null or p_sid !~ '^SM[0-9A-Fa-f]{32}$' then return false;end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-provider-sid:'||p_sid,0));
  if exists(select 1 from hag_private.campaign_delivery_queue where channel='sms' and receipt=p_sid) then return false;end if;
 end if;
 if not hag_private.sms_ack_finish(p_ticket,p_outcome,p_sid) then return false;end if;
 if p_outcome='accepted' then
  for r in select * from hag_private.sms_early_receipts where ticket=p_ticket and provider_sid=p_sid order by received_at,status,error_code loop
   if not hag_private.sms_record_delivery(p_sid,d,r.status,nullif(r.error_code,'')) then raise exception 'Receipt reconciliation failed';end if;
  end loop;
  delete from hag_private.sms_early_receipts where ticket=p_ticket and provider_sid=p_sid;
  for r in select * from hag_private.campaign_early_receipts where provider_sid=p_sid and method_id=m order by received_at,status,error_code loop
   if not hag_private.sms_record_delivery(p_sid,d,r.status,nullif(r.error_code,'')) then raise exception 'Cross-lane acknowledgment receipt reconciliation failed';end if;
  end loop;
  delete from hag_private.campaign_early_receipts where provider_sid=p_sid and method_id=m;
 end if;
 -- Unmatched receipts remain private, never attached to a different message.
 return true;
end$function$
;

CREATE OR REPLACE FUNCTION hag_private.sms_worker_claim(p_nonce uuid, p_epoch bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare issued timestamptz; j hag_private.sms_confirmation_outbox; d text;
begin
 if p_nonce is null or p_epoch is null or p_epoch not between 1000000000 and 9999999999 then return null;end if;
 issued:=to_timestamp(p_epoch);
 if issued>clock_timestamp()+interval '5 seconds' or issued<clock_timestamp()-interval '60 seconds' then return null;end if;
 if not exists(select 1 from hag_private.sms_release_gate where singleton and enabled) then return null;end if;
 insert into hag_private.sms_worker_nonces(nonce,issued_at) values(p_nonce,issued) on conflict do nothing;
 if not found then return null;end if;
 if not hag_private.subscription_allow('sms-ack-minute','all',1,1) then return null;end if;
 select q.* into j from hag_private.sms_confirmation_outbox q
 join hag_private.hag_contact_methods m on m.id=q.method_id
 join hag_private.sport_preferences p on p.method_id=m.id
 where q.state='queued' and q.expires_at>clock_timestamp() and m.channel='sms' and m.verified_at is not null and p.status='active'
 and hag_private.sms_quiet_allowed(m.id,clock_timestamp())
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination)
 order by q.created_at limit 1 for update of q skip locked;
 if j.method_id is null then return null;end if;
 select destination into d from hag_private.hag_contact_methods where id=j.method_id;
 update hag_private.sms_confirmation_outbox set state='reserved',ticket=gen_random_uuid(),reserved_at=clock_timestamp() where method_id=j.method_id returning * into j;
 return jsonb_build_object('ticket',j.ticket,'destination',d);
end$function$
;
revoke execute on all functions in schema hag_private from public;
grant execute on function hag_private.sms_intake_stage(uuid,text,boolean,text,text[],text[],boolean,text,text) to hag_sms_intake;
grant execute on function hag_private.sms_worker_claim(uuid,bigint),hag_private.sms_quiet_start(uuid),hag_private.sms_finish_reconcile(uuid,text,text) to hag_sms_dispatch;
