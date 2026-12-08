\set ON_ERROR_STOP on
do $test$
declare c uuid;t uuid; reviewer uuid:='00000000-0000-4000-8000-000000000211'; h timestamptz; cv uuid:=gen_random_uuid();
begin
 select cycle_id into c from hag_private.sms_cycle_ack;
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10;
 if not hag_private.sms_carrier_review_lease(reviewer,'synthetic local review',clock_timestamp(),clock_timestamp()+interval '4 minutes') then raise exception 'synthetic lease failed';end if;
 t:=hag_private.sms_cycle_claim(c);
 if t is null or not hag_private.sms_cycle_start(t) then raise exception 'start fixture failed';end if;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'health lease alone authorized handoff';end if;
 select reviewed_at into h from hag_private.sms_carrier_health;
 insert into hag_private.sms_coverage_review(id,reviewer,evidence_digest,observed_at,covered_through,health_reviewed_at)
 values(cv,reviewer,repeat('a',64),clock_timestamp(),clock_timestamp()-interval '1 second',h);
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'missing payload review authorized';end if;
 insert into hag_private.sms_transport_payload_review(lane,ticket,method_id,payload_digest,reviewer,expires_at)
 select 'cycle',t,method_id,repeat('b',64),reviewer,clock_timestamp()+interval '1 minute' from hag_private.sms_cycle_ack where ticket=t;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('c',64)) then raise exception 'wrong payload digest accepted';end if;
 update hag_private.sms_budget_limits set daily_segments=0;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'withdrawn quota accepted';end if;
 update hag_private.sms_budget_limits set daily_segments=10;
 if hag_private.sms_transport_consume('cycle',t,'+12025550142',repeat('b',64)) or hag_private.sms_transport_consume('legacy',t,'+12025550141',repeat('b',64)) or hag_private.sms_transport_consume('campaign',t,'+12025550141',repeat('b',64)) then raise exception 'wrong ticket lane or destination allowed';end if;
 update hag_private.sms_coverage_review set covered_through=clock_timestamp()-interval '31 seconds';
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'stale coverage authorized';end if;
 update hag_private.sms_coverage_review set covered_through=clock_timestamp()-interval '1 second';
 update hag_private.sms_carrier_health set healthy_until=clock_timestamp()+interval '2 seconds';
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'short lease authorized';end if;
 update hag_private.sms_carrier_health set healthy_until=clock_timestamp()+interval '3 minutes';
 if not hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'synthetic handoff denied';end if;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'duplicate handoff accepted';end if;
 if (select count(*) from hag_private.sms_transport_handoffs)<>1 then raise exception 'handoff ledger mismatch';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('8',32),'+12025550141','stop',null,null) then raise exception 'STOP failed';end if;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',repeat('b',64)) then raise exception 'STOP ignored';end if;
 if has_function_privilege('hag_sms_dispatch','hag_private.sms_transport_consume(text,uuid,text,text)','EXECUTE') or has_table_privilege('hag_sms_dispatch','hag_private.sms_coverage_review','INSERT') then raise exception 'premature transport privilege';end if;
end$test$;
rollback;
\echo PASS: independent coverage required beyond health lease, stale and short lease denial, wrong lane/destination denial, single-use handoff, no grants
