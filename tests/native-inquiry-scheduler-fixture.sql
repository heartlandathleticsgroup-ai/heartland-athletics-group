-- Disposable network stub: never performs HTTP.
create schema net;
create table net.test_requests(id bigint generated always as identity primary key,url text,body jsonb,headers jsonb,timeout_ms int);
create function net.http_post(url text,body jsonb,headers jsonb,timeout_milliseconds int) returns bigint language sql as $$insert into net.test_requests(url,body,headers,timeout_ms) values(url,body,headers,timeout_milliseconds) returning id$$;
create function hag_private.gmail_scheduler_capacity() returns boolean language sql stable as $$select exists(select 1 from hag_private.subscription_email_limits l where singleton and coalesce((select reserved from hag_private.subscription_email_quota where period='day' and bucket=(statement_timestamp() at time zone 'UTC')::date),0)<l.daily and coalesce((select reserved from hag_private.subscription_email_quota where period='month' and bucket=date_trunc('month',statement_timestamp() at time zone 'UTC')::date),0)<l.monthly)$$;
