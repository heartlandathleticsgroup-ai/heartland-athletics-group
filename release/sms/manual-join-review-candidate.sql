-- Narrow owner-adjudication route. No enrollment, transport, quota or provider changes.
-- Only the exact invalid-JOIN review can be resolved; STOP and all withdrawn consent remain.
begin;
set local lock_timeout='2s';
create table hag_private.sms_invalid_join_review_audit(
 message_sid text primary key references hag_private.sms_review_queue(message_sid),
 method_id uuid not null references hag_private.hag_contact_methods(id),
 suppression_id uuid not null references hag_private.hag_suppressions(id),
 actor uuid not null, revision bigint not null, original_review_at timestamptz not null,
 blocked_at timestamptz not null,unblocked_at timestamptz not null,
 decision text not null check(decision='invalid-join-not-opt-out'),
 decided_at timestamptz not null default clock_timestamp()
);
alter table hag_private.sms_invalid_join_review_audit enable row level security;
alter table hag_private.sms_invalid_join_review_audit force row level security;
revoke all on hag_private.sms_invalid_join_review_audit from public,anon,authenticated,service_role;
create function hag_private.sms_invalid_join_review(p_action text,p_ref text,p_created timestamptz,p_revision bigint,p_confirm boolean)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' as $review$
declare proof jsonb; actor uuid; dest text; ref text; r record;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated' or auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 proof:=hag_private.gmail_admin_proof();
 if proof is null or proof->>'actor' is distinct from auth.uid()::text then raise exception 'Fresh administrator verification required' using errcode='42501';end if;
 actor:=auth.uid();
 if not coalesce((p_action='inspect' and p_ref is null and p_created is null and p_revision is null and p_confirm=false) or (p_action='resolve' and p_ref ~ '^SM[0-9A-Fa-f]{32}$' and p_created is not null and p_revision>0 and p_confirm=true),false) then raise exception 'Invalid confirmed review request' using errcode='22023';end if;
 -- Review is deliberately unavailable during operational SMS enrollment/sending.
 perform 1 from hag_private.sms_cycle_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_enrollment_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_release_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_practical_gate where singleton and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_fixed_rpc_gate where singleton and not intake_enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.campaign_channel_gate where channel='sms' and not enabled for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_budget_limits where singleton and daily_segments=0 and monthly_segments=0 for share;if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') for share;
 if exists(select 1 from hag_private.sms_native_machine_lanes where lane in ('ack','campaign') and enabled) then return jsonb_build_object('ok',false,'reason','hold');end if;
 -- Deliberately one exact outstanding review; this is not a generic suppression editor.
 if (select count(*) from hag_private.sms_review_queue where resolved_at is null)<>1 then return jsonb_build_object('ok',false,'reason','hold');end if;
 select q.message_sid,e.destination into ref,dest from hag_private.sms_review_queue q join hag_private.sms_provider_events e on e.message_sid=q.message_sid where q.resolved_at is null and q.redacted_at is null and q.reply_text='Invalid JOIN format (code withheld)' and e.kind='review';
 if ref is null or dest is null or (p_action='resolve' and ref is distinct from p_ref) then return jsonb_build_object('ok',false,'reason','hold');end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||dest,0));
 select q.created_at,m.id as method_id,p.revision,s.id as suppression_id,b.blocked_at,b.provider_unblocked_at
 into r from hag_private.sms_review_queue q join hag_private.sms_provider_events e on e.message_sid=q.message_sid
 join hag_private.hag_contact_methods m on m.channel='sms' and m.destination=e.destination
 join hag_private.sport_preferences p on p.method_id=m.id and p.channel='sms'
 join hag_private.hag_suppressions s on s.contact_method_id=m.id and s.reason='manual' and s.active
 join hag_private.sms_provider_blocks b on b.destination=m.destination
 where q.message_sid=ref and e.destination=dest and e.kind='review' and q.resolved_at is null and q.redacted_at is null and q.reply_text='Invalid JOIN format (code withheld)'
 and abs(extract(epoch from s.created_at-q.created_at))<=2
 and p.status='withdrawn' and b.blocked_at>q.created_at and b.provider_unblocked_at>b.blocked_at and b.provider_unblocked_at<=clock_timestamp()
 and exists(select 1 from hag_private.sms_provider_events z where z.destination=dest and z.kind='stop' and z.received_at>q.created_at and abs(extract(epoch from z.received_at-b.blocked_at))<=2)
 and exists(select 1 from hag_private.sms_provider_events z where z.destination=dest and z.kind='start' and abs(extract(epoch from z.received_at-b.provider_unblocked_at))<=2)
 and (select count(*) from hag_private.sms_provider_events z where z.destination=dest and z.kind='review')=1
 and (select count(*) from hag_private.hag_suppressions z where z.contact_method_id=m.id and z.active)=2
 and exists(select 1 from hag_private.hag_suppressions z where z.contact_method_id=m.id and z.reason='stop' and z.active)
 and exists(select 1 from hag_private.hag_subscriptions z where z.contact_method_id=m.id and z.channel='sms' and z.status='withdrawn')
 and not exists(select 1 from hag_private.hag_subscriptions z where z.contact_method_id=m.id and z.status<>'withdrawn')
 and not exists(select 1 from hag_private.sms_join_pending z where z.destination=dest)
 and not exists(select 1 from hag_private.sms_confirmation_outbox z where z.method_id=m.id and z.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.sms_cycle_ack z where z.method_id=m.id and z.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.campaign_delivery_queue z where z.method_id=m.id and z.channel='sms' and z.state in ('queued','reserved','started','held'))
 and not exists(select 1 from hag_private.sms_invalid_join_review_audit z where z.message_sid=ref)
 for update of q,m,p,s,b;
 if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 if p_action='inspect' then return jsonb_build_object('ok',true,'action','inspect','reference',ref,'created',r.created_at,'revision',r.revision,'last4',right(dest,4),'classification','Invalid JOIN format (code withheld)','stopRetained',true,'withdrawn',true);end if;
 if p_created is distinct from r.created_at or p_revision is distinct from r.revision then return jsonb_build_object('ok',false,'reason','hold');end if;
 -- Recheck under locks. Never alter STOP, provider block, subscription, preference, queue, quota or any operational gate.
 perform 1 from hag_private.hag_suppressions where contact_method_id=r.method_id and reason='stop' and active for update;
 if not found then return jsonb_build_object('ok',false,'reason','hold');end if;
 update hag_private.hag_suppressions set active=false where id=r.suppression_id and contact_method_id=r.method_id and reason='manual' and active;
 if not found then raise exception 'Review changed';end if;
 update hag_private.sms_review_queue set resolved_at=clock_timestamp() where message_sid=ref and resolved_at is null;
 if not found then raise exception 'Review changed';end if;
 insert into hag_private.sms_invalid_join_review_audit(message_sid,method_id,suppression_id,actor,revision,original_review_at,blocked_at,unblocked_at,decision)
 values(ref,r.method_id,r.suppression_id,actor,r.revision,r.created_at,r.blocked_at,r.provider_unblocked_at,'invalid-join-not-opt-out');
 return jsonb_build_object('ok',true,'action','resolve','stopRetained',true,'withdrawn',true);
end$review$;
revoke all on function hag_private.sms_invalid_join_review(text,text,timestamptz,bigint,boolean) from public,anon,authenticated,service_role;
create function public.hag_sms_invalid_join_review(p_action text,p_ref text default null,p_created timestamptz default null,p_revision bigint default null,p_confirm boolean default false)
returns jsonb language sql security invoker set search_path='' as $$select hag_private.sms_invalid_join_review(p_action,p_ref,p_created,p_revision,p_confirm)$$;
revoke all on function public.hag_sms_invalid_join_review(text,text,timestamptz,bigint,boolean) from public,anon,authenticated,service_role;
-- Deliberately no grant by this candidate. A separately reviewed administrator-only admission is required.
commit;
