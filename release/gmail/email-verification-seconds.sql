create or replace function public.hag_email_verification_seconds() returns integer language sql stable security definer set search_path='' as $$
select greatest(0,least(300,coalesce(floor(((hag_private.gmail_admin_proof()->>'stepUpAt')::bigint+300000-extract(epoch from statement_timestamp())*1000)/1000)::integer,0)))
$$;
revoke all on function public.hag_email_verification_seconds() from public,anon,authenticated,service_role;
grant execute on function public.hag_email_verification_seconds() to authenticated;