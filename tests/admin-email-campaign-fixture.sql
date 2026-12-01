-- TEST-ONLY disposable local database; no hosted credential, JWT or provider.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;
create role hag_gmail_dispatch nologin;
create role hag_subscription_runtime nologin;
create role hag_campaign_email nologin;
create role hag_campaign_sms nologin;
create role hag_campaign_broker nologin;
create role hag_campaign_receipts nologin;
create schema auth;
create schema hag_private;
revoke all on schema hag_private from public;
grant usage on schema auth,hag_private to authenticated;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('hag.test.uid',true),'')::uuid $$;
create function hag_private.gmail_admin_proof() returns jsonb language sql stable as $$
 select case when current_setting('hag.test.proof',true)='yes' and auth.uid() is not null then jsonb_build_object('actor',auth.uid()) end
$$;
create table hag_private.sport_announcement_drafts(id uuid primary key,channel text not null,revision bigint not null);
create table hag_private.sport_campaign_reviews(id uuid primary key,draft_id uuid not null references hag_private.sport_announcement_drafts(id),draft_revision bigint not null,state text not null);
create table hag_private.campaign_send_authorization(review_id uuid primary key references hag_private.sport_campaign_reviews(id),channel text not null,authorized boolean not null,expires_at timestamptz not null,max_units integer not null);
create table hag_private.campaign_delivery_queue(review_id uuid not null references hag_private.sport_campaign_reviews(id),channel text not null,state text not null,review_required boolean not null);
create function hag_private.sport_admin_campaign_review(p_action text,p_draft uuid,p_revision bigint,p_review uuid) returns jsonb language sql stable as $$
 select jsonb_build_object('ok',true,'reviewId',r.id,'state',r.state,'frozenCount',2,'currentCount',case when current_setting('hag.test.audience',true)='changed' then 3 else 2 end,'matchingCount',2)
 from hag_private.sport_campaign_reviews r where p_action='status' and r.draft_id=p_draft and r.draft_revision=p_revision and r.id=p_review
$$;
create function hag_private.campaign_channel_ready(p_channel text) returns boolean language sql stable as $$ select false $$;
insert into hag_private.sport_announcement_drafts values
 ('00000000-0000-4000-8000-000000000001','email',1),
 ('00000000-0000-4000-8000-000000000002','sms',1);
insert into hag_private.sport_campaign_reviews values
 ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001',1,'reviewed'),
 ('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000002',1,'approved');
