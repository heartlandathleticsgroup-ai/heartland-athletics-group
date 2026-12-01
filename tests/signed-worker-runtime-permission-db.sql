-- Disposable database only. No production data, scheduler, or provider traffic.
begin;
do $qa$
declare n uuid:=gen_random_uuid(); g bigint; stamp bigint:=floor(extract(epoch from clock_timestamp()))::bigint;
begin
 if not has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_consume(uuid,bigint)','execute')
 or has_function_privilege('hag_gmail_dispatch','hag_private.gmail_worker_sign(text,bigint,uuid)','execute')
 or has_table_privilege('hag_gmail_dispatch','hag_private.gmail_worker_nonces','select,insert,update,delete')
 then raise exception 'Unexpected dispatch capability';end if;
 execute 'set local role hag_gmail_dispatch';
 if hag_private.gmail_worker_consume(n,stamp) then raise exception 'Disabled dispatch accepted';end if;
 execute 'reset role';
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'fixture-encrypted','fixture') then raise exception 'Fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 execute 'set local role hag_gmail_release_operator';
 if not hag_private.gmail_record_sender_review(g,'no-reply@heartlandathleticsgroup.com','fixture-review',true,true,true,true,true,true,true)
 or not hag_private.gmail_enable_reviewed(g) then raise exception 'Fixture enable';end if;
 execute 'reset role';
 execute 'set local role hag_gmail_dispatch';
 if hag_private.gmail_worker_consume(n,stamp-61)
 or not hag_private.gmail_worker_consume(n,stamp)
 or hag_private.gmail_worker_consume(n,stamp)
 then raise exception 'Restricted worker freshness or replay failure';end if;
 execute 'reset role';
 if (select count(*) from hag_private.gmail_worker_nonces where nonce=n)<>1 then raise exception 'Expected one durable nonce';end if;
end $qa$;
rollback;
select 'PASS: welcome worker exact dispatch grant, no signer/ledger/activation access, disabled denial, expiry and one-use nonce' as result;
