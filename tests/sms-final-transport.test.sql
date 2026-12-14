\set ON_ERROR_STOP on
do $test$
declare c uuid;t uuid; reviewer uuid:='00000000-0000-4000-8000-000000000211'; h timestamptz; cv uuid:=gen_random_uuid(); m uuid; lt uuid:=gen_random_uuid(); ct uuid; draft_id uuid:=gen_random_uuid(); plan_id uuid:=gen_random_uuid(); d date; mon date; cycle_body text:='Synthetic cycle acknowledgment'; legacy_body text:='Synthetic legacy acknowledgment'; campaign_body text:='Heartland Athletics Group: Fixture Reply STOP to opt out. HELP for help.'; cycle_hash text; legacy_hash text; campaign_hash text;
begin
 cycle_hash:=encode(extensions.digest(jsonb_build_array('sms','+12025550141',null::text,cycle_body)::text,'sha256'),'hex');
 legacy_hash:=encode(extensions.digest(jsonb_build_array('sms','+12025550141',null::text,legacy_body)::text,'sha256'),'hex');
 campaign_hash:=encode(extensions.digest(jsonb_build_array('sms','+12025550141',null::text,campaign_body)::text,'sha256'),'hex');
 select cycle_id into c from hag_private.sms_cycle_ack;
 update hag_private.sms_release_gate set enabled=true;
 update hag_private.sms_budget_limits set daily_segments=10,monthly_segments=10;
 if not hag_private.sms_carrier_review_lease(reviewer,'synthetic local review',clock_timestamp(),clock_timestamp()+interval '4 minutes') then raise exception 'synthetic lease failed';end if;
 t:=hag_private.sms_cycle_claim(c);
 if t is null or not hag_private.sms_cycle_start(t) then raise exception 'start fixture failed';end if;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'health lease alone authorized handoff';end if;
 select reviewed_at into h from hag_private.sms_carrier_health;
 insert into hag_private.sms_coverage_review(id,reviewer,evidence_digest,observed_at,covered_through,health_reviewed_at)
 values(cv,reviewer,repeat('a',64),clock_timestamp(),clock_timestamp()-interval '1 second',h);
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'missing payload review authorized';end if;
 insert into hag_private.sms_transport_payload_review(lane,ticket,method_id,payload_digest,reviewer,expires_at)
 select 'cycle',t,method_id,cycle_hash,reviewer,clock_timestamp()+interval '1 minute' from hag_private.sms_cycle_ack where ticket=t;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141','changed fixture payload') then raise exception 'wrong payload digest accepted';end if;
 update hag_private.sms_budget_limits set daily_segments=0;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'withdrawn quota accepted';end if;
 update hag_private.sms_budget_limits set daily_segments=1;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'reduced aggregate quota accepted';end if;
 update hag_private.sms_budget_limits set daily_segments=10;
 if hag_private.sms_transport_consume('cycle',t,'+12025550142',cycle_body) or hag_private.sms_transport_consume('legacy',t,'+12025550141',cycle_body) or hag_private.sms_transport_consume('campaign',t,'+12025550141',cycle_body) then raise exception 'wrong ticket lane or destination allowed';end if;
 update hag_private.sms_coverage_review set covered_through=clock_timestamp()-interval '31 seconds';
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'stale coverage authorized';end if;
 update hag_private.sms_coverage_review set covered_through=clock_timestamp()-interval '1 second';
 update hag_private.sms_carrier_health set healthy_until=clock_timestamp()+interval '2 seconds';
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'short lease authorized';end if;
 update hag_private.sms_carrier_health set healthy_until=clock_timestamp()+interval '3 minutes';
 if not hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'synthetic handoff denied';end if;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'duplicate handoff accepted';end if;
 if (select count(*) from hag_private.sms_transport_handoffs)<>1 then raise exception 'handoff ledger mismatch';end if;
 -- Exercise the legacy and campaign branch with purely synthetic started rows.
 -- The entire test transaction rolls back, including the fixture legacy rewrite.
 select method_id into m from hag_private.sms_cycle_ack where ticket=t;
 d:=(clock_timestamp() at time zone 'America/Chicago')::date;mon:=date_trunc('month',d::timestamp)::date;
 update hag_private.sms_confirmation_outbox set state='reserved',provider_sid=null,ticket=lt,started_at=clock_timestamp(),reserved_at=clock_timestamp(),expires_at=clock_timestamp()+interval '1 minute',finished_at=null where method_id=m;
 insert into hag_private.sms_budget_reservations(ticket,local_day,local_month,segments) values(lt,d,mon,2);
 insert into hag_private.sms_transport_payload_review values('legacy',lt,m,legacy_hash,reviewer,clock_timestamp()+interval '1 minute');
 if not hag_private.sms_transport_consume('legacy',lt,'+12025550141',legacy_body) or hag_private.sms_transport_consume('legacy',lt,'+12025550141',legacy_body) then raise exception 'legacy handoff not single use';end if;
 update hag_private.campaign_channel_gate set enabled=true,provider_reviewed=true,daily_units=10,monthly_units=10 where channel='sms';
 insert into hag_private.sport_announcement_drafts(id,channel,subject,body,targets,created_by,updated_by) values(draft_id,'sms','Fixture','Fixture','{}',reviewer,reviewer);
 insert into hag_private.sport_campaign_plans(id,channel,targets) values(plan_id,'sms','{}');
 insert into hag_private.sport_campaign_reviews(id,draft_id,draft_revision,reviewed_by,state,approved_by,approved_at) values(plan_id,draft_id,1,reviewer,'approved',reviewer,clock_timestamp());
 insert into hag_private.campaign_send_authorization(review_id,channel,authorized,expires_at,max_units) values(plan_id,'sms',true,clock_timestamp()+interval '1 hour',2);
 insert into hag_private.campaign_delivery_queue(review_id,method_id,revision,channel,subject,body,state,expires_at,started_at,rendered_digest)
 select plan_id,m,revision,'sms','Fixture','Fixture','started',clock_timestamp()+interval '1 hour',clock_timestamp(),campaign_hash from hag_private.sport_preferences where method_id=m returning ticket into ct;
 insert into hag_private.campaign_unit_reservations(ticket,channel,review_id,local_day,local_month,units) values(ct,'sms',plan_id,d,mon,2);
 insert into hag_private.sms_transport_payload_review values('campaign',ct,m,campaign_hash,reviewer,clock_timestamp()+interval '1 minute');
 update hag_private.campaign_send_authorization set authorized=false where review_id=plan_id;
 if hag_private.sms_transport_consume('campaign',ct,'+12025550141',campaign_body) then raise exception 'revoked campaign authorized';end if;
 update hag_private.campaign_send_authorization set authorized=true,max_units=1 where review_id=plan_id;
 if hag_private.sms_transport_consume('campaign',ct,'+12025550141',campaign_body) then raise exception 'reduced campaign quota accepted';end if;
 update hag_private.campaign_send_authorization set max_units=2 where review_id=plan_id;
 if not hag_private.sms_transport_consume('campaign',ct,'+12025550141',campaign_body) or hag_private.sms_transport_consume('campaign',ct,'+12025550141',campaign_body) then raise exception 'campaign handoff not single use';end if;
 if (select count(*) from hag_private.sms_transport_handoffs)<>3 then raise exception 'three lane handoffs not recorded';end if;
 if not hag_private.sms_cycle_inbound('SM'||repeat('8',32),'+12025550141','stop',null,null) then raise exception 'STOP failed';end if;
 if hag_private.sms_transport_consume('cycle',t,'+12025550141',cycle_body) then raise exception 'STOP ignored';end if;
 if has_function_privilege('hag_sms_dispatch','hag_private.sms_transport_consume(text,uuid,text,text)','EXECUTE') or has_table_privilege('hag_sms_dispatch','hag_private.sms_coverage_review','INSERT') then raise exception 'premature transport privilege';end if;
end$test$;
rollback;
\echo PASS: independent coverage required beyond health lease, stale and short lease denial, wrong lane/destination denial, single-use handoff, no grants
