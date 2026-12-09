-- Review only: replaces runtime-identities-candidate.sql for hosted install.
-- No SQL login roles, no reused SMS identity, no accounts or enabled lanes.
begin;
create table hag_private.native_inquiry_wake_slot(singleton boolean primary key check(singleton),issued_at timestamptz not null,consumed_at timestamptz);
alter table hag_private.native_inquiry_wake_slot enable row level security;
alter table hag_private.native_inquiry_wake_slot force row level security;
revoke all on hag_private.native_inquiry_wake_slot from public,anon,authenticated,service_role;
-- Owner/scheduler only: one short-lived wake; no public worker can issue one.
create function hag_private.native_inquiry_issue_wake() returns boolean language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;
 if not found or not exists(select 1 from hag_private.native_inquiry_notification n join hag_private.hag_inquiries i on i.id=n.inquiry_id where n.state='queued' and n.created_at>clock_timestamp()-interval '24 hours' and hag_private.native_inquiry_scope_allows(i.request_id,i.contact_email)) then return false;end if;
 insert into hag_private.native_inquiry_wake_slot values(true,clock_timestamp(),null)
 on conflict(singleton) do update set issued_at=excluded.issued_at,consumed_at=null where hag_private.native_inquiry_wake_slot.issued_at<=clock_timestamp()-interval '60 seconds';
 return found;
end$$;
revoke all on function hag_private.native_inquiry_issue_wake() from public,anon,authenticated,service_role;

create table hag_private.native_inquiry_machine_lanes(lane text primary key check(lane in ('ingress','worker','broker')),user_id uuid not null unique references auth.users(id) on delete cascade,enabled boolean not null default false);
create table hag_private.native_inquiry_machine_nonces(lane text not null references hag_private.native_inquiry_machine_lanes(lane) on delete cascade,nonce uuid not null,expires_at timestamptz not null,primary key(lane,nonce));
alter table hag_private.native_inquiry_machine_lanes enable row level security;
alter table hag_private.native_inquiry_machine_lanes force row level security;
alter table hag_private.native_inquiry_machine_nonces enable row level security;
alter table hag_private.native_inquiry_machine_nonces force row level security;
revoke all on hag_private.native_inquiry_machine_lanes,hag_private.native_inquiry_machine_nonces from public,anon,authenticated,service_role;
create function hag_private.native_inquiry_machine_call(p_lane text,p_op text,p_nonce uuid,p_epoch bigint,p_args jsonb)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $rpc$
declare uid uuid:=auth.uid(); sid text:=auth.jwt()->>'session_id'; t timestamptz; expected integer; i integer;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or uid is null or sid is null or sid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
 or p_nonce is null or p_nonce::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
 or p_epoch is null or p_epoch not between 1000000000 and 9999999999 or p_args is null or jsonb_typeof(p_args)<>'array' or octet_length(p_args::text)>24000 then return null;end if;
 expected:=case when p_lane='ingress' and p_op='admit' then 7 when p_lane='worker' and p_op='claim' then 0 when p_lane='worker' and p_op in ('authorize','finish') then 2 when p_lane='broker' and p_op='broker' then 2 else -1 end;
 if expected<0 or jsonb_array_length(p_args)<>expected then return null;end if;
 if expected>0 then for i in 0..expected-1 loop
 if not (jsonb_typeof(p_args->i)='string' or (p_op='admit' and i=3 and jsonb_typeof(p_args->i)='null') or (p_op in ('authorize','broker') and i=1 and jsonb_typeof(p_args->i)='number' and (p_args->>i) ~ '^[0-9]{1,16}$')) then return null;end if;
 end loop;end if;
 t:=to_timestamp(p_epoch);if t<clock_timestamp()-interval '30 seconds' or t>clock_timestamp()+interval '5 seconds' then return null;end if;
 perform 1 from hag_private.native_inquiry_machine_lanes where lane=p_lane and user_id=uid and enabled for update;if not found then return null;end if;
 if exists(select 1 from hag_private.hag_staff where user_id=uid) then return null;end if;
 if not exists(select 1 from auth.users u join auth.sessions s on s.user_id=u.id where u.id=uid and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now()) and s.id=sid::uuid and (s.not_after is null or s.not_after>now())) then return null;end if;
 if p_op='admit' and not exists(select 1 from hag_private.native_inquiry_gate where singleton and enabled) then return null;end if;
 if p_op in ('claim','broker','authorize') and not exists(select 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled) then return null;end if;
 if p_op='claim' and not exists(select 1 from hag_private.native_inquiry_wake_slot where singleton and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds') then return null;end if;
 delete from hag_private.native_inquiry_machine_nonces where lane=p_lane and expires_at<=clock_timestamp();
 if (select count(*) from hag_private.native_inquiry_machine_nonces where lane=p_lane)>=500 then return null;end if;
 insert into hag_private.native_inquiry_machine_nonces values(p_lane,p_nonce,t+interval '40 seconds') on conflict do nothing;if not found then return null;end if;
 case p_op
 when 'admit' then return to_jsonb(hag_private.native_inquiry_admit((p_args->>0)::uuid,p_args->>1,p_args->>2,p_args->>3,p_args->>4,p_args->>5,p_args->>6));
 when 'claim' then
  perform 1 from hag_private.native_inquiry_dispatch_gate where singleton and enabled for update;if not found then return null;end if;
  update hag_private.native_inquiry_wake_slot set consumed_at=clock_timestamp() where singleton and consumed_at is null and issued_at>clock_timestamp()-interval '45 seconds';if not found then return null;end if;
  return hag_private.native_inquiry_claim();
 when 'broker' then return hag_private.native_inquiry_broker((p_args->>0)::uuid,(p_args->>1)::bigint);
 when 'authorize' then return to_jsonb(hag_private.native_inquiry_authorize((p_args->>0)::uuid,(p_args->>1)::bigint));
 when 'finish' then return to_jsonb(hag_private.native_inquiry_finish((p_args->>0)::uuid,p_args->>1));
 else return null;end case;
exception when invalid_text_representation or numeric_value_out_of_range then return null;
end$rpc$;
create function public.hag_native_inquiry_machine(p_lane text,p_op text,p_nonce uuid,p_epoch bigint,p_args jsonb) returns jsonb language sql security invoker set search_path='' as $$select hag_private.native_inquiry_machine_call(p_lane,p_op,p_nonce,p_epoch,p_args)$$;
revoke all on function hag_private.native_inquiry_machine_call(text,text,uuid,bigint,jsonb),public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb) from public,anon,authenticated,service_role;
grant execute on function hag_private.native_inquiry_machine_call(text,text,uuid,bigint,jsonb),public.hag_native_inquiry_machine(text,text,uuid,bigint,jsonb) to authenticated;
grant execute on function hag_private.native_inquiry_admin_lookup(uuid),public.hag_native_inquiry_lookup(uuid) to authenticated;
commit;
