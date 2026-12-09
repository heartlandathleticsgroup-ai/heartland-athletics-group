-- Isolated review only; do not apply to production yet. Existing hag_inquiries
-- remains authoritative. No public RPC, role login, credential, or Gmail changes.
begin;
create table hag_private.native_inquiry_gate(singleton boolean primary key check(singleton),enabled boolean not null default false);
insert into hag_private.native_inquiry_gate values(true,false);
alter table hag_private.native_inquiry_gate add column public_enabled boolean not null default false,add column pilot_request uuid,add column pilot_expires_at timestamptz,add constraint native_inquiry_pilot_pair check((pilot_request is null)=(pilot_expires_at is null)),add constraint native_inquiry_scope_exclusive check(not public_enabled or pilot_request is null);
-- A private UUID capability is required during pilot; owner email alone is not proof.
create function hag_private.native_inquiry_scope_allows(p_request uuid,p_email text) returns boolean language sql stable security invoker set search_path='' as $scope$
 select exists(select 1 from hag_private.native_inquiry_gate where singleton and (public_enabled or (pilot_request=p_request and pilot_expires_at>statement_timestamp() and p_email='jhawkins@heartlandathleticsgroup.com')))
$scope$;
revoke all on function hag_private.native_inquiry_scope_allows(uuid,text) from public,anon,authenticated,service_role;
create table hag_private.native_inquiry_topics(label text primary key,topic_code text not null,topic_purpose text not null default 'inquiry' check(topic_purpose='inquiry'),foreign key(topic_code,topic_purpose) references hag_private.hag_topics(code,purpose));
insert into hag_private.native_inquiry_topics(label,topic_code) values
 ('Heartland Enforcers Basketball Club','enforcers-inquiry'),
 ('Athlete or family updates','athlete-family-inquiry'),
 ('Multi-sport camps or clinics','multi-sport-inquiry'),
 ('Sport-specific training','sport-training-inquiry'),
 ('Speed, agility, or performance training','performance-inquiry'),
 ('Competitions, tournaments, or events','events-inquiry'),
 ('Sponsorship or community partnership','sponsorship-inquiry'),
 ('Gus Macker - Quincy business sponsorship','sponsorship-inquiry'),
 ('2027 Gus Macker Community Support','gus-macker-support-inquiry'),
 ('Facility or venue partnership','facility-inquiry'),
 ('Coaching or team connection','coaching-inquiry'),
 ('Volunteer opportunities','volunteer-inquiry'),
 ('Local athlete or team recognition','recognition-inquiry'),
 ('General question','general-inquiry');
create table hag_private.native_inquiry_notification(
 inquiry_id uuid primary key references hag_private.hag_inquiries(id) on delete restrict,
 interest_label text not null references hag_private.native_inquiry_topics(label) on delete restrict,
 state text not null default 'queued' check(state in ('queued','held','accepted')),
 created_at timestamptz not null default clock_timestamp()
);
create index native_inquiry_notification_created on hag_private.native_inquiry_notification(created_at);
alter table hag_private.native_inquiry_gate enable row level security;
alter table hag_private.native_inquiry_gate force row level security;
alter table hag_private.native_inquiry_topics enable row level security;
alter table hag_private.native_inquiry_topics force row level security;
alter table hag_private.native_inquiry_notification enable row level security;
alter table hag_private.native_inquiry_notification force row level security;
revoke all on hag_private.native_inquiry_gate,hag_private.native_inquiry_topics,hag_private.native_inquiry_notification from public,anon,authenticated,service_role;
-- Owner-only until authenticated server admission is reviewed. No direct public exposure.
create function hag_private.native_inquiry_stage(p_request uuid,p_name text,p_email text,p_phone text,p_interest text,p_message text)
returns boolean language plpgsql security invoker set search_path='' set lock_timeout='2s' as $$
declare existing hag_private.hag_inquiries; topic text; inquiry uuid; stored_label text;
begin
 if p_request is null or p_request::text !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' or p_name is null or char_length(p_name) not between 1 and 120 or p_name<>btrim(p_name) or p_name ~ '[[:cntrl:]]'
 or p_email is null or char_length(p_email)>254 or p_email<>lower(btrim(p_email)) or p_email ~ '[[:cntrl:]]' or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
 or (p_phone is not null and p_phone !~ '^[+][1-9][0-9]{7,14}$') or p_message is null or char_length(p_message) not between 1 and 4000 or btrim(p_message)='' or translate(p_message,E'\n\t','') ~ '[[:cntrl:]]' then return false;end if;
 -- Singleton lock serializes count admission, idempotency and gate closure.
 perform 1 from hag_private.native_inquiry_gate where singleton and enabled for update;if not found or not hag_private.native_inquiry_scope_allows(p_request,p_email) then return false;end if;
 select topic_code into topic from hag_private.native_inquiry_topics where label=p_interest;if not found then return false;end if;
 select * into existing from hag_private.hag_inquiries where request_id=p_request;
 if found then
 select interest_label into stored_label from hag_private.native_inquiry_notification where inquiry_id=existing.id;
 return stored_label is not null and stored_label=p_interest and existing.source='website' and existing.contact_name=p_name and existing.contact_email=p_email and existing.contact_phone is not distinct from p_phone and existing.topic_code=topic and existing.message=p_message;
 end if;
 -- Deliberately conservative review-only cap; real challenge/rate handling must precede release.
 if (select count(*) from hag_private.native_inquiry_notification where created_at>clock_timestamp()-interval '1 minute')>=5 or (select count(*) from hag_private.native_inquiry_notification where created_at>clock_timestamp()-interval '24 hours')>=50 then return false;end if;
 insert into hag_private.hag_inquiries(request_id,topic_code,topic_purpose,contact_name,contact_email,contact_phone,message,status,source)
 values(p_request,topic,'inquiry',p_name,p_email,p_phone,p_message,'new','website') returning id into inquiry;
 insert into hag_private.native_inquiry_notification(inquiry_id,interest_label) values(inquiry,p_interest);
 return true;
end$$;
revoke all on function hag_private.native_inquiry_stage(uuid,text,text,text,text,text) from public,anon,authenticated,service_role;
commit;
