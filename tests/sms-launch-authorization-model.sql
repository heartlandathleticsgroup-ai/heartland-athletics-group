-- Disposable PostgreSQL model ONLY. No production schema, credentials, HTTP, provider or scheduler.
create schema launch_fixture;
create table launch_fixture.recipient(id int primary key,region text not null,revision int not null,consented boolean not null,suppressed boolean not null,blocked boolean not null,timezone_verified boolean not null);
create table launch_fixture.confirmation(id int primary key,recipient int not null references launch_fixture.recipient,revision int not null,kind text not null check(kind in ('initial','renewal')),join_proven boolean not null,confirmed_at timestamptz not null,state text not null check(state in ('queued','cancelled','claimed','delivered','held')),receipt_proven boolean not null default false);
create table launch_fixture.authorization(id int primary key,recipient int not null references launch_fixture.recipient,confirmation int not null unique references launch_fixture.confirmation,revision int not null,template text not null,approved boolean not null,expires_at timestamptz not null,consumed_at timestamptz,segments int not null check(segments=2));
create table launch_fixture.quota(singleton boolean primary key check(singleton),remaining int not null check(remaining between 0 and 2));
create table launch_fixture.attempt(auth_id int primary key references launch_fixture.authorization,confirmation int not null unique references launch_fixture.confirmation,segments int not null check(segments=2));
-- Model the database claim boundary, not authentication or real consent. Clock is a fixed
-- synthetic timestamp. A future integrated implementation must derive identity/time,
-- verify signed JOIN, enforce existing recipient locks and independently authorize transport.
create function launch_fixture.claim(p_auth int,p_recipient int,p_confirmation int,p_template text,p_now timestamptz) returns boolean language plpgsql set search_path='' as $$
declare a launch_fixture.authorization; c launch_fixture.confirmation; r launch_fixture.recipient;
begin
 select * into a from launch_fixture.authorization where id=p_auth for update;
 if not found or a.approved is not true or a.consumed_at is not null or a.expires_at<=p_now or a.recipient<>p_recipient or a.confirmation<>p_confirmation or a.template is distinct from p_template then return false;end if;
 select * into r from launch_fixture.recipient where id=a.recipient for update;
 select * into c from launch_fixture.confirmation where id=a.confirmation for update;
 if r.region<>'IL' or not r.consented or r.suppressed or r.blocked or not r.timezone_verified or r.revision<>a.revision or c.recipient<>r.id or c.revision<>r.revision or c.state<>'queued' or not c.join_proven or c.confirmed_at>p_now or c.confirmed_at+interval '15 minutes'<=p_now or (p_now at time zone 'America/Chicago')::time<time '09:00' or (p_now at time zone 'America/Chicago')::time>=time '19:00' then return false;end if;
 update launch_fixture.quota set remaining=remaining-a.segments where singleton and remaining>=a.segments;
 if not found then return false;end if;
 update launch_fixture.authorization set consumed_at=p_now where id=a.id;
 update launch_fixture.confirmation set state='claimed' where id=c.id;
 insert into launch_fixture.attempt values(a.id,c.id,a.segments);
 return true;
end$$;
-- Evidence model only: initial and renewal must satisfy the same current revision,
-- verified JOIN, signed receipt and consent requirements. Never infer delivery from acceptance.
create function launch_fixture.marketing_evidence(p_recipient int) returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from launch_fixture.recipient r join launch_fixture.confirmation c on c.recipient=r.id and c.revision=r.revision where r.id=p_recipient and r.region='IL' and r.consented and not r.suppressed and not r.blocked and r.timezone_verified and c.join_proven and c.state='delivered' and c.receipt_proven and not exists(select 1 from launch_fixture.confirmation n where n.recipient=r.id and n.revision>c.revision))
$$;
insert into launch_fixture.recipient values(1,'IL',7,true,false,false,true),(2,'IL',3,true,false,false,true),(3,'IL',1,true,false,false,true),(4,'ON',1,true,false,false,true);
insert into launch_fixture.confirmation(id,recipient,revision,kind,join_proven,confirmed_at,state,receipt_proven) values(10,1,5,'renewal',true,'2026-12-14 21:27Z','cancelled',false),(11,1,7,'renewal',true,'2026-12-15 16:00Z','queued',false),(20,2,3,'renewal',true,'2026-12-15 16:00Z','queued',false),(30,3,1,'initial',true,'2026-12-15 16:00Z','queued',false),(40,4,1,'initial',true,'2026-12-15 16:00Z','delivered',true);
insert into launch_fixture.authorization values(1,1,11,7,'fixture-template',true,'2026-12-15 16:15Z',null,2);
insert into launch_fixture.quota values(true,2);
do $$begin
 if launch_fixture.claim(1,2,20,'fixture-template','2026-12-15 16:01Z') or launch_fixture.claim(1,1,10,'fixture-template','2026-12-15 16:01Z') or launch_fixture.claim(1,1,11,'wrong-template','2026-12-15 16:01Z') or launch_fixture.claim(1,1,11,'fixture-template','2026-12-15 16:15Z') then raise exception 'Scope or expiry failure';end if;
 if launch_fixture.marketing_evidence(1) or launch_fixture.marketing_evidence(2) or launch_fixture.marketing_evidence(3) or launch_fixture.marketing_evidence(4) then raise exception 'Premature marketing evidence';end if;
end$$;
