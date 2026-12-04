-- REVIEW CANDIDATE. Read-only profiles. No consent mutation, delivery or new table grants.
begin;
create function hag_private.admin_subscriber_profiles(p_view text,p_query text,p_channel text,p_status text,p_offset integer,p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare proof jsonb; q text; result jsonb; totals jsonb;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Access denied' using errcode='42501'; end if;
 perform hag_private.workspace_assert_admission();
 if p_view is null or p_view not in ('contacts','subscribers','preferences','consent','history') or p_query is null or length(p_query)>150 or p_query ~ '[[:cntrl:]]' or p_offset is null or p_offset<0 or p_offset>100000 or p_offset%50<>0 or (p_channel is not null and p_channel not in ('email','sms')) or (p_status is not null and p_status not in ('active','pending','withdrawn','suppressed','unsubscribed','unverified')) then raise exception 'Invalid filter' using errcode='22023'; end if;
 q:=lower(btrim(p_query));
 if p_view='history' then
  if p_id is null or q<>'' or p_status is not null or p_channel is not null then raise exception 'Invalid history request' using errcode='22023';end if;
  -- Raw immutable ledger records: both sources, never merged or deleted.
  select coalesce(jsonb_agg(to_jsonb(v) order by v.recorded_at desc,v.kind,v.id),'[]'::jsonb) into result from (
   select e.id,'legacy-topic'::text kind,m.id method_id,m.destination,e.channel,e.event_kind,e.consent_version version,e.consent_text wording,array[s.topic_code] selections,e.source,e.occurred_at recorded_at
   from hag_private.hag_consent_events e join hag_private.hag_subscriptions s on s.id=e.subscription_id join hag_private.hag_contact_methods m on m.id=s.contact_method_id where m.contact_id=p_id
   union all
   select e.id,'sport',m.id,m.destination,e.channel,e.event_kind,e.version,e.wording,e.sports||e.update_types,'sport-ledger',e.occurred_at
   from hag_private.sport_consent_events e join hag_private.hag_contact_methods m on m.id=e.method_id where m.contact_id=p_id
   order by recorded_at desc,kind,id limit 51 offset p_offset
  ) v;
  return jsonb_build_object('version',1,'view',p_view,'rows',result);
 end if;
 if p_id is not null then raise exception 'Unexpected identity' using errcode='22023';end if;
 -- Status is a display summary, never a delivery authorization.
 with methods as (
  select m.id,m.contact_id,m.channel,m.destination,m.verified_at,p.sports,p.update_types,p.status preference_status,
   (select coalesce(jsonb_agg(jsonb_build_object('topic',s.topic_code,'status',s.status) order by s.topic_code,s.id),'[]'::jsonb) from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.channel=m.channel) legacy_topics,
   exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.channel=m.channel) has_subscription,
   exists(select 1 from hag_private.hag_consent_events e join hag_private.hag_subscriptions s on s.id=e.subscription_id where s.contact_method_id=m.id) or exists(select 1 from hag_private.sport_consent_events e where e.method_id=m.id) has_history,
   case when exists(select 1 from hag_private.hag_suppressions x where x.contact_method_id=m.id and x.active) or (m.channel='sms' and exists(select 1 from hag_private.sms_provider_blocks b where b.destination=m.destination)) then 'suppressed'
    when p.status='active' and m.channel='sms' and m.verified_at is null then 'unverified'
    when p.status='active' and cardinality(p.update_types)>0 and exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.channel=m.channel and s.status='active') then 'active'
    when p.status='withdrawn' then 'withdrawn'
    when p.status='pending' then 'pending'
    when p.status='active' then 'unverified'
    when exists(select 1 from hag_private.hag_subscriptions s where s.contact_method_id=m.id and s.channel=m.channel) then 'unverified'
    else 'unsubscribed' end status
  from hag_private.hag_contact_methods m left join hag_private.sport_preferences p on p.method_id=m.id and p.channel=m.channel
 ), matching as (
  select c.id,c.display_name,c.created_at,c.adult_confirmed from hag_private.hag_contacts c
  where (p_view='contacts' or exists(select 1 from methods m where m.contact_id=c.id and (case when p_view='consent' then m.has_history else m.has_subscription or m.preference_status is not null end)))
  and (q='' or strpos(lower(coalesce(c.display_name,'')),q)>0 or exists(select 1 from methods m where m.contact_id=c.id and (strpos(lower(m.destination),q)>0 or strpos(lower(coalesce(array_to_string(m.sports||m.update_types,' '),'')),q)>0 or strpos(lower(m.legacy_topics::text),q)>0)))
  and ((p_channel is null and p_status is null) or exists(select 1 from methods m where m.contact_id=c.id and (p_channel is null or m.channel=p_channel) and (p_status is null or m.status=p_status)))
 ), page as (select * from matching order by created_at desc,id limit 51 offset p_offset)
 select (select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'display_name',c.display_name,'created_at',c.created_at,'adult_confirmed',c.adult_confirmed,'methods',(select coalesce(jsonb_agg(to_jsonb(m)-'contact_id'-'has_history'-'has_subscription' order by m.channel,m.id),'[]'::jsonb) from methods m where m.contact_id=c.id)) order by c.created_at desc,c.id),'[]'::jsonb) from page c),
 jsonb_build_object('matchingContacts',(select count(*) from matching),'contacts',(select count(*) from hag_private.hag_contacts),'activeEmailMethods',(select count(*) from methods where channel='email' and status='active'),'activeSmsMethods',(select count(*) from methods where channel='sms' and status='active'),'activeSubscriberContacts',(select count(distinct contact_id) from methods where status='active'))
 into result,totals;
 return jsonb_build_object('version',1,'view',p_view,'rows',result,'counts',totals);
end $$;
revoke all on function hag_private.admin_subscriber_profiles(text,text,text,text,integer,uuid) from public,anon,authenticated;
grant execute on function hag_private.admin_subscriber_profiles(text,text,text,text,integer,uuid) to authenticated;
create function public.hag_admin_subscriber_profiles(p_view text,p_query text default '',p_channel text default null,p_status text default null,p_offset integer default 0,p_id uuid default null)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.admin_subscriber_profiles(p_view,p_query,p_channel,p_status,p_offset,p_id)$$;
revoke all on function public.hag_admin_subscriber_profiles(text,text,text,text,integer,uuid) from public,anon,authenticated;
grant execute on function public.hag_admin_subscriber_profiles(text,text,text,text,integer,uuid) to authenticated;
commit;
