create role anon;create role authenticated;create role service_role;
create schema hag_private;
create table hag_private.hag_topics(code text,purpose text,primary key(code,purpose));
insert into hag_private.hag_topics values ('enforcers-inquiry','inquiry'),('athlete-family-inquiry','inquiry'),('multi-sport-inquiry','inquiry'),('sport-training-inquiry','inquiry'),('performance-inquiry','inquiry'),('events-inquiry','inquiry'),('sponsorship-inquiry','inquiry'),('gus-macker-support-inquiry','inquiry'),('facility-inquiry','inquiry'),('coaching-inquiry','inquiry'),('volunteer-inquiry','inquiry'),('recognition-inquiry','inquiry'),('general-inquiry','inquiry');
create table hag_private.hag_inquiries(id uuid primary key default gen_random_uuid(),request_id uuid not null unique,contact_id uuid,topic_code text not null,topic_purpose text generated always as ('inquiry'::text) stored,contact_name text not null,contact_email text not null,contact_phone text,message text not null,status text not null default 'new',source text not null default 'website',created_at timestamptz not null default now(),foreign key(topic_code,topic_purpose) references hag_private.hag_topics(code,purpose),check(char_length(btrim(contact_name)) between 1 and 120),check(char_length(btrim(message)) between 1 and 4000),check(contact_phone is null or contact_phone ~ '^[+][1-9][0-9]{7,14}$'),check(source in ('website','legacy_import','manual')),check(status in ('new','reviewing','contacted','resolved','archived')));

create schema auth;
create function auth.uid() returns uuid language sql stable as $$select null::uuid$$;
create function hag_private.gmail_admin_proof() returns jsonb language sql stable as $$select null::jsonb$$;
create function hag_private.workspace_assert_admission() returns void language sql as $$select$$;
create table hag_private.gmail_connection(singleton boolean primary key,generation bigint,enabled boolean,credential text,key_version text);
insert into hag_private.gmail_connection values(true,1,true,'synthetic-encrypted-value','fixture');
create table hag_private.gmail_sender_review(generation bigint primary key,sender text);
insert into hag_private.gmail_sender_review values(1,'no-reply@heartlandathleticsgroup.com');
create table hag_private.subscription_email_limits(singleton boolean primary key,daily int,monthly int);
insert into hag_private.subscription_email_limits values(true,1,10);
create table hag_private.subscription_email_quota(period text,bucket date,reserved int,primary key(period,bucket));
