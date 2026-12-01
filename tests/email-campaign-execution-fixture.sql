-- Extends the existing disposable planning fixture only.
alter table hag_private.sport_announcement_drafts add column targets jsonb not null default '[]';
create table hag_private.sport_campaign_plan_recipients(campaign_id uuid,method_id uuid,preference_revision bigint);
create table hag_private.sport_preferences(method_id uuid primary key,revision bigint);
create table hag_private.campaign_channel_gate(channel text primary key,enabled boolean);
insert into hag_private.campaign_channel_gate values('email',true),('sms',false);
create or replace function hag_private.campaign_channel_ready(p_channel text) returns boolean language sql stable as $$ select enabled from hag_private.campaign_channel_gate where channel=p_channel $$;
create function hag_private.gmail_native_ready() returns boolean language sql stable as $$ select current_setting('hag.test.heartbeat',true) is distinct from 'stale' $$;
create table hag_private.gmail_connection(singleton boolean primary key,generation bigint,enabled boolean,credential text);
insert into hag_private.gmail_connection values(true,1,true,'synthetic');
create table hag_private.campaign_email_sender_review(singleton boolean primary key,generation bigint,approved boolean,expires_at timestamptz,reviewed_scope text);
insert into hag_private.campaign_email_sender_review values(true,1,true,clock_timestamp()+interval '1 day','https://www.googleapis.com/auth/gmail.send');
insert into hag_private.sport_preferences values ('00000000-0000-4000-8000-000000000010',1),('00000000-0000-4000-8000-000000000011',1);
insert into hag_private.sport_campaign_plan_recipients values ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000010',1),('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000011',1);
create function hag_private.sport_audience_union(p_targets jsonb,p_channel text) returns table(method_id uuid) language sql stable as $$ select method_id from hag_private.sport_preferences where p_channel='email' $$;
-- The exact production stage contract is represented by a synthetic boundary.
create function hag_private.campaign_stage(p_review uuid,p_expires timestamptz) returns bigint language plpgsql as $$
declare n bigint;
begin
 insert into hag_private.campaign_send_authorization values(p_review,'email',false,p_expires,0);
 insert into hag_private.campaign_delivery_queue select p_review,'email','queued',false from hag_private.sport_campaign_plan_recipients where campaign_id=p_review;
 get diagnostics n=row_count;
 return case when current_setting('hag.test.stage',true)='mismatch' then n-1 else n end;
end $$;
