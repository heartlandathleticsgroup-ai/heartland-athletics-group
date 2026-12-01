begin;
alter table hag_private.campaign_channel_gate add column provider_reviewed boolean not null default false;
update hag_private.campaign_channel_gate set enabled=false,daily_units=0,monthly_units=0;
grant hag_campaign_broker to hag_campaign_broker_login;
grant usage on schema hag_private to hag_campaign_broker;
insert into hag_private.email_campaign_identity_probe values(true,'00000000-0000-4000-8000-000000000099',extensions.digest(repeat('a',64),'sha256'),clock_timestamp(),clock_timestamp()+interval '2 minutes',null,null);
do $$begin
 if hag_private.email_campaign_identity_probe_redeem('00000000-0000-4000-8000-000000000099',repeat('a',64)) then raise exception 'owner bypass';end if;
 if has_table_privilege('hag_campaign_email','hag_private.email_campaign_identity_probe','select') or has_function_privilege('hag_campaign_broker','hag_private.email_campaign_identity_probe_redeem(uuid,text)','execute') then raise exception 'ACL';end if;
end$$;
set session authorization hag_campaign_email_login;
set role hag_campaign_email;
do $$begin
 if hag_private.email_campaign_identity_probe_redeem('00000000-0000-4000-8000-000000000099',repeat('b',64)) then raise exception 'invalid proof';end if;
 if not hag_private.email_campaign_identity_probe_redeem('00000000-0000-4000-8000-000000000099',repeat('a',64)) then raise exception 'valid proof denied';end if;
 if hag_private.email_campaign_identity_probe_redeem('00000000-0000-4000-8000-000000000099',repeat('a',64)) then raise exception 'replay';end if;
end$$;
reset role;reset session authorization;
set session authorization hag_campaign_broker_login;
set role hag_campaign_broker;
do $$begin
 if not hag_private.email_campaign_identity_probe_complete('00000000-0000-4000-8000-000000000099') then raise exception 'broker complete';end if;
 if hag_private.email_campaign_identity_probe_complete('00000000-0000-4000-8000-000000000099') then raise exception 'broker replay';end if;
end$$;
reset role;reset session authorization;
do $$begin
 if not exists(select 1 from hag_private.email_campaign_identity_probe where email_verified_at is not null and broker_verified_at is not null and proof_hash is null) then raise exception 'identity evidence';end if;
end$$;
rollback;
select 'PASS: separate restricted acceptance identities, proof consumption, zero campaign release';
