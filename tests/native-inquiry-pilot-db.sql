-- Disposable native Auth fixture only, with a stubbed net.http_post.
create schema cron;
create table cron.job(jobname text);
insert into hag_private.native_inquiry_machine_lanes values
 ('ingress','11111111-1111-4111-8111-111111111111',true),
 ('worker','22222222-2222-4222-8222-222222222222',true),
 ('broker','33333333-3333-4333-8333-333333333333',true);
update hag_private.native_inquiry_gate set enabled=true,public_enabled=false,pilot_request='77777777-7777-4777-8777-777777777777',pilot_expires_at=clock_timestamp()+interval '15 minutes';
do $$begin
 if hag_private.native_inquiry_admit('77777777-7777-4777-8777-777777777777','Fixture','other@example.invalid',null,'General question','Fixture',repeat('e',64)) then raise exception 'other email accepted';end if;
 if not hag_private.native_inquiry_admit('77777777-7777-4777-8777-777777777777','Fixture','jhawkins@heartlandathleticsgroup.com',null,'General question','Fixture',repeat('f',64)) then raise exception 'pilot fixture denied';end if;
end$$;
\ir ../release/inquiries/pilot-notify-review.sql
do $$begin
 if (select count(*) from net.test_requests)<>1 or not exists(select 1 from hag_private.native_inquiry_wake_slot where consumed_at is null)
 or (select enabled from hag_private.native_inquiry_scheduler_gate) or (select public_enabled from hag_private.native_inquiry_gate)
 or not (select enabled from hag_private.native_inquiry_dispatch_gate) then raise exception 'manual dispatch scope';end if;
end$$;
\ir ../release/inquiries/containment-review.sql
do $$begin
 if exists(select 1 from hag_private.native_inquiry_wake_slot) or exists(select 1 from hag_private.native_inquiry_machine_lanes where enabled)
 or (select enabled or public_enabled or pilot_request is not null from hag_private.native_inquiry_gate) or (select enabled from hag_private.native_inquiry_dispatch_gate)
 or (select enabled from hag_private.native_inquiry_scheduler_gate) or (select count(*) from hag_private.native_inquiry_notification)<>1 then raise exception 'pilot containment';end if;
end$$;
