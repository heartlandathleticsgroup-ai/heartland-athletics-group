begin;
set local lock_timeout='5s';
set local statement_timeout='60s';
-- Deliberately do not add delegated identities to hag_staff or widen any legacy administrator RPC.
create table hag_private.staff_control(
 singleton boolean primary key default true check(singleton), master_id uuid not null references auth.users(id),
 released boolean not null default false, enrollment boolean not null default false, lockdown boolean not null default true,
 locked_modules text[] not null default '{}', revision bigint not null default 1);
do $$begin
 if (select count(*) from hag_private.hag_staff where active and role='admin')<>1 then raise exception 'Master identity must be verified independently';end if;
 insert into hag_private.staff_control(master_id) select user_id from hag_private.hag_staff where active and role='admin';
end$$;
create table hag_private.staff_accounts(
 user_id uuid primary key references auth.users(id), email text not null unique, display_name text not null check(length(btrim(display_name)) between 1 and 120),
 state text not null check(state in ('pending','active','denied','suspended','revoked')),
 role_label text not null default 'Staff member' check(length(btrim(role_label)) between 1 and 80),
 grants jsonb not null default '[]' check(jsonb_typeof(grants)='array' and jsonb_array_length(grants)<=80),
 expires_at timestamptz, session_cutoff timestamptz not null default '-infinity', revision bigint not null default 1,
 created_at timestamptz not null default clock_timestamp(), recovery_hold boolean not null default false);
create table hag_private.staff_invitations(
 id uuid primary key, email text not null, display_name text not null check(length(btrim(display_name)) between 1 and 120),
 state text not null default 'reserved' check(state in ('reserved','claimed','cancelled')),
 expires_at timestamptz not null, created_at timestamptz not null default clock_timestamp(), claimed_by uuid references auth.users(id), delivery_state text not null default 'not-sent' check(delivery_state in ('not-sent','claimed','sent','uncertain')), delivery_attempt uuid, delivery_claimed_at timestamptz);
create unique index staff_invite_pending_email on hag_private.staff_invitations(email) where state='reserved';
create table hag_private.staff_teams(
 id uuid primary key, label text not null check(length(btrim(label)) between 1 and 120), active boolean not null default true, revision bigint not null default 1);
create table hag_private.staff_work_items(
 id uuid primary key, scope_kind text not null check(scope_kind in ('organization','event','team')), scope_id uuid not null,
 title text not null check(length(btrim(title)) between 1 and 150), note text not null default '' check(length(note)<=1000),
 prior_state text check(prior_state in ('todo','in-progress','complete')),
 state text not null check(state in ('todo','in-progress','complete','archived')),
 check((state='archived')=(prior_state is not null)), revision bigint not null default 1,
 created_by uuid not null references auth.users(id), updated_at timestamptz not null default clock_timestamp());
create table hag_private.staff_removal_requests(
 id uuid primary key, target_id uuid not null references hag_private.staff_work_items(id), target_revision bigint not null,
 requester uuid not null references auth.users(id), reason text not null check(length(btrim(reason)) between 1 and 500),
 state text not null default 'pending' check(state in ('pending','approved','denied','stale')),
 decided_by uuid references auth.users(id), decision_reason text, created_at timestamptz not null default clock_timestamp(), decided_at timestamptz);
create unique index staff_removal_pending on hag_private.staff_removal_requests(target_id) where state='pending';
create table hag_private.staff_activity(
 id uuid primary key default gen_random_uuid(), actor uuid not null, action text not null,
 target uuid, before_record jsonb, after_record jsonb, recorded_at timestamptz not null default clock_timestamp());
do $$declare t text;r record;begin
 foreach t in array array['staff_control','staff_accounts','staff_invitations','staff_teams','staff_work_items','staff_removal_requests','staff_activity'] loop
 execute format('alter table hag_private.%I enable row level security',t);
 execute format('alter table hag_private.%I force row level security',t);
 execute format('revoke all on hag_private.%I from public,anon,authenticated,service_role',t);
 for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on hag_private.%I from %I',t,r.rolname);end loop;
 end loop;
end$$;
-- Verified live session, not browser-provided email, user_metadata, or role claims.
create function hag_private.staff_identity(require_mfa boolean) returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); claims jsonb:=auth.jwt(); sid uuid; result jsonb;
begin
 if uid is null or coalesce(claims->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then return null;end if;
 sid:=(claims->>'session_id')::uuid;
 select jsonb_build_object('uid',u.id,'email',lower(btrim(u.email)),'session_created',s.created_at) into result
 from auth.users u join auth.sessions s on s.user_id=u.id
 where u.id=uid and s.id=sid and u.email_confirmed_at is not null and u.email is not null and not coalesce(u.is_anonymous,false)
 and (u.banned_until is null or u.banned_until<=clock_timestamp()) and s.created_at>clock_timestamp()-interval '12 hours' and s.created_at<=clock_timestamp()
 and (s.not_after is null or s.not_after>clock_timestamp());
 if result is null then return null;end if;
 if require_mfa and (claims->>'aal' is distinct from 'aal2'
 or not exists(select 1 from auth.mfa_amr_claims m where m.session_id=sid and m.authentication_method='password')
 or not exists(select 1 from auth.mfa_factors f where f.user_id=uid and f.factor_type::text='totp' and f.status::text='verified')
 or not exists(select 1 from auth.mfa_amr_claims m where m.session_id=sid and m.authentication_method='totp')) then return null;end if;
 return result;
end$$;
create function hag_private.staff_master() returns uuid
language plpgsql security definer set search_path='' as $$
declare p jsonb:=hag_private.gmail_admin_proof(); uid uuid:=auth.uid();
begin
 if uid is null or p is null or (p->>'actor')::uuid is distinct from uid or not exists(select 1 from hag_private.staff_control where singleton and master_id=uid) then raise exception 'Master Administrator verification required' using errcode='42501';end if;
 return uid;
end$$;
-- Native machine accounts must never acquire delegated staff access, even when disabled.
create function hag_private.staff_reserved_identity(u uuid) returns boolean
language sql stable security invoker set search_path='' as $$
 select u is null or exists(select 1 from hag_private.hag_staff where user_id=u)
 or exists(select 1 from hag_private.gm_volunteer_ingress_identity where user_id=u)
 or exists(select 1 from hag_private.native_inquiry_machine_lanes where user_id=u)
 or exists(select 1 from hag_private.sms_native_machine_lanes where user_id=u)
$$;
-- Supported capabilities are deliberately enumerated; new modules require separately reviewed server adapters.
create function hag_private.staff_grants_valid(g jsonb) returns boolean
language plpgsql security definer set search_path='' as $$
declare x jsonb;k text;scope uuid; key text;seen text[]:='{}';
begin
 if jsonb_typeof(g) is distinct from 'array' or jsonb_array_length(g)>80 then return false;end if;
 for x in select value from jsonb_array_elements(g) loop
 if jsonb_typeof(x) is distinct from 'object' or not x ?& array['capability','scope_kind','scope_id'] or exists(select 1 from jsonb_object_keys(x) q(k) where q.k not in ('capability','scope_kind','scope_id')) then return false;end if;
 k:=x->>'scope_kind';scope:=(x->>'scope_id')::uuid;
 if scope is null or k is null or x->>'capability' is null then return false;end if;
 if x->>'capability' not in ('work.view','work.edit','work.request-removal','finance.view','operations.view','operations.edit','volunteers.view','volunteers.roster','volunteers.assign','finance.records','operations.vendors','website.view','communications.view','subscribers.view') then return false;end if;
 if x->>'capability' in ('finance.view','operations.view','operations.edit','volunteers.view','volunteers.roster','volunteers.assign','finance.records','operations.vendors') and k<>'event' then return false;end if;
 if x->>'capability' in ('website.view','communications.view','subscribers.view') and k<>'organization' then return false;end if;
 if not ((k='organization' and scope='00000000-0000-0000-0000-000000000000') or (k='event' and exists(select 1 from hag_private.gm_events where id=scope)) or (k='team' and exists(select 1 from hag_private.staff_teams where id=scope and active))) then return false;end if;
 key:=(x->>'capability')||':'||k||':'||scope::text;if key=any(seen) then return false;end if;seen:=array_append(seen,key);
 end loop;
 -- Edit and removal-request rights require a matching view grant.
 for x in select value from jsonb_array_elements(g) loop
 if x->>'capability' in ('work.edit','work.request-removal','operations.edit','volunteers.roster','volunteers.assign','finance.records','operations.vendors') and not exists(select 1 from jsonb_array_elements(g) q where q=x||jsonb_build_object('capability',case x->>'capability' when 'operations.edit' then 'operations.view' when 'operations.vendors' then 'operations.view' when 'volunteers.roster' then 'volunteers.view' when 'volunteers.assign' then 'volunteers.roster' when 'finance.records' then 'finance.view' else 'work.view' end)) then return false;end if;
 end loop;
 return true;
exception when invalid_text_representation then return false;
end$$;
create function hag_private.staff_can(cap text,k text,s uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare ident jsonb:=hag_private.staff_identity(true); uid uuid:=auth.uid();
begin
 if ident is null or cap is null or k is null or s is null then return false;end if;
 if k='team' and not exists(select 1 from hag_private.staff_teams where id=s and active) then return false;end if;
 return exists(select 1 from hag_private.staff_control c join hag_private.staff_accounts a on a.user_id=uid
 where c.released and not c.lockdown and not split_part(cap,'.',1)=any(c.locked_modules) and a.state='active' and not a.recovery_hold and not hag_private.staff_reserved_identity(a.user_id)
 and a.email=ident->>'email' and (a.expires_at is null or a.expires_at>clock_timestamp()) and (ident->>'session_created')::timestamptz>=a.session_cutoff
 and exists(select 1 from jsonb_array_elements(a.grants) g where g=jsonb_build_object('capability',cap,'scope_kind',k,'scope_id',s)));
end$$;
create function hag_private.staff_log(u uuid,a text,t uuid,b jsonb,n jsonb) returns void
language sql security invoker set search_path='' as $$
 insert into hag_private.staff_activity(actor,action,target,before_record,after_record) values(u,a,t,b,n)
$$;
-- A verified person may request access but never activate themselves. A reservation is not an Auth account.
create function hag_private.staff_self(p_action text,p_data jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare i jsonb:=hag_private.staff_identity(false);uid uuid:=auth.uid();c hag_private.staff_control%rowtype;a hag_private.staff_accounts%rowtype;iv hag_private.staff_invitations%rowtype;
begin
 if i is null or p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>2000 then raise exception 'Verified account required' using errcode='42501';end if;
 select * into c from hag_private.staff_control where singleton for update;
 if uid=c.master_id or hag_private.staff_reserved_identity(uid) then raise exception 'Use existing administrator sign in' using errcode='42501';end if;
 select * into a from hag_private.staff_accounts where user_id=uid;
 if p_action='status' and p_data='{}' then
 return jsonb_build_object('ok',true,'controlRevision',c.revision,'state',case when not c.released then 'closed' when a.user_id is null then case when not c.lockdown and (c.enrollment or exists(select 1 from hag_private.staff_invitations v where v.email=i->>'email' and v.state='reserved' and v.expires_at>clock_timestamp())) then 'request' else 'closed' end when a.email<>i->>'email' then 'denied' when a.recovery_hold then 'recovery-hold' when a.state<>'active' then a.state when c.lockdown or a.expires_at<=clock_timestamp() or (i->>'session_created')::timestamptz<a.session_cutoff then 'denied' when hag_private.staff_identity(true) is null then 'mfa' else 'active' end);
 end if;
 if p_action='password-setup' then
 -- A recovery callback must belong to a suspended account on a current
 -- owner hold. Only a new, reserved invitation can bootstrap a password.
 if not c.released or c.lockdown then raise exception 'Password setup unavailable' using errcode='42501';end if;
 if p_data='{"flow":"recovery"}' then
   if a.user_id is null or a.email is distinct from (i->>'email') or not a.recovery_hold or a.state<>'suspended'
      or (i->>'session_created')::timestamptz<a.session_cutoff then
     raise exception 'Recovery hold required' using errcode='42501';
   end if;
 elsif p_data='{"flow":"invite"}' then
   if a.user_id is not null or not exists(select from hag_private.staff_invitations v
     where v.email=i->>'email' and v.state='reserved' and v.expires_at>clock_timestamp()) then
     raise exception 'Reservation required' using errcode='42501';
   end if;
 else raise exception 'Invalid callback' using errcode='42501';end if;
 return jsonb_build_object('ok',true);
 end if;
 if p_action is distinct from 'request' or not c.released or c.lockdown then raise exception 'Access requests closed' using errcode='42501';end if;
 if a.user_id is not null then return jsonb_build_object('ok',true,'state',a.state);end if;
 if exists(select 1 from jsonb_object_keys(p_data) x(k) where x.k<>'display_name') or length(btrim(coalesce(p_data->>'display_name',''))) not between 1 and 120 then raise exception 'Invalid request' using errcode='22023';end if;
 select * into iv from hag_private.staff_invitations where email=i->>'email' and state='reserved' and expires_at>clock_timestamp() for update;
 if not c.enrollment and iv.id is null then raise exception 'Access requests closed' using errcode='42501';end if;
 if (select count(*) from hag_private.staff_accounts where state='pending')>=200 or (select count(*) from hag_private.staff_accounts where created_at>clock_timestamp()-interval '1 hour')>=30 then raise exception 'Request intake temporarily unavailable' using errcode='55000';end if;
 insert into hag_private.staff_accounts(user_id,email,display_name,state) values(uid,i->>'email',btrim(p_data->>'display_name'),'pending');
 if iv.id is not null then update hag_private.staff_invitations set state='claimed',claimed_by=uid where id=iv.id;end if;
 perform hag_private.staff_log(uid,'request',uid,null,jsonb_build_object('state','pending','invitation',iv.id));
 return jsonb_build_object('ok',true,'state','pending');
end$$;
-- Master access and mutations serialized with delegated reads/writes using one control-row lock.
create function hag_private.staff_owner(p_action text,p_data jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid:=hag_private.staff_master(); c hag_private.staff_control%rowtype;a hag_private.staff_accounts%rowtype;
 target uuid;rev bigint;before_row jsonb;after_row jsonb;new_grants jsonb;new_state text;expiry timestamptz;
 rr hag_private.staff_removal_requests%rowtype;w hag_private.staff_work_items%rowtype;decision text;iv hag_private.staff_invitations%rowtype;attempt uuid;
begin
 if p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>50000 then raise exception 'Invalid request' using errcode='22023';end if;
 select * into c from hag_private.staff_control where singleton for update;
 perform hag_private.staff_master();
 if p_action='snapshot' and p_data='{}' then return jsonb_build_object('ok',true,'control',to_jsonb(c),
 'accounts',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at,x.user_id),'[]') from hag_private.staff_accounts x),
 'invitations',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at,x.id),'[]') from hag_private.staff_invitations x),
 'teams',(select coalesce(jsonb_agg(to_jsonb(x) order by x.label,x.id),'[]') from hag_private.staff_teams x),
 'events',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label) order by id),'[]') from hag_private.gm_events),
 'removals',(select coalesce(jsonb_agg(to_jsonb(x)||jsonb_build_object('title',wi.title,'current_revision',wi.revision) order by x.created_at),'[]') from hag_private.staff_removal_requests x join hag_private.staff_work_items wi on wi.id=x.target_id),
 'archived',(select coalesce(jsonb_agg(to_jsonb(x) order by x.updated_at),'[]') from hag_private.staff_work_items x where state='archived'),
 'alerts',(select coalesce(jsonb_agg(jsonb_build_object('action',x.action,'actor',x.actor,'target',x.target,'recorded_at',x.recorded_at) order by x.recorded_at desc),'[]') from (select * from hag_private.staff_activity where action in ('request','suspend','revoke','revoke-sessions','emergency-lock','control','decide-removal','archive-approved','permissions','reinstate','approve','begin-recovery','finish-recovery') order by recorded_at desc limit 50) x),
 'activity',(select coalesce(jsonb_agg(to_jsonb(x) order by x.recorded_at desc),'[]') from (select * from hag_private.staff_activity order by recorded_at desc limit 100) x));
 end if;
 if not c.released then raise exception 'Staff owner preview is read only until separate release' using errcode='42501';end if;
 if p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Explicit confirmation required' using errcode='22023';end if;
 target:=(p_data->>'id')::uuid;rev:=(p_data->>'revision')::bigint;
 if target=c.master_id then raise exception 'Master account protected' using errcode='42501';end if;
 if p_action='emergency-lock' then
 -- Never let a stale form undo another administrator action or replace module locks.
 if length(btrim(coalesce(p_data->>'reason',''))) not between 1 and 500 then raise exception 'Incident reason required' using errcode='22023';end if;
 update hag_private.staff_control set lockdown=true,enrollment=false,revision=revision+1 where singleton returning to_jsonb(staff_control.*) into after_row;
 update hag_private.staff_accounts set session_cutoff=clock_timestamp(),revision=revision+1 where state='active';
 perform hag_private.staff_log(u,p_action,null,to_jsonb(c),after_row||jsonb_build_object('reason',btrim(p_data->>'reason')));
 return jsonb_build_object('ok',true,'record',after_row);
 elsif p_action='control' then
 if rev is distinct from c.revision or jsonb_typeof(p_data->'lockdown') is distinct from 'boolean' or jsonb_typeof(p_data->'enrollment') is distinct from 'boolean' or jsonb_typeof(p_data->'locked_modules') is distinct from 'array' or exists(select 1 from jsonb_array_elements_text(p_data->'locked_modules') x(k) where x.k is null or x.k not in ('work','finance','operations','volunteers','website','communications','subscribers')) then raise exception 'Invalid or stale control settings' using errcode='22023';end if;
 if not c.released and ((p_data->>'enrollment')::boolean or not (p_data->>'lockdown')::boolean) then raise exception 'Release remains closed' using errcode='42501';end if;
 update hag_private.staff_control set lockdown=(p_data->>'lockdown')::boolean,enrollment=(p_data->>'enrollment')::boolean,locked_modules=array(select distinct value from jsonb_array_elements_text(p_data->'locked_modules')),revision=revision+1 where singleton returning to_jsonb(staff_control.*) into after_row;
 if (p_data->>'lockdown')::boolean or c.lockdown then update hag_private.staff_accounts set session_cutoff=clock_timestamp(),revision=revision+1 where state='active';end if;
 before_row:=to_jsonb(c);
 elsif p_action='invite' then
 if c.lockdown then raise exception 'Invitation unavailable' using errcode='42501';end if;
 if target is null or length(btrim(coalesce(p_data->>'email',''))) not between 3 and 254 or (p_data->>'email') !~ '^[^[:space:]@]+@[^[:space:]@]+$' or length(btrim(coalesce(p_data->>'display_name',''))) not between 1 and 120 then raise exception 'Invalid invitation' using errcode='22023';end if;
 if not c.released then raise exception 'Staff release closed' using errcode='42501';end if;
 if exists(select 1 from auth.users au where lower(btrim(au.email))=lower(btrim(p_data->>'email')) and hag_private.staff_reserved_identity(au.id)) or exists(select 1 from hag_private.staff_accounts where email=lower(btrim(p_data->>'email'))) then raise exception 'Account already exists' using errcode='22023';end if;
 insert into hag_private.staff_invitations(id,email,display_name,expires_at) values(target,lower(btrim(p_data->>'email')),btrim(p_data->>'display_name'),clock_timestamp()+interval '7 days') returning to_jsonb(staff_invitations.*) into after_row;
 elsif p_action='claim-invite-delivery' then
 if not c.released or c.lockdown then raise exception 'Invitation delivery closed' using errcode='42501';end if;
 attempt:=(p_data->>'attempt')::uuid;
 select * into iv from hag_private.staff_invitations where id=target and state='reserved' and delivery_state='not-sent' and expires_at>clock_timestamp() for update;
 if iv.id is null or attempt is null then raise exception 'Invitation unavailable or already claimed' using errcode='40001';end if;
 if exists(select 1 from auth.users au where lower(btrim(au.email))=iv.email and hag_private.staff_reserved_identity(au.id)) then raise exception 'Existing administrator protected' using errcode='42501';end if;
 before_row:=to_jsonb(iv);update hag_private.staff_invitations set delivery_state='claimed',delivery_attempt=attempt,delivery_claimed_at=clock_timestamp() where id=target returning to_jsonb(staff_invitations.*) into after_row;
 elsif p_action='finish-invite-delivery' then
 attempt:=(p_data->>'attempt')::uuid;decision:=p_data->>'delivery_state';
 select * into iv from hag_private.staff_invitations where id=target and delivery_state='claimed' and delivery_attempt=attempt for update;
 if iv.id is null or decision is null or decision not in ('sent','uncertain') then raise exception 'Delivery attempt unavailable' using errcode='40001';end if;
 before_row:=to_jsonb(iv);update hag_private.staff_invitations set delivery_state=decision where id=target returning to_jsonb(staff_invitations.*) into after_row;
 elsif p_action='cancel-invite' then
 select to_jsonb(x) into before_row from hag_private.staff_invitations x where id=target and state='reserved';
 if before_row is null then raise exception 'Invitation unavailable' using errcode='40001';end if;
 update hag_private.staff_invitations set state='cancelled' where id=target returning to_jsonb(staff_invitations.*) into after_row;
 elsif p_action='create-team' then
 if target is null or length(btrim(coalesce(p_data->>'label',''))) not between 1 and 120 then raise exception 'Invalid team' using errcode='22023';end if;
 insert into hag_private.staff_teams(id,label) values(target,btrim(p_data->>'label')) returning to_jsonb(staff_teams.*) into after_row;
 elsif p_action in ('begin-recovery','finish-recovery') then
 select * into a from hag_private.staff_accounts where user_id=target for update;
 if a.user_id is null or a.revision is distinct from rev or a.state not in ('active','suspended') or hag_private.staff_reserved_identity(target) then raise exception 'Account unavailable or changed' using errcode='40001';end if;
 if length(btrim(coalesce(p_data->>'reason',''))) not between 1 and 500 then raise exception 'Recovery reason required' using errcode='22023';end if;
 if (p_action='begin-recovery' and a.recovery_hold) or (p_action='finish-recovery' and (not a.recovery_hold or p_data->'provider_verified' is distinct from 'true'::jsonb)) then raise exception 'Recovery state or provider verification invalid' using errcode='22023';end if;
 before_row:=to_jsonb(a);
 -- Recovery never grants access. Only a separate reinstatement with fresh sign-in can do that.
 update hag_private.staff_accounts set state='suspended',recovery_hold=(p_action='begin-recovery'),session_cutoff=clock_timestamp(),revision=revision+1 where user_id=target returning to_jsonb(staff_accounts.*) into after_row;
 perform hag_private.staff_log(u,p_action,target,before_row,after_row||jsonb_build_object('reason',btrim(p_data->>'reason'),'provider_verified',p_data->'provider_verified'));
 return jsonb_build_object('ok',true,'record',after_row);
 elsif p_action in ('approve','deny','suspend','revoke','reinstate','permissions','revoke-sessions') then
 select * into a from hag_private.staff_accounts where user_id=target for update;
 if a.user_id is null or a.revision is distinct from rev or hag_private.staff_reserved_identity(target) then raise exception 'Account unavailable or changed' using errcode='40001';end if;
 before_row:=to_jsonb(a);new_state:=a.state;new_grants:=a.grants;expiry:=a.expires_at;
 if p_action in ('approve','permissions','reinstate') then
 if not c.released or c.lockdown or a.recovery_hold then raise exception 'Staff release or recovery hold closed' using errcode='42501';end if;
 if (p_action='approve' and a.state<>'pending') or (p_action='reinstate' and a.state<>'suspended') or (p_action='permissions' and a.state<>'active') then raise exception 'Invalid account transition' using errcode='22023';end if;
 if not exists(select 1 from auth.users where id=target and email_confirmed_at is not null and lower(btrim(email))=a.email and not coalesce(is_anonymous,false)) then raise exception 'Verified account unavailable' using errcode='42501';end if;
 new_grants:=p_data->'grants';expiry:=(p_data->>'expires_at')::timestamptz;
 if not hag_private.staff_grants_valid(new_grants) or length(btrim(coalesce(p_data->>'role_label',''))) not between 1 and 80 or (expiry is not null and (not isfinite(expiry) or expiry<=clock_timestamp())) then raise exception 'Invalid permission or expiration' using errcode='22023';end if;
 new_state:='active';
 elsif p_action='deny' then if a.state<>'pending' then raise exception 'Invalid state' using errcode='22023';end if;new_state:='denied';new_grants:='[]';
 elsif p_action='suspend' then if a.state<>'active' then raise exception 'Invalid state' using errcode='22023';end if;new_state:='suspended';
 elsif p_action='revoke' then new_state:='revoked';new_grants:='[]';
 end if;
 update hag_private.staff_accounts set state=new_state,grants=new_grants,expires_at=expiry,role_label=case when p_action in ('approve','permissions','reinstate') then btrim(p_data->>'role_label') else role_label end,session_cutoff=clock_timestamp(),revision=revision+1 where user_id=target returning to_jsonb(staff_accounts.*) into after_row;
 elsif p_action='decide-removal' then
 select * into rr from hag_private.staff_removal_requests where id=target and state='pending' for update;
 if rr.id is null then raise exception 'Request no longer pending' using errcode='40001';end if;
 decision:=p_data->>'decision';if decision is null or decision not in ('approved','denied') or length(btrim(coalesce(p_data->>'reason',''))) not between 1 and 500 then raise exception 'Decision reason required' using errcode='22023';end if;
 select * into w from hag_private.staff_work_items where id=rr.target_id for update;
 if decision='approved' then
 if w.id is null or w.revision is distinct from rr.target_revision or w.state='archived' then decision:='stale';
 else
 update hag_private.staff_work_items set prior_state=state,state='archived',revision=revision+1,updated_at=clock_timestamp() where id=w.id returning to_jsonb(staff_work_items.*) into after_row;
 perform hag_private.staff_log(u,'archive-approved',w.id,to_jsonb(w),after_row);
 end if;end if;
 before_row:=to_jsonb(rr);update hag_private.staff_removal_requests set state=decision,decided_by=u,decision_reason=btrim(p_data->>'reason'),decided_at=clock_timestamp() where id=target returning to_jsonb(staff_removal_requests.*) into after_row;
 elsif p_action='restore' then
 select * into w from hag_private.staff_work_items where id=target and state='archived' for update;
 if w.id is null or w.revision is distinct from rev then raise exception 'Record unavailable or changed' using errcode='40001';end if;
 if length(btrim(coalesce(p_data->>'reason',''))) not between 1 and 500 then raise exception 'Restoration reason required' using errcode='22023';end if;
 before_row:=to_jsonb(w);
 perform hag_private.staff_log(u,'restore-reason',target,null,jsonb_build_object('reason',btrim(p_data->>'reason'),'revision',rev));
 update hag_private.staff_work_items set state=prior_state,prior_state=null,revision=revision+1,updated_at=clock_timestamp() where id=target returning to_jsonb(staff_work_items.*) into after_row;
 after_row:=after_row||jsonb_build_object('restoration_reason',btrim(p_data->>'reason'));
 else raise exception 'Unsupported owner action' using errcode='22023';end if;
 perform hag_private.staff_log(u,p_action,target,before_row,after_row);
 return jsonb_build_object('ok',true,'record',after_row);
end$$;
create function hag_private.staff_workspace(p_action text,p_kind text,p_scope uuid,p_data jsonb) returns jsonb
language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare u uuid:=auth.uid();w hag_private.staff_work_items%rowtype;rid uuid;rev bigint;after_row jsonb;new_state text;task hag_private.gm_event_tasks%rowtype;v hag_private.gm_volunteers%rowtype;
begin
 if p_data is null or jsonb_typeof(p_data)<>'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid request' using errcode='22023';end if;
 -- Revocation/lockdown and operations are ordered. No request can begin after revocation and pass the gate.
 perform 1 from hag_private.staff_control where singleton for share;
 if p_action='website-status' then
 if not hag_private.staff_can('website.view',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'rows',(select coalesce(jsonb_agg(jsonb_build_object('kind',kind,'items',n) order by kind),'[]') from (select kind,count(*) n from hag_private.hag_cms_items group by kind) x));
 elsif p_action='communications-status' then
 if not hag_private.staff_can('communications.view',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'rows',(select coalesce(jsonb_agg(jsonb_build_object('channel',channel,'drafts',n) order by channel),'[]') from (select channel,count(*) n from hag_private.sport_announcement_drafts group by channel) x),'reviews',(select coalesce(jsonb_agg(jsonb_build_object('state',state,'reviews',n) order by state),'[]') from (select state,count(*) n from hag_private.sport_campaign_reviews group by state) x));
 elsif p_action='subscriber-status' then
 if not hag_private.staff_can('subscribers.view',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'rows',(select coalesce(jsonb_agg(jsonb_build_object('channel',channel,'state',status,'preferences',n) order by channel,status),'[]') from (select channel,status,count(*) n from hag_private.sport_preferences group by channel,status) x));
 elsif p_action='finance' then
 if not hag_private.staff_can('finance.view',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'cash',(select coalesce(sum(cash_cents),0) from hag_private.gm_sponsors where event_id=p_scope and state='confirmed'),'invoices',(select coalesce(sum(amount_cents),0) from hag_private.gm_invoices where event_id=p_scope),'receipts',(select coalesce(sum(amount_cents),0) from hag_private.gm_payments where event_id=p_scope),'planned',(select coalesce(sum(planned_cents),0) from hag_private.gm_budget_lines where event_id=p_scope),'paid',(select coalesce(sum(paid_cents),0) from hag_private.gm_budget_lines where event_id=p_scope));
 elsif p_action='finance-records' then
 if not hag_private.staff_can('finance.records',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,
 'sponsors',(select coalesce(jsonb_agg(jsonb_build_object('name',name,'state',state,'cash_cents',cash_cents,'in_kind_cents',in_kind_cents,'unallocated_cents',unallocated_cents) order by name,id),'[]') from hag_private.gm_sponsors where event_id=p_scope),
 'invoices',(select coalesce(jsonb_agg(jsonb_build_object('invoice_no',i.invoice_no,'sponsor',s.name,'amount_cents',i.amount_cents,'due_on',i.due_on,'received_cents',(select coalesce(sum(p.amount_cents),0) from hag_private.gm_payments p where p.event_id=p_scope and p.invoice_id=i.id)) order by i.invoice_no,i.id),'[]') from hag_private.gm_invoices i join hag_private.gm_sponsors s on s.id=i.sponsor_id and s.event_id=p_scope where i.event_id=p_scope),
 'budget',(select coalesce(jsonb_agg(jsonb_build_object('label',label,'category',category,'planned_cents',planned_cents,'paid_cents',paid_cents,'due_on',due_on) order by label,id),'[]') from hag_private.gm_budget_lines where event_id=p_scope));
 elsif p_action='vendors' then
 if not hag_private.staff_can('operations.vendors',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'vendors',(select coalesce(jsonb_agg(jsonb_build_object('name',name,'category',category,'state',state,'follow_up',follow_up) order by name,id),'[]') from hag_private.gm_vendors where event_id=p_scope),'agreements',(select coalesce(jsonb_agg(jsonb_build_object('title',title,'kind',kind,'state',state,'due_on',due_on,'valid_until',valid_until) order by title,id),'[]') from hag_private.gm_agreements where event_id=p_scope));
 elsif p_action='volunteer-roster' then
 if not hag_private.staff_can('volunteers.roster',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'rows',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'group_size',group_size,'role_preference',role_preference,'availability',availability,'shift_preference',shift_preference,'status',status,'assignment',assignment,'assigned_day',assigned_day,'assigned_shift',assigned_shift,'hours',hours,'revision',revision) order by name,id),'[]') from hag_private.gm_volunteers where event_id=p_scope));
 elsif p_action='volunteer-assignment' then
 if not hag_private.staff_can('volunteers.assign',p_kind,p_scope) or p_data->'confirm' is distinct from 'true'::jsonb or exists(select 1 from jsonb_object_keys(p_data) x(k) where x.k not in ('id','revision','assignment','assigned_day','assigned_shift','hours','confirm')) then raise exception 'Access denied' using errcode='42501';end if;
 rid:=(p_data->>'id')::uuid;rev:=(p_data->>'revision')::bigint;
 perform 1 from hag_private.gm_volunteer_campaigns where event_id=p_scope for update;
 if not hag_private.staff_can('volunteers.assign',p_kind,p_scope) then raise exception 'Access denied' using errcode='42501';end if;
 select * into v from hag_private.gm_volunteers where id=rid and event_id=p_scope for update;
 if v.id is null or v.status<>'confirmed' or v.revision is distinct from rev then raise exception 'Volunteer changed or not confirmed' using errcode='40001';end if;
 if length(btrim(coalesce(p_data->>'assignment',''))) not between 1 and 150 or coalesce(p_data->>'assigned_day','') not in ('saturday','sunday','both') or coalesce(p_data->>'assigned_shift','') not in ('morning','afternoon','flexible') or (p_data->>'hours')::numeric is null or (p_data->>'hours')::numeric not between 0 and 48 then raise exception 'Invalid assignment' using errcode='22023';end if;
 update hag_private.gm_volunteers set assignment=btrim(p_data->>'assignment'),assigned_day=p_data->>'assigned_day',assigned_shift=p_data->>'assigned_shift',hours=(p_data->>'hours')::numeric,revision=revision+1 where id=rid and event_id=p_scope returning jsonb_build_object('id',id,'assignment',assignment,'assigned_day',assigned_day,'assigned_shift',assigned_shift,'hours',hours,'revision',revision) into after_row;
 insert into hag_private.gm_volunteer_audit(event_id,actor,action,record_id,old_revision,new_revision) values(p_scope,u,'staff-assignment',rid,rev,rev+1);
 perform hag_private.staff_log(u,'volunteer-assignment',rid,jsonb_build_object('id',rid,'assignment',v.assignment,'assigned_day',v.assigned_day,'assigned_shift',v.assigned_shift,'hours',v.hours,'revision',rev),after_row);
 return jsonb_build_object('ok',true,'record',after_row);
 elsif p_action='volunteers' then
 if not hag_private.staff_can('volunteers.view',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'pending',(select count(*) from hag_private.gm_volunteers where event_id=p_scope and status='pending'),'confirmed',(select coalesce(sum(group_size),0) from hag_private.gm_volunteers where event_id=p_scope and status='confirmed'),'hours',(select coalesce(sum(hours),0) from hag_private.gm_volunteers where event_id=p_scope and status='confirmed'));
 elsif p_action='operations' then
 if not hag_private.staff_can('operations.view',p_kind,p_scope) or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'tasks',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'title',title,'category',category,'state',state,'priority',priority,'due_on',due_on,'revision',revision) order by due_on,id),'[]') from hag_private.gm_event_tasks where event_id=p_scope));
 elsif p_action='task-progress' then
 if not hag_private.staff_can('operations.edit',p_kind,p_scope) or p_data->'confirm' is distinct from 'true'::jsonb or exists(select 1 from jsonb_object_keys(p_data) x(k) where x.k not in ('id','revision','state','confirm')) then raise exception 'Access denied' using errcode='42501';end if;
 rid:=(p_data->>'id')::uuid;rev:=(p_data->>'revision')::bigint;new_state:=p_data->>'state';
 if new_state is null or new_state not in ('todo','in-progress','blocked','complete') then raise exception 'Only progress changes permitted' using errcode='22023';end if;
 -- Existing operations share this event lock; no title/vendor/financial changes or cancellation allowed.
 perform 1 from hag_private.gm_events where id=p_scope for update;
 if not hag_private.staff_can('operations.edit',p_kind,p_scope) then raise exception 'Access denied' using errcode='42501';end if;
 select * into task from hag_private.gm_event_tasks where id=rid and event_id=p_scope for update;
 if task.id is null or task.state='cancelled' or task.revision is distinct from rev then raise exception 'Task changed or unavailable' using errcode='40001';end if;
 update hag_private.gm_event_tasks set state=new_state,completed_on=case when new_state='complete' then (clock_timestamp() at time zone 'America/Chicago')::date else null end,revision=revision+1 where id=rid and event_id=p_scope returning to_jsonb(gm_event_tasks.*) into after_row;
 insert into hag_private.gm_operations_audit(event_id,actor,action,record_id,before_record,after_record) values(p_scope,u,'staff-task-progress',rid,to_jsonb(task),after_row);
 perform hag_private.staff_log(u,'task-progress',rid,to_jsonb(task),after_row);
 return jsonb_build_object('ok',true,'record',after_row);
 elsif p_action='grants' then
 if hag_private.staff_identity(true) is null or p_data<>'{}' then raise exception 'Access denied' using errcode='42501';end if;
 return jsonb_build_object('ok',true,'grants',(select coalesce(jsonb_agg(g||jsonb_build_object('scope_label',case g->>'scope_kind' when 'organization' then 'Organization' when 'event' then (select label from hag_private.gm_events where id=(g->>'scope_id')::uuid) else (select label from hag_private.staff_teams where id=(g->>'scope_id')::uuid) end)),'[]') from hag_private.staff_accounts a cross join lateral jsonb_array_elements(a.grants) g where a.user_id=u and hag_private.staff_can(g->>'capability',g->>'scope_kind',(g->>'scope_id')::uuid)));
 end if;
 if not hag_private.staff_can('work.view',p_kind,p_scope) then raise exception 'Access denied' using errcode='42501';end if;
 if p_action='list' and p_data='{}' then return jsonb_build_object('ok',true,'items',(select coalesce(jsonb_agg(to_jsonb(x) order by updated_at desc,id),'[]') from hag_private.staff_work_items x where scope_kind=p_kind and scope_id=p_scope and state<>'archived'));end if;
 if p_data->'confirm' is distinct from 'true'::jsonb then raise exception 'Confirmation required' using errcode='22023';end if;
 rid:=(p_data->>'id')::uuid;rev:=(p_data->>'revision')::bigint;if rid is null then raise exception 'Record required' using errcode='22023';end if;
 select * into w from hag_private.staff_work_items where id=rid and scope_kind=p_kind and scope_id=p_scope for update;
 if p_action='save' then
 if not hag_private.staff_can('work.edit',p_kind,p_scope) then raise exception 'Access denied' using errcode='42501';end if;
 new_state:=p_data->>'state';
 if new_state is null or new_state not in ('todo','in-progress','complete') or length(btrim(coalesce(p_data->>'title',''))) not between 1 and 150 or length(coalesce(p_data->>'note',''))>1000 then raise exception 'Invalid record' using errcode='22023';end if;
 if w.id is null and rev=0 then insert into hag_private.staff_work_items(id,scope_kind,scope_id,title,note,state,created_by) values(rid,p_kind,p_scope,btrim(p_data->>'title'),coalesce(p_data->>'note',''),new_state,u) returning to_jsonb(staff_work_items.*) into after_row;
 elsif w.id is not null and w.state<>'archived' and w.revision=rev then update hag_private.staff_work_items set title=btrim(p_data->>'title'),note=coalesce(p_data->>'note',''),state=new_state,revision=revision+1,updated_at=clock_timestamp() where id=rid returning to_jsonb(staff_work_items.*) into after_row;
 else raise exception 'Record changed or unavailable' using errcode='40001';end if;
 perform hag_private.staff_log(u,'work-save',rid,case when w.id is null then null else to_jsonb(w) end,after_row);
 elsif p_action='request-removal' then
 if not hag_private.staff_can('work.request-removal',p_kind,p_scope) then raise exception 'Access denied' using errcode='42501';end if;
 if w.id is null or w.state='archived' or w.revision is distinct from rev or length(btrim(coalesce(p_data->>'reason',''))) not between 1 and 500 then raise exception 'Record changed or reason missing' using errcode='40001';end if;
 insert into hag_private.staff_removal_requests(id,target_id,target_revision,requester,reason) values(gen_random_uuid(),rid,rev,u,btrim(p_data->>'reason')) returning to_jsonb(staff_removal_requests.*) into after_row;
 perform hag_private.staff_log(u,'request-removal',rid,null,after_row);
 else raise exception 'Unsupported workspace action' using errcode='22023';end if;
 return jsonb_build_object('ok',true,'record',after_row);
end$$;
create function public.hag_staff_self(p_action text,p_data jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.staff_self(p_action,p_data)$$;
create function public.hag_staff_owner(p_action text,p_data jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.staff_owner(p_action,p_data)$$;
create function public.hag_staff_workspace(p_action text,p_kind text,p_scope uuid,p_data jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.staff_workspace(p_action,p_kind,p_scope,p_data)$$;
do $$declare signature text;r record;begin
 foreach signature in array array['hag_private.staff_identity(boolean)','hag_private.staff_master()','hag_private.staff_reserved_identity(uuid)','hag_private.staff_grants_valid(jsonb)','hag_private.staff_can(text,text,uuid)','hag_private.staff_log(uuid,text,uuid,jsonb,jsonb)','hag_private.staff_self(text,jsonb)','hag_private.staff_owner(text,jsonb)','hag_private.staff_workspace(text,text,uuid,jsonb)','public.hag_staff_self(text,jsonb)','public.hag_staff_owner(text,jsonb)','public.hag_staff_workspace(text,text,uuid,jsonb)'] loop
 execute 'revoke all on function '||signature||' from public,anon,authenticated,service_role';
 for r in select rolname from pg_roles where left(rolname,4)='hag_' loop execute format('revoke all on function %s from %I',signature,r.rolname);end loop;
 end loop;
end$$;
grant execute on function hag_private.staff_self(text,jsonb),hag_private.staff_owner(text,jsonb),hag_private.staff_workspace(text,text,uuid,jsonb),public.hag_staff_self(text,jsonb),public.hag_staff_owner(text,jsonb),public.hag_staff_workspace(text,text,uuid,jsonb) to authenticated;
commit;
