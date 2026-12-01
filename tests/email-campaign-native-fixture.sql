-- Disposable native wake fixture. net.http_post is a local stub, no network.
create role hag_campaign_email_login nologin noinherit;
grant hag_campaign_email to hag_campaign_email_login;
grant usage on schema hag_private to hag_campaign_email;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema net;
create table net.fixture_requests(id bigint generated always as identity, url text, body jsonb, headers jsonb, timeout_ms integer);
create function net.http_post(url text,body jsonb,headers jsonb,timeout_milliseconds integer) returns bigint language plpgsql as $$
declare rid bigint;
begin
 if current_setting('hag.test.net',true)='failed' then return null;end if;
 insert into net.fixture_requests(url,body,headers,timeout_ms) values(url,body,headers,timeout_milliseconds) returning id into rid;
 return rid;
end $$;
alter table hag_private.campaign_delivery_queue add column expires_at timestamptz not null default (clock_timestamp()+interval '1 hour');
