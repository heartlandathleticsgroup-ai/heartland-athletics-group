begin;
do $qa$
declare n uuid:=gen_random_uuid(); g bigint; stamp bigint:=floor(extract(epoch from clock_timestamp()))::bigint;
begin
 if hag_private.gmail_worker_sign(repeat('0123456789abcdef',4),1795839000,'00000000-0000-4000-8000-000000000001') is distinct from 'fb18ee9cf34ec6d998e30bcd50e659f55d183d6c175d3f3b87f6745c0bc49f56' then raise exception 'scheduler cross-language signature mismatch';end if;
 if has_function_privilege('anon','hag_private.gmail_worker_consume(uuid,bigint)','execute') or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute') then raise exception 'worker grants premature';end if;
 if hag_private.gmail_worker_consume(n,stamp) then raise exception 'disabled worker accepted';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true) or not hag_private.gmail_enable_reviewed(g) then raise exception 'fixture enable';end if;
 execute 'reset role';
 if hag_private.gmail_worker_consume(n,stamp-61) or not hag_private.gmail_worker_consume(n,stamp) or hag_private.gmail_worker_consume(n,stamp) then raise exception 'worker nonce expiry or replay';end if;
end $qa$;
rollback;
select 'PASS: disabled delivery gate, expiry and durable scheduler nonce replay rejection' as result;

-- All four scheduler domains use independent key slots and fixed destinations.
-- Known answers generated independently from the existing JS worker contracts.
begin;
do $qa$
declare k text:=repeat('0123456789abcdef',4); n uuid:='00000000-0000-4000-8000-000000000001'; stamp bigint:=1795839000; r record; envelope jsonb; recent uuid:=gen_random_uuid();
begin
 for r in select * from (values
 ('welcome','hag-gmail-worker','fb18ee9cf34ec6d998e30bcd50e659f55d183d6c175d3f3b87f6745c0bc49f56'),
 ('ack','hag-sms-worker','5f1ee81a2bf96e044d1dbc89fbf2823288a3e0cb3585529b7e511cfcad08ee57'),
 ('campaign-email','hag-campaign-email','451a4cc0d8dd4a5793a79db490041ce81024085a625c8f1e92a89940c32ce551'),
 ('campaign-sms','hag-campaign-sms','79a627370592d8d109e80b1468e85cbc0a1caf8b2fce8763b9171dc4bd158ed9')
 ) as v(lane,route,signature) loop
  envelope:=hag_private.delivery_scheduler_envelope(r.lane,k,stamp,n);
  if envelope is distinct from jsonb_build_object('url','https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/'||r.route,'method','POST','headers',jsonb_build_object('Content-Type','application/json','x-hag-timestamp',stamp::text,'x-hag-nonce',n::text,'x-hag-signature',r.signature),'body','{}'::jsonb) then raise exception 'Scheduler domain mismatch: %',r.lane;end if;
 end loop;
 if hag_private.delivery_scheduler_envelope('https://example.invalid',k,stamp,n) is not null
 or hag_private.delivery_scheduler_envelope('welcome',repeat('a',64),stamp,n) is not null
 or hag_private.delivery_scheduler_envelope('welcome',k,stamp,'00000000-0000-0000-0000-000000000001') is not null
 or hag_private.delivery_scheduler_envelope('welcome',k,1,n) is not null then raise exception 'Invalid scheduler input accepted';end if;
 if exists(select 1 from pg_roles where rolname in ('anon','authenticated','service_role','hag_gmail_dispatch','hag_gmail_control','hag_subscription_runtime','hag_campaign_email','hag_campaign_sms','hag_sms_dispatch')
 and (has_function_privilege(oid,'hag_private.delivery_scheduler_envelope(text,text,bigint,uuid)','execute') or has_function_privilege(oid,'hag_private.delivery_scheduler_nonce_cleanup()','execute'))) then raise exception 'Unexpected scheduler grant';end if;
 insert into hag_private.gmail_worker_nonces(nonce,issued_at,consumed_at) select gen_random_uuid(),clock_timestamp()-interval '25 hours',clock_timestamp()-interval '25 hours' from generate_series(1,201);
 insert into hag_private.gmail_worker_nonces(nonce,issued_at) values(recent,clock_timestamp()-interval '25 hours');
 insert into hag_private.campaign_worker_nonces(channel,nonce,issued_at) select 'email',gen_random_uuid(),clock_timestamp()-interval '25 hours' from generate_series(1,201);
 insert into hag_private.campaign_worker_nonces(channel,nonce,issued_at) values('sms',recent,clock_timestamp());
 if hag_private.delivery_scheduler_nonce_cleanup() is distinct from '{"welcome":200,"campaign":200}'::jsonb then raise exception 'Cleanup batch exceeded or wrong';end if;
 if hag_private.delivery_scheduler_nonce_cleanup() is distinct from '{"welcome":1,"campaign":1}'::jsonb then raise exception 'Cleanup remainder mismatch';end if;
 if hag_private.delivery_scheduler_nonce_cleanup() is distinct from '{"welcome":0,"campaign":0}'::jsonb then raise exception 'Cleanup not idempotent';end if;
 if not exists(select 1 from hag_private.gmail_worker_nonces where nonce=recent) or not exists(select 1 from hag_private.campaign_worker_nonces where nonce=recent) then raise exception 'Recent replay fence removed';end if;
end $qa$;
rollback;
select 'PASS: fixed scheduler envelopes, four signature vectors, owner-only permissions, bounded replay-ledger cleanup' as result;
