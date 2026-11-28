begin;
do $qa$
declare g bigint; d uuid:=gen_random_uuid(); r uuid; j jsonb; k text:=repeat('a',64); rules jsonb:='[{"sport":"basketball","update":"camps-clinics"}]';
begin
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 if not hag_private.gmail_store(g,'encrypted-fixture','fixture') then raise exception 'fixture store';end if;
 g:=(hag_private.gmail_status()->>'generation')::bigint;
 update hag_private.gmail_connection set enabled=true where singleton;
 if not hag_private.sport_email_signup(gen_random_uuid(),'Fixture A',true,'race-welcome@example.com',array['basketball'],array['general'],true,'hag-sports-v1',k,'fixture') then raise exception 'welcome fixture';end if;
 j:=hag_private.gmail_claim();if j is null then raise exception 'welcome lease';end if;
 if not hag_private.sport_email_signup(gen_random_uuid(),'Fixture B',true,'race-campaign@example.com',array['basketball'],array['camps-clinics'],true,'hag-sports-v1',k,'fixture') then raise exception 'campaign fixture';end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
 perform set_config('request.jwt.claims','{"session_id":"00000000-0000-4000-8000-000000000002","aal":"aal2"}',true);
 perform set_config('hag.fixture.gate','authorized',true);
 insert into auth.mfa_amr_claims(session_id,created_at,updated_at,authentication_method) values('00000000-0000-4000-8000-000000000002',now(),now(),'totp');
 execute 'set local role authenticated';
 j:=public.hag_sport_admin_drafts('save',d,0,'Fixture','Body',rules,'email');
 j:=public.hag_sport_admin_campaign_review('review',d,1);r:=(j->>'reviewId')::uuid;
 j:=public.hag_sport_admin_campaign_review('approve',d,1,r);if j->>'state'<>'approved' then raise exception 'review';end if;
 execute 'reset role';
 if hag_private.campaign_stage(r,clock_timestamp()+interval '1 hour')<>1 then raise exception 'stage';end if;
 update hag_private.campaign_channel_gate set provider_reviewed=true,enabled=true,daily_units=1,monthly_units=1 where channel='email';
 update hag_private.campaign_send_authorization set authorized=true,max_units=1 where review_id=r;
 update hag_private.subscription_email_limits set daily=1,monthly=1 where singleton;
 insert into hag_private.campaign_email_sender_review values(true,g,'Synthetic test address only, not for delivery',true,clock_timestamp()+interval '1 hour');
 j:=hag_private.campaign_claim('email');if j is null then raise exception 'claim';end if;
end $qa$;
commit;
