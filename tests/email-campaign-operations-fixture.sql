-- Disposable integration fixture only; actual existing auth/worker identities stay unchanged.
alter table hag_private.sport_announcement_drafts add column subject text not null default 'Fixture';
alter table hag_private.campaign_delivery_queue add column subject text not null default 'Fixture';
alter table hag_private.campaign_delivery_queue add column finished_at timestamptz;
alter table hag_private.campaign_channel_gate add column daily_units integer not null default 10;
alter table hag_private.campaign_channel_gate add column monthly_units integer not null default 20;
create table hag_private.subscription_email_limits(singleton boolean primary key,daily integer,monthly integer);
insert into hag_private.subscription_email_limits values(true,8,18);
create table hag_private.sport_campaign_plans(id uuid primary key,channel text);
insert into hag_private.sport_campaign_plans values('00000000-0000-4000-8000-000000000003','email'),('00000000-0000-4000-8000-000000000004','sms');
create role hag_campaign_broker_login nologin noinherit;
create schema cron;
create table cron.job(jobname text,active boolean,command text);

alter table hag_private.campaign_channel_gate add column provider_reviewed boolean not null default false;
