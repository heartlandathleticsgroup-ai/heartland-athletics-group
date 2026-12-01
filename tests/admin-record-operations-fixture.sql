-- Disposable synthetic fixtures. No live records or credentials.
create table hag_private.hag_contacts(id uuid primary key,display_name text,adult_confirmed boolean,created_at timestamptz default now());
create table hag_private.hag_contact_methods(id uuid primary key,contact_id uuid,channel text,destination text,verified_at timestamptz);
create table hag_private.hag_inquiries(id uuid primary key,contact_name text,contact_email text,contact_phone text,topic_code text,message text,status text,source text,created_at timestamptz default now());
create table hag_private.hag_suppressions(contact_method_id uuid,active boolean);
create table hag_private.sport_preferences(method_id uuid primary key,channel text,status text,sports text[],update_types text[],revision bigint,updated_at timestamptz default now());
create table hag_private.sport_catalog(code text primary key,label text,active boolean);
create table hag_private.sport_update_types(code text primary key,label text,scope text);
insert into hag_private.hag_contacts(id,display_name,adult_confirmed) values ('00000000-0000-4000-8000-000000000001','Synthetic Alpha',true),('00000000-0000-4000-8000-000000000002','Synthetic Beta',true);
insert into hag_private.hag_contact_methods values ('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000001','email','alpha@example.invalid',now()),('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000002','sms','+15550100000',null);
insert into hag_private.sport_preferences(method_id,channel,status,sports,update_types,revision) values ('00000000-0000-4000-8000-000000000010','email','active',array['basketball'],array['events'],1),('00000000-0000-4000-8000-000000000011','sms','pending',array['basketball'],array['events'],1);
insert into hag_private.hag_suppressions values ('00000000-0000-4000-8000-000000000010',true);
insert into hag_private.hag_inquiries(id,contact_name,contact_email,topic_code,message,status,source) values ('00000000-0000-4000-8000-000000000020','Synthetic Alpha','alpha@example.invalid','general','Fixture inquiry','new','manual');
insert into hag_private.sport_catalog values ('basketball','Basketball',true);
insert into hag_private.sport_update_types values ('events','Events','sport');
