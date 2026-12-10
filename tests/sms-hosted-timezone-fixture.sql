-- Exact hosted timezone function captured read-only for disposable regression only.
CREATE OR REPLACE FUNCTION hag_private.sms_admin_timezone(p_destination text, p_zone text, p_jurisdiction text, p_confirmed boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare proof jsonb; actor uuid; m uuid;
begin
 proof:=hag_private.gmail_admin_proof();
 if proof is null then raise exception 'Access unavailable';end if;
 actor:=(proof->>'actor')::uuid;
 if p_destination is null or p_destination !~ '^[+]1[2-9][0-9]{9}$' or p_confirmed is distinct from true or p_zone is null or p_zone not in ('America/New_York','America/Chicago','America/Denver','America/Los_Angeles','America/Phoenix','America/Anchorage','America/Adak','Pacific/Honolulu','America/Puerto_Rico','America/Indiana/Indianapolis','Pacific/Guam','Pacific/Pago_Pago') or p_jurisdiction is null or p_jurisdiction !~ '^[A-Z]{2}$' then return jsonb_build_object('ok',false);end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('hag-subscription:sms:'||p_destination,0));
 select c.id into m from hag_private.hag_contact_methods c join hag_private.sport_preferences p on p.method_id=c.id
 where c.channel='sms' and c.destination=p_destination and c.verified_at is not null and p.status='active'
 and not exists(select 1 from hag_private.hag_suppressions s where s.contact_method_id=c.id and s.active)
 and not exists(select 1 from hag_private.sms_provider_blocks b where b.destination=c.destination);
 if m is null then return jsonb_build_object('ok',false);end if;
 insert into hag_private.sms_recipient_timezone(method_id,zone,verified_at,jurisdiction,verified_by)
 values(m,p_zone,clock_timestamp(),p_jurisdiction,actor)
 on conflict(method_id) do update set zone=excluded.zone,verified_at=excluded.verified_at,jurisdiction=excluded.jurisdiction,verified_by=excluded.verified_by;
 return jsonb_build_object('ok',true,'policyReviewed',exists(select 1 from hag_private.sms_jurisdiction_policy where jurisdiction=p_jurisdiction and review_expires_at>clock_timestamp()),'sendAuthorized',false);
end$function$;
revoke all on function hag_private.sms_admin_timezone(text,text,text,boolean) from public,anon,authenticated,service_role;
