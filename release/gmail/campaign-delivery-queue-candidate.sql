-- Separate incremental candidate AFTER the installed disabled atomic release.
-- Owner-only isolated SQL. No worker grants, provider calls, login roles, or scheduler.
begin;
create table hag_private.campaign_channel_gate(
 channel text primary key check(channel in ('email','sms')),
 enabled boolean not null default false,
 provider_reviewed boolean not null default false,
 daily_units integer not null default 0 check(daily_units between 0 and 10000),
 monthly_units integer not null default 0 check(monthly_units between 0 and 100000),
 check(not enabled or provider_reviewed)
);
insert into hag_private.campaign_channel_gate(channel) values('email'),('sms');
create table hag_private.campaign_send_authorization(
 review_id uuid primary key references hag_private.sport_campaign_reviews(id),
 channel text not null references hag_private.campaign_channel_gate(channel),
 authorized boolean not null default false,
 expires_at timestamptz not null,
 max_units integer not null check(max_units between 0 and 10000)
);
create table hag_private.campaign_delivery_queue(
 ticket uuid primary key default gen_random_uuid(),
 review_id uuid not null references hag_private.campaign_send_authorization(review_id),
 method_id uuid not null references hag_private.hag_contact_methods(id),
 revision bigint not null,
 channel text not null check(channel in ('email','sms')),
 subject text not null,
 body text not null,
 state text not null default 'queued' check(state in ('queued','reserved','started','accepted','cancelled','held')),
 created_at timestamptz not null default clock_timestamp(),
 expires_at timestamptz not null,
 reserved_at timestamptz,
 started_at timestamptz,
 finished_at timestamptz,
 receipt text unique check(receipt is null or receipt ~ '^[A-Za-z0-9_-]{1,128}$'),
 unique(review_id,method_id),
 check((state='accepted')=(receipt is not null))
);
create index campaign_delivery_claim_idx on hag_private.campaign_delivery_queue(channel,state,created_at);
create table hag_private.campaign_unit_reservations(
 ticket uuid primary key references hag_private.campaign_delivery_queue(ticket),
 channel text not null references hag_private.campaign_channel_gate(channel),
 review_id uuid not null references hag_private.campaign_send_authorization(review_id),
 local_day date not null,
 local_month date not null,
 units integer not null check(units between 1 and 10)
);
alter table hag_private.campaign_channel_gate enable row level security;
alter table hag_private.campaign_channel_gate force row level security;
alter table hag_private.campaign_send_authorization enable row level security;
alter table hag_private.campaign_send_authorization force row level security;
alter table hag_private.campaign_delivery_queue enable row level security;
alter table hag_private.campaign_delivery_queue force row level security;
alter table hag_private.campaign_unit_reservations enable row level security;
alter table hag_private.campaign_unit_reservations force row level security;
revoke all on hag_private.campaign_channel_gate,hag_private.campaign_send_authorization,hag_private.campaign_delivery_queue,hag_private.campaign_unit_reservations from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
-- SQL owner explicitly stages an already approved immutable review; no approval from staging.
-- Freeze exact subject/body and original audience, never append after first staging.
create function hag_private.campaign_stage(p_review uuid,p_expires timestamptz)
returns bigint language plpgsql security invoker set search_path='' as $$
declare r hag_private.sport_campaign_reviews; d hag_private.sport_announcement_drafts; n bigint;
begin
 if p_expires is null or p_expires<=clock_timestamp() or p_expires>clock_timestamp()+interval '24 hours' then return 0;end if;
 select * into r from hag_private.sport_campaign_reviews where id=p_review;
 if r.id is null then return 0;end if;
 select * into d from hag_private.sport_announcement_drafts where id=r.draft_id for update;
 select * into r from hag_private.sport_campaign_reviews where id=p_review for update;
 if r.state<>'approved' or d.revision<>r.draft_revision then return 0;end if;
 select count(*) into n from hag_private.sport_campaign_plan_recipients where campaign_id=p_review;
 if n=0 or n>10000 then return 0;end if;
 insert into hag_private.campaign_send_authorization(review_id,channel,expires_at,max_units) values(p_review,d.channel,p_expires,0) on conflict do nothing;
 if not found then return 0;end if;
 insert into hag_private.campaign_delivery_queue(review_id,method_id,revision,channel,subject,body,expires_at)
 select r.id,x.method_id,d.revision,d.channel,d.subject,d.body,p_expires from hag_private.sport_campaign_plan_recipients x
 where x.campaign_id=r.id and hag_private.sport_approved_review_eligible(r.id,x.method_id);
 get diagnostics n=row_count;
 return n;
end$$;
-- Eligibility is deliberately owner-only and does not enable any transport.
create function hag_private.campaign_channel_ready(p_channel text)
returns boolean language sql stable security invoker set search_path='' as $$
 select coalesce((select enabled and provider_reviewed and daily_units>0 and monthly_units>0
 from hag_private.campaign_channel_gate where channel=p_channel),false)
 and case p_channel when 'sms' then exists(select 1 from hag_private.sms_release_gate where singleton and enabled)
 when 'email' then exists(select 1 from hag_private.gmail_connection where singleton and enabled and credential is not null)
 else false end
$$;
create function hag_private.campaign_claim(p_channel text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; dest text;
begin
 if not hag_private.campaign_channel_ready(p_channel) then return null;end if;
 select x.* into q from hag_private.campaign_delivery_queue x join hag_private.campaign_send_authorization a on a.review_id=x.review_id
 where x.channel=p_channel and x.state='queued' and x.expires_at>clock_timestamp()
 and a.channel=p_channel and a.authorized and a.expires_at>clock_timestamp() and a.max_units>0
 and hag_private.sport_approved_review_eligible(x.review_id,x.method_id)
 and (p_channel<>'sms' or hag_private.sms_quiet_allowed(x.method_id,clock_timestamp()))
 order by x.created_at,x.ticket limit 1 for update of x skip locked;
 if q.ticket is null then return null;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is null then return null;end if;
 update hag_private.campaign_delivery_queue set state='reserved',reserved_at=clock_timestamp() where ticket=q.ticket;
 return jsonb_build_object('ticket',q.ticket,'reviewId',q.review_id,'methodId',q.method_id,'revision',q.revision,'channel',q.channel,'subject',q.subject,'body',q.body,'destination',dest);
end$$;
-- Reserve ten SMS segments conservatively; actual formatting and provider-specific
-- segment reconciliation must be verified before any worker grant. One email = one unit.
-- This separate cap does NOT replace existing shared provider quotas.
create function hag_private.campaign_start(p_ticket uuid,p_review uuid,p_revision bigint,p_method uuid,p_channel text,p_destination text,p_subject text,p_body text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare q hag_private.campaign_delivery_queue; a hag_private.campaign_send_authorization; g hag_private.campaign_channel_gate; r hag_private.sport_campaign_reviews; dest text; day_now date; mon date; units_now integer;
begin
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket;
 if q.ticket is null or q.review_id is distinct from p_review or q.revision is distinct from p_revision or q.method_id is distinct from p_method or q.channel is distinct from p_channel or q.subject is distinct from p_subject or q.body is distinct from p_body then return false;end if;
 select destination into dest from hag_private.hag_contact_methods where id=q.method_id and channel=q.channel;
 if dest is null or dest is distinct from p_destination then return false;end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:'||q.channel||':'||dest,0));
 -- Lock the same draft/review rows as approval and the current preference row.
 select * into r from hag_private.sport_campaign_reviews where id=q.review_id;
 perform 1 from hag_private.sport_announcement_drafts where id=r.draft_id for update;
 perform 1 from hag_private.sport_campaign_reviews where id=q.review_id for update;
 perform 1 from hag_private.sport_preferences where method_id=q.method_id for update;
 select * into g from hag_private.campaign_channel_gate where channel=q.channel for update;
 select * into a from hag_private.campaign_send_authorization where review_id=q.review_id for update;
 select * into q from hag_private.campaign_delivery_queue where ticket=p_ticket for update;
 if q.state<>'reserved' or q.reserved_at<=clock_timestamp()-interval '30 seconds' or q.expires_at<=clock_timestamp()
 or not hag_private.campaign_channel_ready(q.channel) or not a.authorized or a.channel<>q.channel or a.expires_at<=clock_timestamp()
 or not hag_private.sport_approved_review_eligible(q.review_id,q.method_id)
 or (q.channel='sms' and not hag_private.sms_quiet_allowed(q.method_id,clock_timestamp())) then return false;end if;
 units_now:=case q.channel when 'sms' then 10 else 1 end;
 day_now:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',day_now::timestamp)::date;
 if coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_day=day_now),0)+units_now>g.daily_units
 or coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel=q.channel and local_month=mon),0)+units_now>g.monthly_units
 or coalesce((select sum(units) from hag_private.campaign_unit_reservations where review_id=q.review_id),0)+units_now>a.max_units then return false;end if;
 insert into hag_private.campaign_unit_reservations values(q.ticket,q.channel,q.review_id,day_now,mon,units_now);
 update hag_private.campaign_delivery_queue set state='started',started_at=clock_timestamp() where ticket=q.ticket;
 return true;
end$$;
create function hag_private.campaign_finish(p_ticket uuid,p_outcome text,p_receipt text)
returns boolean language plpgsql security invoker set search_path='' as $$
begin
 if p_outcome is null or p_outcome not in ('accepted','cancelled','held') or (p_outcome='accepted' and (p_receipt is null or p_receipt !~ '^[A-Za-z0-9_-]{1,128}$')) or (p_outcome<>'accepted' and p_receipt is not null) then return false;end if;
 update hag_private.campaign_delivery_queue set state=p_outcome,receipt=p_receipt,finished_at=clock_timestamp()
 where ticket=p_ticket and ((state='started' and p_outcome in ('accepted','held')) or (state='reserved' and p_outcome in ('cancelled','held')));
 return found;
end$$;
-- No requeue after a reservation expires; started attempts remain ambiguous.
create function hag_private.campaign_expire()
returns bigint language plpgsql security invoker set search_path='' as $$
declare n bigint;
begin
 update hag_private.campaign_delivery_queue set state=case when state='started' then 'held' else 'cancelled' end,finished_at=clock_timestamp()
 where ticket in (select ticket from hag_private.campaign_delivery_queue where (state='queued' and expires_at<=clock_timestamp()) or (state='reserved' and reserved_at<clock_timestamp()-interval '30 seconds') or (state='started' and started_at<clock_timestamp()-interval '5 minutes') order by created_at limit 200 for update skip locked);
 get diagnostics n=row_count;return n;
end$$;
revoke all on function hag_private.campaign_stage(uuid,timestamptz),hag_private.campaign_channel_ready(text),hag_private.campaign_claim(text),hag_private.campaign_start(uuid,uuid,bigint,uuid,text,text,text,text),hag_private.campaign_finish(uuid,text,text),hag_private.campaign_expire() from public,anon,authenticated,service_role,hag_subscription_runtime,hag_gmail_control,hag_gmail_dispatch,hag_email_worker,hag_sms_intake,hag_sms_inbound,hag_sms_receipts,hag_sms_dispatch;
commit;
