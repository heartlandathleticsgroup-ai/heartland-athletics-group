begin;
-- Internal inquiry workflow only. No message dispatch, contact edit, consent or provider mutation.
create table hag_private.admin_inquiry_status_audit(
 id bigint generated always as identity primary key,
 inquiry_id uuid not null references hag_private.hag_inquiries(id),
 actor uuid not null,old_status text not null,new_status text not null,
 recorded_at timestamptz not null default clock_timestamp()
);
alter table hag_private.admin_inquiry_status_audit enable row level security;
revoke all on hag_private.admin_inquiry_status_audit from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
create function hag_private.admin_record_operations(p_action text,p_query text default '',p_channel text default null,p_offset integer default 0,p_id uuid default null,p_expected text default null,p_status text default null,p_confirm boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
declare proof jsonb; actor uuid; needle text; rows jsonb; prior text;
begin
 if auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=(proof->>'actor')::uuid;
 if p_action is null or p_action not in ('contacts','subscribers','inquiries','report','inquiry-status') or p_query is null or length(p_query)>150 or p_offset is null or p_offset<0 or p_offset>100000 or p_offset%50<>0 or (p_channel is not null and p_channel not in ('email','sms')) then raise exception 'Invalid request' using errcode='22023';end if;
 needle:=lower(btrim(p_query));
 if p_action in ('contacts','subscribers','inquiries') and length(needle) not between 2 and 150 then raise exception 'Search requires at least two characters' using errcode='22023';end if;
 if p_action<>'inquiry-status' and (p_id is not null or p_expected is not null or p_status is not null or p_confirm is distinct from false) then raise exception 'Unexpected mutation arguments' using errcode='22023';end if;
 if p_action in ('inquiries','report','inquiry-status') and p_channel is not null then raise exception 'Invalid channel' using errcode='22023';end if;
 if p_action='contacts' then
  select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc,r.contact_id,r.method_id),'[]'::jsonb) into rows from (
   select c.id as contact_id,m.id as method_id,c.display_name,c.adult_confirmed,c.created_at,m.channel,m.destination,m.verified_at is not null as verified
   from hag_private.hag_contacts c left join hag_private.hag_contact_methods m on m.contact_id=c.id
   where (p_channel is null or m.channel=p_channel) and (strpos(lower(coalesce(c.display_name,'')),needle)>0 or strpos(lower(coalesce(m.destination,'')),needle)>0)
   order by c.created_at desc,c.id,m.id limit 51 offset p_offset) r;
 elsif p_action='subscribers' then
  select coalesce(jsonb_agg(to_jsonb(r) order by r.updated_at desc,r.method_id),'[]'::jsonb) into rows from (
   select p.method_id,c.display_name,m.destination,p.channel,p.status,p.sports,p.update_types,p.revision,p.updated_at,m.verified_at is not null as verified,
   exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=m.id and s.active) as suppressed
   from hag_private.sport_preferences p join hag_private.hag_contact_methods m on m.id=p.method_id join hag_private.hag_contacts c on c.id=m.contact_id
   where (p_channel is null or p.channel=p_channel) and (strpos(lower(coalesce(c.display_name,'')),needle)>0 or strpos(lower(m.destination),needle)>0 or exists(select 1 from unnest(p.sports) a(code) where strpos(lower(a.code),needle)>0) or exists(select 1 from unnest(p.update_types) a(code) where strpos(lower(a.code),needle)>0))
   order by p.updated_at desc,p.method_id limit 51 offset p_offset) r;
 elsif p_action='inquiries' then
  select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc,r.id),'[]'::jsonb) into rows from (
   select id,contact_name,contact_email,contact_phone,topic_code,message,status,source,created_at from hag_private.hag_inquiries
   where strpos(lower(contact_name),needle)>0 or strpos(lower(contact_email),needle)>0 or strpos(lower(coalesce(contact_phone,'')),needle)>0 or strpos(lower(topic_code),needle)>0 or strpos(lower(status),needle)>0
   order by created_at desc,id limit 51 offset p_offset) r;
 elsif p_action='inquiry-status' then
  if p_query<>'' or p_offset<>0 or p_id is null or p_confirm is distinct from true or p_expected is null or p_status is null or p_expected not in ('new','reviewing','contacted','resolved','archived') or p_status not in ('new','reviewing','contacted','resolved','archived') or p_status=p_expected then raise exception 'Invalid confirmed transition' using errcode='22023';end if;
  select status into prior from hag_private.hag_inquiries where id=p_id for update;
  if prior is distinct from p_expected then return jsonb_build_object('ok',false,'reason','status-changed');end if;
  update hag_private.hag_inquiries set status=p_status where id=p_id and status=p_expected;
  if not found then return jsonb_build_object('ok',false,'reason','status-changed');end if;
  insert into hag_private.admin_inquiry_status_audit(inquiry_id,actor,old_status,new_status) values(p_id,actor,prior,p_status);
  return jsonb_build_object('ok',true,'version',1,'action',p_action,'status',p_status);
 else
  if p_query<>'' or p_offset<>0 then raise exception 'Invalid report arguments' using errcode='22023';end if;
  return jsonb_build_object('ok',true,'version',1,'action','report',
   'contacts',(select count(*) from hag_private.hag_contacts),
   'inquiries',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from hag_private.hag_inquiries group by status) x),
   'preferences',(select coalesce(jsonb_agg(to_jsonb(x) order by channel,status),'[]'::jsonb) from (select channel,status,count(*) as count from hag_private.sport_preferences group by channel,status) x),
   'suppressedMethods',(select count(distinct contact_method_id) from hag_private.hag_suppressions where active),
   'sports',(select coalesce(jsonb_agg(to_jsonb(x) order by label,code),'[]'::jsonb) from (select c.code,c.label,c.active,(select count(*) from hag_private.sport_preferences p where p.channel='email' and p.status='active' and c.code=any(p.sports)) as explicit_email,(select count(*) from hag_private.sport_preferences p where p.channel='sms' and p.status='active' and c.code=any(p.sports)) as explicit_sms from hag_private.sport_catalog c) x),
   'updates',(select coalesce(jsonb_agg(to_jsonb(x) order by label,code),'[]'::jsonb) from (select code,label,scope from hag_private.sport_update_types) x));
 end if;
 return jsonb_build_object('ok',true,'version',1,'action',p_action,'rows',rows);
end $$;
revoke all on function hag_private.admin_record_operations(text,text,text,integer,uuid,text,text,boolean) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
grant execute on function hag_private.admin_record_operations(text,text,text,integer,uuid,text,text,boolean) to authenticated;
create function public.hag_admin_record_operations(p_action text,p_query text default '',p_channel text default null,p_offset integer default 0,p_id uuid default null,p_expected text default null,p_status text default null,p_confirm boolean default false) returns jsonb
language sql security invoker set search_path='' as $$ select hag_private.admin_record_operations(p_action,p_query,p_channel,p_offset,p_id,p_expected,p_status,p_confirm) $$;
revoke all on function public.hag_admin_record_operations(text,text,text,integer,uuid,text,text,boolean) from public,anon,authenticated,service_role,hag_gmail_dispatch,hag_subscription_runtime,hag_campaign_email,hag_campaign_broker,hag_campaign_sms,hag_campaign_receipts;
grant execute on function public.hag_admin_record_operations(text,text,text,integer,uuid,text,text,boolean) to authenticated;
commit;
