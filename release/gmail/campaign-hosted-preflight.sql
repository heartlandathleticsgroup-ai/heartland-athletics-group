-- Read-only against the installed disabled SMS baseline; no subscriber data read.
begin read only;
do $pre$
begin
 if to_regprocedure('hag_private.sport_approved_review_eligible(uuid,uuid)') is null or to_regprocedure('hag_private.sms_reserve_ack_segments(uuid)') is null or to_regprocedure('hag_private.subscription_new_token(uuid,text,uuid[])') is null or to_regprocedure('hag_private.sms_receive_receipt(text,text,text,text)') is null or to_regclass('hag_private.subscription_email_quota') is null then raise exception 'Campaign dependency missing';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='hag_private' and c.relname like 'campaign_%') or exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='hag_private' and p.proname like 'campaign_%') then raise exception 'Campaign release collision';end if;
 if exists(select 1 from hag_private.hag_subscriptions) or exists(select 1 from hag_private.subscription_email_outbox) then raise exception 'Nonempty baseline requires separate review';end if;
end $pre$;
select 'PASS: compatible disabled campaign increment baseline' as result;
rollback;
