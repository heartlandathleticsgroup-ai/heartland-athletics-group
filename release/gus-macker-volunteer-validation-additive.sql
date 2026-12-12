begin;
set local lock_timeout='3s';
set local statement_timeout='30s';
-- Exact predecessor, no table recreation or credential changes.
do $guard$
begin
 lock table hag_private.gm_volunteer_campaigns in share row exclusive mode;
 lock table hag_private.gm_volunteer_ingress_identity in share row exclusive mode;
 if exists(select 1 from hag_private.gm_volunteer_campaigns where enabled) or exists(select 1 from hag_private.gm_volunteer_ingress_identity where enabled) then raise exception 'Volunteer release must remain closed' using errcode='55000'; end if;
 if not exists(select 1 from pg_proc where oid='hag_private.gm_volunteer_machine(text,uuid,jsonb)'::regprocedure and prosrc='
declare c hag_private.gm_volunteer_campaigns%rowtype;event_end date;u uuid:=auth.uid();sid text:=auth.jwt()->>''session_id'';rid uuid;email_value text;at_time timestamptz;
begin
 if u is null or sid is null or sid !~ ''^[0-9a-fA-F-]{36}$'' or not exists(select 1 from hag_private.gm_volunteer_ingress_identity where user_id=u and enabled)
 or not exists(select 1 from auth.users x join auth.sessions s on s.user_id=x.id where x.id=u and x.email_confirmed_at is not null and not coalesce(x.is_anonymous,false) and (x.banned_until is null or x.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now()))
 or exists(select 1 from hag_private.hag_staff where user_id=u) then raise exception ''Access denied'' using errcode=''42501'';end if;
 if p_action is null or p_action not in (''status'',''admit'') or p_event is null or p_data is null or jsonb_typeof(p_data)<>''object'' or octet_length(p_data::text)>5000 then raise exception ''Invalid request'' using errcode=''22023'';end if;
 select * into c from hag_private.gm_volunteer_campaigns where event_id=p_event for update;
 select ends_on into event_end from hag_private.gm_events where id=p_event;
 at_time:=clock_timestamp();
 if not hag_private.gm_volunteer_is_open(c.enabled,c.opens_at,c.closes_at,event_end,at_time) then return jsonb_build_object(''ok'',true,''open'',false);end if;
 if p_action=''status'' then
  if p_data<>''{}''::jsonb then raise exception ''Invalid request'' using errcode=''22023'';end if;
  return jsonb_build_object(''ok'',true,''open'',true,''closesAt'',least(c.closes_at,((event_end+1)::timestamp at time zone ''America/Chicago'')),''agreementVersion'',c.agreement_version);
 end if;
 if p_data->''agree'' is distinct from ''true''::jsonb or p_data->>''agreement_version'' is distinct from c.agreement_version or p_data->>''registrant'' not in (''adult'',''guardian'',''group-lead'') then raise exception ''Adult agreement required'' using errcode=''22023'';end if;
 rid:=(p_data->>''id'')::uuid;email_value:=lower(btrim(p_data->>''email''));
 if rid is null or email_value is null or email_value !~ ''^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'' or (p_data->>''phone'') !~ ''^[+0-9() .-]{7,30}$'' then raise exception ''Invalid contact'' using errcode=''22023'';end if;
 -- Idempotent per request and contact; do not reveal whether an email is already registered.
 if exists(select 1 from hag_private.gm_volunteers where id=rid or (event_id=p_event and lower(email)=email_value)) then return jsonb_build_object(''ok'',true,''open'',true,''accepted'',true);end if;
 if (select count(*) from hag_private.gm_volunteers where event_id=p_event)>=1000 or (select count(*) from hag_private.gm_volunteers where event_id=p_event and created_at>at_time-interval ''1 minute'')>=15 then return jsonb_build_object(''ok'',false,''open'',true);end if;
 insert into hag_private.gm_volunteers(id,event_id,name,email,phone,organization,registrant,group_size,role_preference,availability,shift_preference,comments,agreement_version)
 values(rid,p_event,btrim(p_data->>''name''),email_value,btrim(p_data->>''phone''),coalesce(p_data->>''organization'',''''),p_data->>''registrant'',(p_data->>''group_size'')::integer,p_data->>''role_preference'',p_data->>''availability'',p_data->>''shift_preference'',coalesce(p_data->>''comments'',''''),c.agreement_version);
 return jsonb_build_object(''ok'',true,''open'',true,''accepted'',true);
end' and prosecdef and pg_get_userbyid(proowner)=current_user and not has_function_privilege('anon',oid,'EXECUTE') and not has_function_privilege('service_role',oid,'EXECUTE') and has_function_privilege('authenticated',oid,'EXECUTE')) then raise exception 'Unexpected predecessor; refuse migration' using errcode='55000';end if;
end$guard$;
create or replace function hag_private.gm_volunteer_machine(p_action text,p_event uuid,p_data jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare c hag_private.gm_volunteer_campaigns%rowtype;event_end date;u uuid:=auth.uid();sid text:=auth.jwt()->>'session_id';rid uuid;email_value text;at_time timestamptz;
begin
 if u is null or sid is null or sid !~ '^[0-9a-fA-F-]{36}$' or not exists(select 1 from hag_private.gm_volunteer_ingress_identity where user_id=u and enabled)
 or not exists(select 1 from auth.users x join auth.sessions s on s.user_id=x.id where x.id=u and x.email_confirmed_at is not null and not coalesce(x.is_anonymous,false) and (x.banned_until is null or x.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now()))
 or exists(select 1 from hag_private.hag_staff where user_id=u) then raise exception 'Access denied' using errcode='42501';end if;
 if p_action is null or p_action not in ('status','admit') or p_event is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid request' using errcode='22023';end if;
 select * into c from hag_private.gm_volunteer_campaigns where event_id=p_event for update;
 select ends_on into event_end from hag_private.gm_events where id=p_event;
 at_time:=clock_timestamp();
 if not hag_private.gm_volunteer_is_open(c.enabled,c.opens_at,c.closes_at,event_end,at_time) then return jsonb_build_object('ok',true,'open',false);end if;
 if p_action='status' then
  if p_data<>'{}'::jsonb then raise exception 'Invalid request' using errcode='22023';end if;
  return jsonb_build_object('ok',true,'open',true,'closesAt',least(c.closes_at,((event_end+1)::timestamp at time zone 'America/Chicago')),'agreementVersion',c.agreement_version);
 end if;
 if p_data->'agree' is distinct from 'true'::jsonb or p_data->>'agreement_version' is distinct from c.agreement_version or p_data->>'registrant' not in ('adult','guardian','group-lead') then raise exception 'Adult agreement required' using errcode='22023';end if;
 rid:=(p_data->>'id')::uuid;email_value:=lower(btrim(p_data->>'email'));
 if (p_data->>'registrant'='adult' and p_data->>'group_size' is distinct from '1')
 or length(regexp_replace(coalesce(p_data->>'phone',''),'[^0-9]','','g'))<7
 or rid is null or email_value is null or email_value !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or (p_data->>'phone') !~ '^[+0-9() .-]{7,30}$' then raise exception 'Invalid contact' using errcode='22023';end if;
 -- Idempotent per request and contact; do not reveal whether an email is already registered.
 if exists(select 1 from hag_private.gm_volunteers where id=rid or (event_id=p_event and lower(email)=email_value)) then return jsonb_build_object('ok',true,'open',true,'accepted',true);end if;
 if (select count(*) from hag_private.gm_volunteers where event_id=p_event)>=1000 or (select count(*) from hag_private.gm_volunteers where event_id=p_event and created_at>at_time-interval '1 minute')>=15 then return jsonb_build_object('ok',false,'open',true);end if;
 insert into hag_private.gm_volunteers(id,event_id,name,email,phone,organization,registrant,group_size,role_preference,availability,shift_preference,comments,agreement_version)
 values(rid,p_event,btrim(p_data->>'name'),email_value,btrim(p_data->>'phone'),coalesce(p_data->>'organization',''),p_data->>'registrant',(p_data->>'group_size')::integer,p_data->>'role_preference',p_data->>'availability',p_data->>'shift_preference',coalesce(p_data->>'comments',''),c.agreement_version);
 return jsonb_build_object('ok',true,'open',true,'accepted',true);
end$$;
commit;
