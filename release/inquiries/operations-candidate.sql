-- Isolated candidate only. No existing provider role or RPC changed.
begin;
create table hag_private.native_inquiry_challenges(digest text primary key check(digest ~ '^[a-f0-9]{64}$'),created_at timestamptz not null default clock_timestamp());
create table hag_private.native_inquiry_dispatch_gate(singleton boolean primary key check(singleton),enabled boolean not null default false);
insert into hag_private.native_inquiry_dispatch_gate values(true,false);
alter table hag_private.native_inquiry_notification add column ticket uuid unique,add column generation bigint,add column claimed_at timestamptz,add column broker_at timestamptz,add column authorized_at timestamptz,add column provider_id text,add column accepted_at timestamptz;
alter table hag_private.native_inquiry_challenges enable row level security;
alter table hag_private.native_inquiry_challenges force row level security;
alter table hag_private.native_inquiry_dispatch_gate enable row level security;
alter table hag_private.native_inquiry_dispatch_gate force row level security;
revoke all on hag_private.native_inquiry_challenges,hag_private.native_inquiry_dispatch_gate from public,anon,authenticated,service_role;
create function hag_private.native_inquiry_admit(p_request uuid,p_name text,p_email text,p_phone text,p_interest text,p_message text,p_digest text) returns boolean
language plpgsql security invoker set search_path='' set lock_timeout='2s' as $$
begin
 if p_digest is null or p_digest !~ '^[a-f0-9]{64}$' then return false;end if;
 perform 1 from hag_private.native_inquiry_gate where singleton and enabled for update;if not found or not hag_private.native_inquiry_scope_allows(p_request,p_email) then return false;end if;
 delete from hag_private.native_inquiry_challenges where digest in (select digest from hag_private.native_inquiry_challenges where created_at<clock_timestamp()-interval '10 minutes' order by created_at limit 100);
 if (select count(*) from hag_private.native_inquiry_challenges)>=500 then return false;end if;
 insert into hag_private.native_inquiry_challenges(digest) values(p_digest) on conflict do nothing;
 if not found then return false;end if;
 if not exists(select 1 from hag_private.hag_inquiries where request_id=p_request)
 and (select count(*) from hag_private.hag_inquiries i join hag_private.native_inquiry_notification n on n.inquiry_id=i.id where i.contact_email=p_email and n.created_at>clock_timestamp()-interval '10 minutes')>=3 then return false;end if;
 -- Keep challenge and record atomic. Gate and exact duplicate rules are reused.
 return hag_private.native_inquiry_stage(p_request,p_name,p_email,p_phone,p_interest,p_message);
end$$;
create function hag_private.native_inquiry_claim() returns jsonb
language plpgsql security invoker set search_path='' set lock_timeout='2s' as $$
declare c hag_private.gmail_connection; lim hag_private.subscription_email_limits; q hag_private.native_inquiry_notification; d date; mo date; t uuid:=gen_random_uuid();
begin
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;if not found then return null;end if;
 select * into c from hag_private.gmail_connection where singleton for update;
 if c.enabled is distinct from true or c.credential is null or not exists(select 1 from hag_private.gmail_sender_review where generation=c.generation and sender='no-reply@heartlandathleticsgroup.com') then return null;end if;
 select * into lim from hag_private.subscription_email_limits where singleton for update;
 d:=(clock_timestamp() at time zone 'UTC')::date;mo:=date_trunc('month',d::timestamp)::date;
 if lim.singleton is distinct from true or coalesce((select reserved from hag_private.subscription_email_quota where period='day' and bucket=d),0)>=lim.daily or coalesce((select reserved from hag_private.subscription_email_quota where period='month' and bucket=mo),0)>=lim.monthly then return null;end if;
 if (select count(*) from hag_private.native_inquiry_notification where claimed_at>=clock_timestamp()-interval '24 hours')>=10 then return null;end if;
 select n.* into q from hag_private.native_inquiry_notification n join hag_private.hag_inquiries i on i.id=n.inquiry_id where n.state='queued' and n.created_at>clock_timestamp()-interval '24 hours' and hag_private.native_inquiry_scope_allows(i.request_id,i.contact_email) order by n.created_at,n.inquiry_id limit 1 for update of n;
 if q.inquiry_id is null then return null;end if;
 -- Durable hold BEFORE credential access. No automatic retry, even if process dies.
 insert into hag_private.subscription_email_quota(period,bucket,reserved) values('day',d,1),('month',mo,1) on conflict(period,bucket) do update set reserved=hag_private.subscription_email_quota.reserved+1;
 update hag_private.native_inquiry_notification set state='held',ticket=t,generation=c.generation,claimed_at=clock_timestamp() where inquiry_id=q.inquiry_id;
 return jsonb_build_object('ticket',t,'generation',c.generation,'inquiryId',q.inquiry_id);
end$$;
create function hag_private.native_inquiry_broker(p_ticket uuid,p_generation bigint) returns jsonb
language plpgsql security invoker set search_path='' set lock_timeout='2s' as $$
declare c hag_private.gmail_connection;
begin
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;if not found then return null;end if;
 select * into c from hag_private.gmail_connection where singleton for update;
 if c.enabled is distinct from true or c.generation is distinct from p_generation or c.credential is null or not exists(select 1 from hag_private.gmail_sender_review where generation=c.generation and sender='no-reply@heartlandathleticsgroup.com') then return null;end if;
 update hag_private.native_inquiry_notification set broker_at=clock_timestamp() where ticket=p_ticket and generation=p_generation and state='held' and exists(select 1 from hag_private.hag_inquiries i where i.id=native_inquiry_notification.inquiry_id and hag_private.native_inquiry_scope_allows(i.request_id,i.contact_email)) and broker_at is null and claimed_at>clock_timestamp()-interval '30 seconds' and (claimed_at at time zone 'UTC')::date=(clock_timestamp() at time zone 'UTC')::date;
 if not found then return null;end if;
 return jsonb_build_object('ticket',p_ticket,'generation',c.generation,'scope','https://www.googleapis.com/auth/gmail.send','credential',c.credential,'key_version',c.key_version);
end$$;
create function hag_private.native_inquiry_authorize(p_ticket uuid,p_generation bigint) returns boolean
language plpgsql security invoker set search_path='' set lock_timeout='2s' as $$
declare c hag_private.gmail_connection; lim hag_private.subscription_email_limits; d date; mo date;
begin
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;if not found then return false;end if;
 select * into c from hag_private.gmail_connection where singleton for update;
 if c.enabled is distinct from true or c.generation is distinct from p_generation or c.credential is null or not exists(select 1 from hag_private.gmail_sender_review where generation=c.generation and sender='no-reply@heartlandathleticsgroup.com') then return false;end if;
 select * into lim from hag_private.subscription_email_limits where singleton for update;
 d:=(clock_timestamp() at time zone 'UTC')::date;mo:=date_trunc('month',d::timestamp)::date;
 if lim.singleton is distinct from true or not exists(select 1 from hag_private.subscription_email_quota where period='day' and bucket=d and reserved between 1 and lim.daily) or not exists(select 1 from hag_private.subscription_email_quota where period='month' and bucket=mo and reserved between 1 and lim.monthly) then return false;end if;
 update hag_private.native_inquiry_notification set authorized_at=clock_timestamp() where ticket=p_ticket and generation=p_generation and state='held' and exists(select 1 from hag_private.hag_inquiries i where i.id=native_inquiry_notification.inquiry_id and hag_private.native_inquiry_scope_allows(i.request_id,i.contact_email)) and broker_at is not null and authorized_at is null and claimed_at>clock_timestamp()-interval '30 seconds' and (claimed_at at time zone 'UTC')::date=d;
 return found;
end$$;
create function hag_private.native_inquiry_finish(p_ticket uuid,p_provider text) returns boolean
language plpgsql security invoker set search_path='' as $$
begin
 if p_provider is null or p_provider !~ '^[A-Za-z0-9_-]{1,128}$' then return false;end if;
 update hag_private.native_inquiry_notification set state='accepted',provider_id=p_provider,accepted_at=clock_timestamp() where ticket=p_ticket and state='held' and authorized_at is not null;
 return found;
end$$;
-- Existing proof function verifies current live session and recent MFA/passkey.
create function hag_private.native_inquiry_admin_lookup(p_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare proof jsonb; result jsonb;
begin
 proof:=hag_private.gmail_admin_proof();
 if auth.uid() is null or proof is null or (proof->>'actor')::uuid is distinct from auth.uid() then raise exception 'Access denied' using errcode='42501';end if;
 perform hag_private.workspace_assert_admission();
 select jsonb_build_object('id',i.id,'contact_name',i.contact_name,'contact_email',i.contact_email,'contact_phone',i.contact_phone,'message',i.message,'status',i.status,'created_at',i.created_at,'interest',n.interest_label,'notification',case when n.state='queued' and n.created_at<=clock_timestamp()-interval '24 hours' then 'expired' else n.state end) into result from hag_private.hag_inquiries i join hag_private.native_inquiry_notification n on n.inquiry_id=i.id where i.id=p_id;
 return result;
end$$;
create function public.hag_native_inquiry_lookup(p_id uuid) returns jsonb language sql security invoker set search_path='' as $$select hag_private.native_inquiry_admin_lookup(p_id)$$;
revoke all on function hag_private.native_inquiry_admit(uuid,text,text,text,text,text,text),hag_private.native_inquiry_claim(),hag_private.native_inquiry_broker(uuid,bigint),hag_private.native_inquiry_authorize(uuid,bigint),hag_private.native_inquiry_finish(uuid,text),hag_private.native_inquiry_admin_lookup(uuid),public.hag_native_inquiry_lookup(uuid) from public,anon,authenticated,service_role;
-- Grants and actual dedicated login bindings remain a reviewed deployment action.
commit;
