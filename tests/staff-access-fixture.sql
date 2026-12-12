-- Disposable only. Create synthetic Auth rows and claims; no hosted credentials.
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,is_anonymous boolean,banned_until timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid references auth.users(id),created_at timestamptz,not_after timestamptz);
create table auth.mfa_factors(user_id uuid references auth.users(id),factor_type text,status text);
create table auth.mfa_amr_claims(session_id uuid references auth.sessions(id),authentication_method text);
create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('hag.test.jwt',true),''),'{}')::jsonb$$;
create table hag_private.hag_staff(user_id uuid primary key references auth.users(id),role text,active boolean);
insert into auth.users values('00000000-0000-4000-8000-000000000011','master@example.invalid',now(),false,null),('00000000-0000-4000-8000-000000000022','staff@example.invalid',now(),false,null),('00000000-0000-4000-8000-000000000033','other@example.invalid',now(),false,null);
insert into auth.sessions values('00000000-0000-4000-8000-000000000111','00000000-0000-4000-8000-000000000011',now(),null),('00000000-0000-4000-8000-000000000222','00000000-0000-4000-8000-000000000022',now(),null),('00000000-0000-4000-8000-000000000333','00000000-0000-4000-8000-000000000033',now(),null);
insert into auth.mfa_factors select id,'totp','verified' from auth.users;
insert into auth.mfa_amr_claims select id,'totp' from auth.sessions;
insert into auth.mfa_amr_claims select id,'password' from auth.sessions;
insert into hag_private.hag_staff values('00000000-0000-4000-8000-000000000011','admin',true);

-- Minimal disposable shapes for explicitly projected existing organization modules.
create table hag_private.hag_cms_items(id uuid primary key,kind text,draft jsonb);
-- Reuse the existing disposable email campaign tables; add a private fixture field to test non-disclosure.
alter table hag_private.sport_announcement_drafts add column body text;
create table hag_private.sport_preferences(method_id uuid primary key,channel text,status text);
insert into hag_private.hag_cms_items values(gen_random_uuid(),'announcement','{"private":"SYNTHETIC_NEVER_EXPOSE"}');
update hag_private.sport_announcement_drafts set body='SYNTHETIC_NEVER_EXPOSE' where channel='email';
insert into hag_private.sport_preferences values(gen_random_uuid(),'email','active');

create table hag_private.native_inquiry_machine_lanes(lane text primary key,user_id uuid not null,enabled boolean not null);
create table hag_private.sms_native_machine_lanes(lane text primary key,user_id uuid not null,enabled boolean not null);
insert into hag_private.native_inquiry_machine_lanes values('fixture','00000000-0000-4000-8000-000000000033',false);
insert into hag_private.sms_native_machine_lanes values('fixture','00000000-0000-4000-8000-000000000033',false);
