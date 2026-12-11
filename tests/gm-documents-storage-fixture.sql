-- Disposable schema approximation only. Never writes hosted Storage metadata.
create schema storage;
grant usage on schema storage to anon,authenticated;
create table storage.buckets(id text primary key,public boolean not null,file_size_limit bigint,allowed_mime_types text[]);
create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text not null references storage.buckets(id),name text not null,metadata jsonb,archived_at timestamptz,is_delete_marker boolean,unique(bucket_id,name));
alter table storage.objects enable row level security;
grant select,insert,update,delete on storage.objects to anon,authenticated;
create function storage.allow_only_operation(text) returns boolean language sql stable as $$select coalesce(current_setting('hag.test.storage_operation',true)=$1,false)$$;
-- Broad test-only policies demonstrate the new restrictive guards cannot be
-- defeated by an unrelated permissive policy, without restricting other buckets.
create policy test_broad_access on storage.objects for all to anon,authenticated using(true) with check(true);
insert into storage.buckets values
 ('hag-gm-documents-private',false,5242880,array['application/pdf']),
 ('hag-gm-tax-private',false,5242880,array['application/pdf']),
 ('unrelated-fixture',true,5242880,array['application/pdf']);
