"""Synthetic SMS order recovery and reservation races on an ephemeral local cluster.
No production schema, credentials, network, scheduler, or provider. The order model
retains only status and cancellation. The cost model uses small synthetic caps.
"""
import os, sys, subprocess as sp, tempfile, time, shutil
from concurrent.futures import ThreadPoolExecutor

table="""
create function hag_private.sms_orders_released() returns boolean
language sql immutable set search_path='' as $$select false$$;
create table hag_private.sms_campaign_orders (
 token uuid primary key default gen_random_uuid(), draft_id uuid not null references hag_private.sport_announcement_drafts(id),
 review_id uuid not null references hag_private.sport_campaign_reviews(id), rev bigint not null,
 owner_id uuid not null, owner_session uuid not null, audience uuid[] not null,
 scheduled boolean not null, due timestamptz not null, expires timestamptz not null,
 quote_until timestamptz not null, reserve_micros bigint not null check(reserve_micros between 150000 and 5000000),
 state text not null check(state in ('quoted','scheduled','queued','cancelled','held')),
 check(cardinality(audience) between 1 and 33 and isfinite(due) and expires>due and expires<=due+interval '40 minutes')
);
alter table hag_private.sms_campaign_orders enable row level security;
revoke all on hag_private.sms_campaign_orders from public,anon,authenticated,service_role;
create unique index sms_once_per_review on hag_private.sms_campaign_orders(review_id) where state<>'quoted';
create index sms_orders_due on hag_private.sms_campaign_orders(due) where state='scheduled';

"""
admin="""
create function hag_private.sms_order_admin(p_action text,p_draft uuid,p_review uuid,p_revision bigint,
 p_at timestamptz,p_key uuid,p_count integer)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $admin$
declare actor uuid; sid uuid; o hag_private.sms_campaign_orders; result jsonb; shown text;
begin
 if session_user<>'authenticator' or current_setting('role',true) is distinct from 'authenticated'
 or auth.uid() is null then raise exception 'Access denied' using errcode='42501';end if;
 actor:=hag_private.staff_master();sid:=(auth.jwt()->>'session_id')::uuid;
 if actor is null or sid is null or p_action is null or p_action not in ('checkDelivery','checkStatus','sendNow','schedule','cancelDelivery')
 or p_draft is null then raise exception 'Invalid request';end if;
 result:=jsonb_build_object('ok',true,'action',p_action,'draft',p_draft);
 if p_action='checkStatus' then
  if p_key is not null then
   -- Wait for an in-flight order. Never substitute another review or report a still usable quote as unused.
   select * into o from hag_private.sms_campaign_orders
    where token=p_key and draft_id=p_draft and review_id=p_review and owner_id=actor for update;
   if not found then raise exception 'Order status unavailable';end if;
   if o.state='quoted' then
    if o.quote_until>clock_timestamp() then raise exception 'Order status pending';end if;
    return result||jsonb_build_object('state','unused','key',o.token,'reviewId',o.review_id,'count',cardinality(o.audience));
   end if;
  else
   select * into o from hag_private.sms_campaign_orders where draft_id=p_draft and owner_id=actor and state<>'quoted'
    order by (state in ('scheduled','queued') and expires>clock_timestamp()) desc,quote_until desc limit 1;
   if not found then return result||jsonb_build_object('state','none');end if;
  end if;
 elsif p_action='cancelDelivery' then
  -- A closed sending gate must never prevent cancellation or late settlement.
  select * into o from hag_private.sms_campaign_orders where token=p_key and review_id=p_review
   and draft_id=p_draft and owner_id=actor and state in ('scheduled','queued') for update;
  if not found then raise exception 'No active order';end if;
  update hag_private.campaign_send_authorization set authorized=false where review_id=o.review_id and channel='sms';
  update hag_private.campaign_delivery_queue set state='cancelled',finished_at=clock_timestamp()
   where review_id=o.review_id and channel='sms' and state in ('queued','reserved') and started_at is null;
  update hag_private.sms_campaign_orders set state='cancelled' where token=p_key returning * into o;
 else
  if hag_private.sms_orders_released() is distinct from true then raise exception 'Delivery locked';end if;
  raise exception 'Unsupported fixture action';
 end if;
 shown:=o.state;
 if p_action='checkStatus' and shown in ('scheduled','queued') then
  if shown='queued' and not exists(select 1 from hag_private.campaign_delivery_queue
    where channel='sms' and review_id=o.review_id and state in ('queued','reserved','started')) then shown:='complete';
  elsif o.expires<=clock_timestamp() then shown:='expired';end if;
 end if;
 return result||jsonb_build_object('state',shown,'revision',o.rev,'reviewId',o.review_id,'key',o.token,
  'due',o.due,'expires',o.quote_until,'reserveMicros',o.reserve_micros,'count',cardinality(o.audience));
end $admin$;

"""
budget="""

create table hag_private.sms_budget_limits(singleton boolean primary key,daily_segments integer,monthly_segments integer);
insert into hag_private.sms_budget_limits values(true,10,20);
create table hag_private.sms_budget_reservations(segments integer,local_day date,local_month date);
create table hag_private.sms_cycle_budget_reservations(segments integer,local_day date,local_month date);
create table hag_private.campaign_unit_reservations(channel text,units integer,local_day date,local_month date);
create table hag_private.sms_cost_review (
 local_day date primary key,
 reviewed_at timestamptz not null,
 valid_until timestamptz not null,
 reviewer uuid not null,
 unit_micros integer not null check(unit_micros between 15000 and 360000),
 day_other integer not null check(day_other between 0 and 360000),
 month_other integer not null check(month_other between day_other and 720000),
 check(isfinite(local_day) and isfinite(reviewed_at) and isfinite(valid_until)
  and reviewed_at<valid_until and valid_until>(local_day::timestamp at time zone 'America/Chicago')
  and valid_until<=((local_day+1)::timestamp at time zone 'America/Chicago'))
);
alter table hag_private.sms_cost_review enable row level security;
revoke all on hag_private.sms_cost_review from public,anon,authenticated,service_role;

-- Return -1 for unknown or over limit. Zero means already reserved up to the cap.
create function hag_private.sms_cost_room(unit_micros bigint, day_other bigint, month_other bigint,
 day_used bigint, month_used bigint, day_limit bigint, month_limit bigint)
returns bigint language sql immutable set search_path='' as $room$
 select case when unit_micros between 15000 and 360000 and day_other between 0 and 360000
  and month_other between day_other and 720000 and day_used between 0 and month_used
  and month_used between 0 and 100000 and day_limit between 0 and 10000 and month_limit between 0 and 100000
 then greatest(-1::bigint,least(least(day_limit,(360000-day_other)/unit_micros)-day_used,
  least(month_limit,(720000-month_other)/unit_micros)-month_used)) else -1::bigint end
$room$;
revoke all on function hag_private.sms_cost_room(bigint,bigint,bigint,bigint,bigint,bigint,bigint) from public,anon,authenticated,service_role;

-- Read after the shared budget lock for enforcement. Read-only forecasts never grant authority.
create function hag_private.sms_budget_room_at(p_at timestamptz)
returns bigint language sql stable set search_path='' as $usage$
 with bucket as (select (p_at at time zone 'America/Chicago')::date as d),
 period as (select d,date_trunc('month',d::timestamp)::date as mo from bucket),
 ledger as (
  select local_day,segments as units from hag_private.sms_budget_reservations,period where local_month=mo
  union all select local_day,segments from hag_private.sms_cycle_budget_reservations,period where local_month=mo
  union all select local_day,units from hag_private.campaign_unit_reservations,period where channel='sms' and local_month=mo
 ), totals as (
  select coalesce(sum(units) filter(where local_day=(select d from period)),0) as today,
   coalesce(sum(units),0) as month_to_date from ledger
 ), bounds as (
  select max(r.unit_micros) as price,greatest(max(r.month_other),sum(r.day_other)) as other
  from hag_private.sms_cost_review r,period where r.local_day between mo and d
 )
 select coalesce((select hag_private.sms_cost_room(b.price,r.day_other,b.other,t.today,t.month_to_date,
    l.daily_segments,l.monthly_segments)
 from period,totals t,bounds b,hag_private.sms_cost_review r,hag_private.sms_budget_limits l
 where l.singleton and r.local_day=d and r.reviewed_at<=least(p_at,statement_timestamp())
 and r.valid_until>p_at),-1::bigint)
$usage$;
revoke all on function hag_private.sms_budget_room_at(timestamptz) from public,anon,authenticated,service_role;

-- Caller holds the shared quota lock. Use a fresh statement snapshot after any wait.
create function hag_private.sms_cost_allowed(p_day date,p_extra integer)
returns boolean language plpgsql volatile set search_path='' as $locked$
declare t timestamptz:=clock_timestamp(); deadline timestamptz:=t+interval '30 seconds';
begin
 if current_setting('transaction_isolation')<>'read committed'
 or p_extra is null or p_extra not in (0,2,10)
 or p_day is distinct from (t at time zone 'America/Chicago')::date
 or p_day is distinct from (deadline at time zone 'America/Chicago')::date then return false;end if;
 return hag_private.sms_budget_room_at(deadline)>=p_extra;
end $locked$;
revoke all on function hag_private.sms_cost_allowed(date,integer) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION hag_private.sms_all_lane_budget_fence()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare lim hag_private.sms_budget_limits; d date; mon date; n integer;
begin
 if tg_table_name='campaign_unit_reservations' then
  if new.channel<>'sms' then return new;end if;
  n:=new.units;
  if n is distinct from 10 then raise exception 'SMS reservation mismatch';end if;
 else n:=new.segments;
 end if;
 d:=new.local_day;mon:=new.local_month;
 select * into lim from hag_private.sms_budget_limits where singleton for update;
 if lim.singleton is null or d is null or mon is null or n is null or n<1
 or d<>(clock_timestamp() at time zone 'America/Chicago')::date or mon<>date_trunc('month',d::timestamp)::date
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_day=d),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_day=d),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_day=d),0)+n>lim.daily_segments
 or coalesce((select sum(segments) from hag_private.sms_budget_reservations where local_month=mon),0)+coalesce((select sum(segments) from hag_private.sms_cycle_budget_reservations where local_month=mon),0)+coalesce((select sum(units) from hag_private.campaign_unit_reservations where channel='sms' and local_month=mon),0)+n>lim.monthly_segments then
 raise exception 'SMS shared quota denied';
 end if;
 if hag_private.sms_cost_allowed(d,n) is distinct from true then raise exception 'SMS cost review required';end if;
 return new;
end$function$;


create trigger initial_check before insert on hag_private.sms_budget_reservations
for each row execute function hag_private.sms_all_lane_budget_fence();
create trigger renewal_check before insert on hag_private.sms_cycle_budget_reservations
for each row execute function hag_private.sms_all_lane_budget_fence();
create trigger alert_check before insert on hag_private.campaign_unit_reservations
for each row execute function hag_private.sms_all_lane_budget_fence();
"""
location_sql="""
-- Synthetic intake only. Stage a pending row without any SMS, contact lookup or provider.
create table hag_private.sms_join_pending(request_id uuid primary key,destination text,code_hash bytea,expires_at timestamptz,version text,sports text[],updates text[]);
create table hag_private.sms_initial_ack_evidence(request_id uuid unique,method_id uuid,sports text[],updates text[]);
create table hag_private.hag_contact_methods(id uuid primary key,channel text,destination text,verified_at timestamptz);
create table hag_private.sms_jurisdiction_policy(jurisdiction text,review_expires_at timestamptz);
create function hag_private.sms_geography_admitted(text) returns boolean language sql as $$select $1='fixture-phone'$$;
create function hag_private.sms_us_jurisdiction(text) returns boolean language sql as $$select $1 in ('IL','AZ')$$;
create function hag_private.sms_intake_stage(uuid,text,boolean,text,text[],text[],boolean,text,text)
 returns boolean language plpgsql as $mock$
begin
 insert into hag_private.sms_join_pending(request_id,destination,code_hash,expires_at,version,sports,updates)
 values($1,$4,decode($9,'hex'),clock_timestamp()+interval '15 minutes',$8,$5,$6) on conflict do nothing;
 return true;
end $mock$;
create function hag_private.sms_state_zone_matches(p_state text,p_zone text)
 returns boolean language sql immutable set search_path = '' as $zone$
 select coalesce(case p_zone
   when 'America/New_York' then p_state = any (string_to_array('CT DC DE FL GA KY MA MD ME MI NC NH NJ NY OH PA RI SC TN VA VT WV',' '))
   when 'America/Indiana/Indianapolis' then p_state = any (string_to_array('IN',' '))
   when 'America/Chicago' then p_state = any (string_to_array('AL AR FL IA IL IN KS KY LA MI MN MO MS ND NE OK SD TN TX WI',' '))
   when 'America/Denver' then p_state = any (string_to_array('AZ CO ID KS MT ND NE NM NV OR SD TX UT WY',' '))
   when 'America/Phoenix' then p_state = any (string_to_array('AZ',' '))
   when 'America/Los_Angeles' then p_state = any (string_to_array('CA ID NV OR WA',' '))
   when 'America/Anchorage' then p_state = any (string_to_array('AK',' '))
   when 'America/Adak' then p_state = any (string_to_array('AK',' '))
   when 'Pacific/Honolulu' then p_state = any (string_to_array('HI',' '))
   else false end,false)
$zone$;
revoke all on function hag_private.sms_state_zone_matches(text,text) from public,anon,authenticated,service_role;

alter table hag_private.sms_join_pending add column declared_state text,add column declared_zone text;
alter table hag_private.sms_initial_ack_evidence add column declared_state text not null,add column declared_zone text not null,
 add constraint sms_initial_declared_location check(hag_private.sms_state_zone_matches(declared_state,declared_zone));
create function hag_private.sms_us_intake_stage(p_id uuid,p_name text,p_adult boolean,p_dest text,p_sports text[],
 p_updates text[],p_consent boolean,p_version text,p_hash text,p_state text,p_zone text,p_confirmed boolean)
returns boolean language plpgsql security definer set search_path='' set lock_timeout='3s' as $intake$
begin
 if p_confirmed is distinct from true or p_consent is distinct from true or p_adult is distinct from true
 or hag_private.sms_geography_admitted(p_dest) is distinct from true
 or hag_private.sms_state_zone_matches(p_state,p_zone) is distinct from true
 or hag_private.sms_us_jurisdiction(p_state) is distinct from true
 or not exists(select 1 from hag_private.sms_jurisdiction_policy where jurisdiction=p_state
    and review_expires_at>clock_timestamp()+interval '30 minutes')
 then return false;end if;
 -- Existing routine retains the enrollment gate, rate limits, suppression and destination lock.
 if hag_private.sms_intake_stage(p_id,p_name,p_adult,p_dest,p_sports,p_updates,p_consent,p_version,p_hash) is distinct from true then return false;end if;
 update hag_private.sms_join_pending set declared_state=p_state,declared_zone=p_zone
 where request_id=p_id and destination=p_dest and code_hash=decode(p_hash,'hex')
 and expires_at>clock_timestamp() and version=p_version and sports=p_sports and updates=p_updates
 and ((declared_state is null and declared_zone is null) or (declared_state=p_state and declared_zone=p_zone));
 return found;
end $intake$;
revoke all on function hag_private.sms_us_intake_stage(uuid,text,boolean,text,text[],text[],boolean,text,text,text,text,boolean)
 from public,anon,authenticated,service_role;
-- The signed inbound handler writes evidence before deleting its locked pending request.
create function hag_private.sms_bind_declared_location() returns trigger language plpgsql set search_path='' as $bind$
begin
 select x.declared_state,x.declared_zone into new.declared_state,new.declared_zone
 from hag_private.sms_join_pending x join hag_private.hag_contact_methods c on c.destination=x.destination
 where x.request_id=new.request_id and c.id=new.method_id and c.channel='sms' and c.verified_at is not null
 and x.version='hag-sports-v1' and x.sports=new.sports and x.updates=new.updates
 and x.expires_at>clock_timestamp() and hag_private.sms_state_zone_matches(x.declared_state,x.declared_zone);
 if not found then raise exception 'No current location evidence';end if;
 return new;
end $bind$;
revoke all on function hag_private.sms_bind_declared_location() from public,anon,authenticated,service_role;
create trigger sms_initial_location before insert on hag_private.sms_initial_ack_evidence
 for each row execute function hag_private.sms_bind_declared_location();
"""
def u(n):
    return "'00000000-0000-4000-8000-%012d'"%n
draft,review,owner,session,key,alternate,other,started,queued=[u(n) for n in range(1,10)]
setup=f"""
create schema hag_private;
create schema auth;
create role anon;
create role authenticated;
create role service_role;
create role authenticator;
grant authenticated to authenticator;
grant usage on schema hag_private to authenticated;
create function auth.uid() returns uuid language sql as $$select {owner}::uuid$$;
create function auth.jwt() returns jsonb language sql as $$select jsonb_build_object('session_id',{session}::text)$$;
create function hag_private.staff_master() returns uuid language sql as $$select {owner}::uuid$$;
create table hag_private.sport_announcement_drafts(id uuid primary key);
create table hag_private.sport_campaign_reviews(id uuid primary key);
create table hag_private.campaign_delivery_queue(review_id uuid,method_id uuid,channel text,state text,started_at timestamptz,finished_at timestamptz);
create table hag_private.campaign_send_authorization(review_id uuid,channel text,authorized boolean);
insert into hag_private.sport_announcement_drafts values({draft});
insert into hag_private.sport_campaign_reviews values({review}),({other});
{table}
{admin}
{budget}
{location_sql}
insert into hag_private.sms_campaign_orders
select k,{draft}::uuid,r,1,{owner}::uuid,{session}::uuid,array[{started}::uuid,{queued}::uuid],
true,now(),now()+interval '10 minutes',now()+interval '60 seconds',300000,s
from (values ({key}::uuid,{review}::uuid,'quoted'),({alternate}::uuid,{other}::uuid,'cancelled')) v(k,r,s);
insert into hag_private.campaign_send_authorization values({review},'sms',true);
insert into hag_private.campaign_delivery_queue values
({review},{started},'sms','started',now(),null),({review},{queued},'sms','reserved',null,null);
"""
def call(action='checkStatus',k=key,r=review):
    return f"""set session authorization authenticator;
set role authenticated;
select hag_private.sms_order_admin('{action}',{draft},{r},1,null,{k},null)->>'state';"""
def expect(actual,wanted):
    if actual!=wanted:raise RuntimeError((actual,wanted))
expect(admin.count('end $admin$;'),1)
expect(table.count('create unique index sms_once_per_review'),1)
expect('select false' in table,True)
if sys.argv[1:]:raise SystemExit('No arguments accepted')
if any(shutil.which(t) is None for t in ('pg_ctl','initdb','psql','postgres')):
    raise SystemExit('PostgreSQL binaries required on PATH. No database opened.')
with tempfile.TemporaryDirectory(prefix='hag-order-',dir='/tmp') as tmp:
    # Remove implicit database configuration and restrict connections to this private Unix socket.
    env={'PATH':os.environ['PATH'],'HOME':tmp,'LC_ALL':'C','PGCONNECT_TIMEOUT':'2'}
    data=tmp+'/cluster'
    def run(cmd):sp.run(cmd,check=True,env=env,stdout=sp.DEVNULL,timeout=45)
    run(['initdb','-D',data,'-U','fixture','--no-locale','-E','UTF8','--auth-local=trust','--auth-host=reject'])
    ctl=['pg_ctl','-D',data,'-w','-t','20']
    run(ctl+['-l',tmp+'/log','-o',f"-c listen_addresses='' -c unix_socket_directories={tmp} -c unix_socket_permissions=0700 -c statement_timeout=8000",'start'])
    psql=['psql','-X','-qAt','-h',tmp,'-p','5432','-d','postgres','-U','fixture','-v','ON_ERROR_STOP=1']
    def sql(query,error=None):
        res=sp.run(psql,input=query,text=True,capture_output=True,env=env,timeout=12)
        if error:
            if not res.returncode or error not in res.stderr:raise RuntimeError((error,res.stderr))
        elif res.returncode:raise RuntimeError(res.stderr)
        return res.stdout.strip()
    def race(change,query,finish,wanted,error=None):
        writer=sp.Popen(psql,env=env,stdin=sp.PIPE,stdout=sp.PIPE,text=True)
        try:
            writer.stdin.write("begin;"+change+"\n\\echo ready\n")
            writer.stdin.flush()
            expect(writer.stdout.readline().strip(),'ready')
            with ThreadPoolExecutor(1) as pool:
                future=pool.submit(sql,"set application_name='hag_test_waiter';"+query,error)
                deadline=time.monotonic()+2
                while sql("select count(*) from pg_stat_activity where application_name='hag_test_waiter' and wait_event_type='Lock';")!='1':
                    if future.done() or time.monotonic()>deadline:raise RuntimeError('Expected a blocked second session')
                    time.sleep(.03)
                writer.communicate(finish+';\n',timeout=5)
                expect(writer.returncode,0)
                expect(future.result(timeout=5),wanted)
        finally:
            if writer.poll() is None:writer.kill();writer.wait()
    try:
        sql(setup)
        # A web declaration cannot create an administrator verification record.
        def stage(state,zone,confirm='true'):
            return f"""select hag_private.sms_us_intake_stage({key},'Fixture',true,'fixture-phone',
             array['basketball'],array['general'],true,'hag-sports-v1',repeat('a',64),'{state}','{zone}',{confirm});"""
        expect(sql(stage('IL','America/Chicago')),'f')
        sql("insert into hag_private.sms_jurisdiction_policy values('IL',now()+interval '2 hours'),('AZ',now()+interval '2 hours');")
        expect(sql(stage('IL','America/Phoenix')),'f')
        expect(sql(stage('IL','America/Chicago','false')),'f')
        expect(sql("select count(*) from hag_private.sms_join_pending;"),'0')
        expect(sql(stage('IL','America/Chicago')),'t')
        expect(sql(stage('IL','America/Chicago')),'t')
        expect(sql(stage('AZ','America/Phoenix')),'f')
        evidence=f"""insert into hag_private.sms_initial_ack_evidence(request_id,method_id,sports,updates)
                    values({key},{started},array['basketball'],array['general']);"""
        sql(evidence,'No current location evidence')
        sql(f"insert into hag_private.hag_contact_methods values({started},'sms','fixture-phone',now());")
        sql(evidence.replace(key,alternate),'No current location evidence')
        sql(evidence.replace('basketball','soccer'),'No current location evidence')
        sql("begin; update hag_private.sms_join_pending set expires_at=now();"+evidence,'No current location evidence')
        sql(evidence)
        sql("delete from hag_private.sms_join_pending;")
        expect(sql("select declared_state,declared_zone from hag_private.sms_initial_ack_evidence;"),'IL|America/Chicago')
        print('PASS synthetic declared location, policy hold, unchanged retry, conflicts, expiry and request-bound evidence')
        sql(call(),'Order status pending')
        sql(call(r=other),'Order status unavailable')
        sql(call('sendNow'),'Delivery locked')
        expect(sql(call(k='null',r='null')),'cancelled')
        sql(f"update hag_private.sms_campaign_orders set quote_until=now()-interval '1 second' where token={key};")
        race(f"update hag_private.sms_campaign_orders set state='scheduled' where token={key};",call(),'rollback','unused')
        sql(f"update hag_private.sms_campaign_orders set quote_until=now()+interval '60 seconds' where token={key};")
        race(f"update hag_private.sms_campaign_orders set state='queued' where token={key};",call(),'commit','queued')
        race(f"update hag_private.campaign_send_authorization set authorized=true where review_id={review};",call('cancelDelivery'),'commit','cancelled')
        expect(sql(call()),'cancelled')
        expect(sql("select string_agg(state,',' order by method_id) from hag_private.campaign_delivery_queue;"),'started,cancelled')
        expect(sql("select authorized from hag_private.campaign_send_authorization;"),'f')
        sql(call('cancelDelivery'),'No active order')
        print('PASS pending, wrong review, closed gate, concurrent rollback, commit, cancellation, in-flight preservation and replay denial')
        day="(clock_timestamp() at time zone 'America/Chicago')::date"
        dates=f"{day},date_trunc('month',{day}::timestamp)::date"
        initial=f"insert into hag_private.sms_budget_reservations values(2,{dates});"
        renewal=f"insert into hag_private.sms_cycle_budget_reservations values(2,{dates});"
        campaign=f"insert into hag_private.campaign_unit_reservations values('sms',10,{dates});"
        # Production start logic rejects reservations spanning the local day boundary.
        if sql(f"select ({day} <> ((clock_timestamp()+interval '45 seconds') at time zone 'America/Chicago')::date);")=='t':
            time.sleep(46)
        sql(initial,'SMS cost review required')
        sql(f"""insert into hag_private.sms_cost_review values({day},now()-interval '1 minute',
           ({day}+1)::timestamp at time zone 'America/Chicago',{owner},30000,0,0);""")
        race(initial,campaign,'commit','','SMS shared quota denied')
        expect(sql('select count(*) from hag_private.campaign_unit_reservations;'),'0')
        sql("update hag_private.sms_budget_limits set daily_segments=50,monthly_segments=100;")
        race(renewal,campaign,'commit','','SMS cost review required')
        sql("delete from hag_private.sms_cycle_budget_reservations;")
        race(renewal,campaign,'rollback','')
        expect(sql('select hag_private.sms_budget_room_at(clock_timestamp());'),'0')
        sql("begin isolation level repeatable read;"+renewal,'SMS cost review required')
        sql("update hag_private.sms_cost_review set month_other=390000;")
        expect(sql('select hag_private.sms_budget_room_at(clock_timestamp());'),'-1')
        print('PASS first confirmation, renewal and campaign reservations serialize across lanes with day and month limits')
    finally:
        run(ctl+['-m','fast','stop'])
