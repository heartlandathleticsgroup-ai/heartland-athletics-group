-- Disposable QA only; no pg_cron extension or provider HTTP.
-- Previous private pilot fixture intentionally preserved one synthetic notification.
alter table cron.job add column jobid bigint generated always as identity primary key,add column schedule text,add column command text,add column active boolean default true;
create function cron.schedule(job_name text,schedule text,command text) returns bigint language sql as $$insert into cron.job(jobname,schedule,command) values(job_name,schedule,command) returning jobid$$;
create function cron.alter_job(job_id bigint,active boolean) returns void language sql as $$update cron.job set active=$2 where jobid=$1$$;
create function cron.unschedule(job_id bigint) returns boolean language sql as $$with d as (delete from cron.job where jobid=$1 returning 1) select exists(select 1 from d)$$;
update hag_private.native_inquiry_notification set state='accepted' where state='queued';
insert into cron.job(jobname,schedule,command,active) values('unrelated-fixture','* * * * *','select 1;',true);
\ir ../release/inquiries/public-scheduler-registration-review.sql
do $$begin
 if (select count(*) from cron.job where jobname='hag-inquiry-public-notify' and not active and schedule='* * * * *')<>1 or (select count(*) from cron.job where jobname='unrelated-fixture' and active)<>1 or (select enabled from hag_private.native_inquiry_scheduler_gate) or (select enabled from hag_private.native_inquiry_dispatch_gate) then raise exception 'Inactive registration changed unrelated service';end if;
 if hag_private.native_inquiry_scheduler_tick() is not null then raise exception 'Dormant scheduler executed';end if;
end$$;
\ir ../release/inquiries/public-scheduler-rollback-review.sql
do $$begin
 if (select count(*) from cron.job)<>1 or not exists(select 1 from cron.job where jobname='unrelated-fixture' and active) or (select count(*) from hag_private.native_inquiry_notification where state='accepted')<>1 then raise exception 'Rollback removed unrelated state';end if;
end$$;
