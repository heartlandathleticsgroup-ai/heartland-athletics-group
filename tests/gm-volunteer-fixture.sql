-- TEST ONLY. Model the current native Auth catalog fields, no real identities.
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,is_anonymous boolean,banned_until timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid not null references auth.users(id),not_after timestamptz);
create table hag_private.hag_staff(user_id uuid primary key);
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('session_id',current_setting('hag.test.sid',true))$$;
insert into auth.users values('00000000-0000-4000-8000-000000000301',now(),false,null),('00000000-0000-4000-8000-000000000302',now(),false,null);
insert into auth.sessions values('00000000-0000-4000-8000-000000000303','00000000-0000-4000-8000-000000000301',now()+interval '1 hour');
insert into hag_private.hag_staff values('00000000-0000-4000-8000-000000000302');
