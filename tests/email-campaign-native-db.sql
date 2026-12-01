begin;
do $qa$
declare d uuid:='00000000-0000-4000-8000-000000000001';r uuid:='00000000-0000-4000-8000-000000000003';t timestamptz:=clock_timestamp();h jsonb;n uuid;proof text;
begin
 if hag_private.email_campaign_native_tick()<>'disabled' then raise exception 'native initial lock';end if;
 if exists(select 1 from net.fixture_requests) or has_function_privilege('authenticated','hag_private.email_campaign_native_tick()','EXECUTE') or has_function_privilege('hag_campaign_broker','hag_private.email_campaign_native_redeem(uuid,text)','EXECUTE') or has_table_privilege('hag_campaign_email','hag_private.email_campaign_native_wake','SELECT') then raise exception 'native permission';end if;
 update hag_private.email_campaign_execution_gate set enabled=true;
 if hag_private.email_campaign_native_tick()<>'gateway-not-ready' then raise exception 'missing public gateway config';end if;
 if hag_private.email_campaign_gateway_jwt_valid('not-a-jwt') or hag_private.email_campaign_gateway_jwt_valid('eyJhbGciOiJIUzI1NiJ9.'||translate(rtrim(replace(encode(convert_to(jsonb_build_object('iss','supabase','ref','unrqbfngcgvqnytxbtgj','role','service_role','exp',extract(epoch from clock_timestamp()+interval '1 day'))::text,'UTF8'),'base64'),chr(10),''),'='),'+/','-_')||'.fixture') then raise exception 'invalid gateway token accepted';end if;
 -- Disposable local unsigned synthetic token. Structural validation only; the real JWT gateway verifies signature.
 update hag_private.email_campaign_native_wake set gateway_anon_jwt='eyJhbGciOiJIUzI1NiJ9.'||translate(rtrim(replace(encode(convert_to(jsonb_build_object('iss','supabase','ref','unrqbfngcgvqnytxbtgj','role','anon','exp',extract(epoch from clock_timestamp()+interval '1 day'))::text,'UTF8'),'base64'),chr(10),''),'='),'+/','-_')||'.fixture';
 if hag_private.email_campaign_native_tick()<>'empty' then raise exception 'no permit';end if;
 update hag_private.sport_campaign_reviews set state='approved' where id=r;
 insert into hag_private.email_campaign_schedule_intent(review_id,draft_id,draft_revision,planned_for,state,updated_by) values(r,d,1,t-interval '1 minute','planned',d);
 insert into hag_private.email_campaign_execution_permit values(r,1,2,t+interval '1 hour',true,'waiting');
 perform set_config('hag.test.net','failed',true);
 begin
  perform hag_private.email_campaign_native_tick();
  raise exception 'expected net failure';
 exception when raise_exception then if sqlerrm<>'Native campaign wake unavailable' then raise;end if;
 end;
 if exists(select 1 from hag_private.campaign_delivery_queue) or exists(select 1 from hag_private.campaign_send_authorization) or (select tick_count from hag_private.email_campaign_native_wake)<>0 then raise exception 'network failure rollback';end if;
 perform set_config('hag.test.net','ok',true);
 if hag_private.email_campaign_native_tick()<>'enqueued' then raise exception 'native enqueue';end if;
 select headers into h from net.fixture_requests;
 if (select count(*) from net.fixture_requests)<>1 or (select count(*) from hag_private.campaign_delivery_queue)<>2 or (select tick_count from hag_private.email_campaign_native_wake)<>1 then raise exception 'native stage';end if;
 if not exists(select 1 from net.fixture_requests where url='https://unrqbfngcgvqnytxbtgj.supabase.co/functions/v1/hag-campaign-email' and body='{}'::jsonb and timeout_ms=15000) or h-'Content-Type'-'Authorization'-'x-hag-campaign-native-nonce'-'x-hag-campaign-native-proof'<>'{}'::jsonb then raise exception 'unexpected request content';end if;
 if h->>'Authorization' is distinct from ('Bearer '||(select gateway_anon_jwt from hag_private.email_campaign_native_wake)) then raise exception 'public gateway header';end if;
 n:=(h->>'x-hag-campaign-native-nonce')::uuid;proof:=h->>'x-hag-campaign-native-proof';
 if proof!~'^[a-f0-9]{64}$' or not exists(select 1 from hag_private.email_campaign_native_wake where nonce=n and proof_hash=extensions.digest(proof,'sha256')) then raise exception 'native proof hash';end if;
 if hag_private.email_campaign_native_redeem(n,proof) then raise exception 'owner bypass';end if;
 if hag_private.email_campaign_native_tick()<>'throttled' then raise exception 'native overlap';end if;
 perform set_config('hag.fixture.nonce',n::text,true);perform set_config('hag.fixture.proof',proof,true);
end $qa$;
-- Synthetic session identity exists only in disposable CI database.
set session authorization hag_campaign_email_login;
set role hag_campaign_email;
do $qa$
declare n uuid:=current_setting('hag.fixture.nonce')::uuid;p text:=current_setting('hag.fixture.proof');
begin
 if hag_private.email_campaign_native_complete(n,204) then raise exception 'complete before redeem';end if;
 if hag_private.email_campaign_native_redeem(n,repeat('0',64)) then raise exception 'wrong proof';end if;
 if not hag_private.email_campaign_native_redeem(n,p) then raise exception 'valid proof denied';end if;
 if hag_private.email_campaign_native_redeem(n,p) then raise exception 'replay';end if;
 if not hag_private.email_campaign_native_complete(n,204) then raise exception 'completion';end if;
 if hag_private.email_campaign_native_complete(n,204) then raise exception 'completion replay';end if;
end $qa$;
reset role;
reset session authorization;
do $qa$
begin
 if not exists(select 1 from hag_private.email_campaign_native_wake where tick_count=1 and verification_count=1 and completion_count=1 and nonce is null and proof_hash is null and last_status=204) then raise exception 'native counters';end if;
 if (select count(*) from net.fixture_requests)<>1 then raise exception 'duplicate request';end if;
 if not hag_private.email_campaign_execution_stop() then raise exception 'stop';end if;
 if hag_private.email_campaign_native_tick()<>'disabled' then raise exception 'native stop';end if;
end $qa$;
rollback;
select 'PASS: isolated native staging, network failure atomic rollback, fixed wake, hashed single-use proof, strict session identity, replay denial and stop' as result;
